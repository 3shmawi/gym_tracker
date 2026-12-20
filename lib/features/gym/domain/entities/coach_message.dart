import 'package:flutter/foundation.dart' show listEquals;
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/features/gym/domain/entities/checkin.dart';
import 'package:meta/meta.dart';

/// The free text rules of a message, the same as the server's
/// `private.plain_text_ok(text, 2000)` (migration 0060): 1 to 2000 characters
/// after trimming, no control characters except a new line, no bidi controls.
/// The same rules as a check-in's notes ([CheckinText]); only the limits
/// differ. Nothing here is ever printed or logged.
abstract final class MessageText {
  static const maxLength = 2000;

  /// A report's optional note.
  static const maxNote = 500;

  /// Shown only near the end of the limit.
  static const counterFrom = 1800;

  /// [raw] as the app sends it: line breaks as `\n`, trimmed.
  static String clean(String raw) => CheckinText.clean(raw);

  /// A cleaned, non-empty text the server accepts.
  static bool isValid(String cleaned) =>
      CheckinText.isValidUpTo(cleaned, maxLength);

  /// A cleaned note the server accepts (empty is "no note": use null).
  static bool isValidNote(String cleaned) =>
      CheckinText.isValidUpTo(cleaned, maxNote);

  /// A text from the server, ready to show; null when nothing is left.
  static String? display(String text) => CheckinText.display(text);
}

/// What the server calls a reason of a report (`report_message`).
enum ReportReason {
  spam,
  abuse,
  sexual,
  danger,
  other;

  /// The word on the wire.
  String get wire => name;
}

/// One message of a thread, as the client sees it. [body] is null when the
/// message was deleted. Never printed: [toString] says nothing of the text.
@immutable
class CoachMessage {
  const new({
    required this.id,
    required this.mine,
    required this.fromCoach,
    required this.createdAt,
    this.body,
    this.deleted = false,
    this.clientId,
  });

  /// One item of `coach_messages_page.messages`. Anything of the wrong shape
  /// is null: a bad item is skipped, never a failure of the page.
  static CoachMessage? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final json = Map<String, Object?>.from(raw);
    final id = json['id'];
    final sender = json['sender'];
    final mine = json['mine'];
    final deleted = json['deleted'];
    final at = json['created_at'];
    if (id is! String ||
        id.isEmpty ||
        id.length > 64 ||
        (sender != 'coach' && sender != 'client') ||
        mine is! bool ||
        deleted is! bool ||
        at is! String ||
        at.length > 40) {
      return null;
    }
    final created = DateTime.tryParse(at)?.toUtc();
    if (created == null) return null;
    String? body;
    if (!deleted) {
      final text = json['body'];
      body = text is String ? MessageText.display(text) : null;
      if (body == null) return null;
    }
    final clientId = json['client_id'];
    return CoachMessage(
      id: id,
      mine: mine,
      fromCoach: sender == 'coach',
      createdAt: created,
      body: body,
      deleted: deleted,
      clientId: clientId is String && clientId.length <= 64 ? clientId : null,
    );
  }

  final String id;

  /// Written by this person (the client, here).
  final bool mine;
  final bool fromCoach;

  /// A UTC instant.
  final DateTime createdAt;
  final String? body;
  final bool deleted;

  /// The app's idempotency key; the server sends it for own messages only.
  final String? clientId;

  /// Whether a message of this age can still be deleted (24 hours, by the
  /// server's rule: the server decides, this only hides the action).
  bool canDeleteAt(DateTime now) =>
      mine &&
      !deleted &&
      now.toUtc().difference(createdAt) < const Duration(hours: 24);

  @override
  bool operator ==(Object other) =>
      other is CoachMessage &&
      other.id == id &&
      other.mine == mine &&
      other.fromCoach == fromCoach &&
      other.createdAt == createdAt &&
      other.body == body &&
      other.deleted == deleted &&
      other.clientId == clientId;

  @override
  int get hashCode =>
      Object.hash(id, mine, fromCoach, createdAt, body, deleted, clientId);

  /// Nothing the person or the coach wrote.
  @override
  String toString() => 'CoachMessage(mine: $mine, deleted: $deleted)';
}

/// Where the next older page starts (the keyset of `coach_messages_page`):
/// the oldest message shown.
typedef MessageCursor = ({DateTime at, String id});

/// A page of a thread: `coach_messages_page`, read as the client.
@immutable
class ThreadPage {
  const new({
    required this.canSend,
    required this.muted,
    required this.messages,
    required this.more,
    this.otherReadAt,
  });

  /// Reads `{ok, role, can_send, muted, other_read_at, messages, more}`. A
  /// role other than `client` or an answer of the wrong shape is a
  /// `FormatException`; single bad messages are skipped.
  factory fromJson(Map<String, Object?> json) {
    if (json['ok'] != true) {
      throw const FormatException('coach_messages_page answer is not ok');
    }
    final canSend = json['can_send'];
    final muted = json['muted'];
    final more = json['more'];
    final messages = json['messages'];
    final readAt = json['other_read_at'];
    if (json['role'] != 'client' ||
        canSend is! bool ||
        muted is! bool ||
        more is! bool ||
        messages is! List ||
        (readAt != null && (readAt is! String || readAt.length > 40))) {
      throw const FormatException('unexpected thread page');
    }
    return ThreadPage(
      canSend: canSend,
      muted: muted,
      more: more,
      otherReadAt: readAt == null
          ? null
          : DateTime.tryParse(readAt as String)?.toUtc(),
      messages: List.unmodifiable([
        for (final item in messages) ?CoachMessage.tryFromJson(item),
      ]),
    );
  }

  final bool canSend;

  /// The coach paused messages from this client.
  final bool muted;

  /// When the coach last read the thread.
  final DateTime? otherReadAt;

  /// Newest first.
  final List<CoachMessage> messages;

  /// Older messages exist.
  final bool more;

  /// The cursor of the next older page, or null when there is none.
  MessageCursor? get nextCursor {
    if (!more || messages.isEmpty) return null;
    final last = messages.last;
    return (at: last.createdAt, id: last.id);
  }

  @override
  bool operator ==(Object other) =>
      other is ThreadPage &&
      other.canSend == canSend &&
      other.muted == muted &&
      other.otherReadAt == otherReadAt &&
      other.more == more &&
      listEquals(other.messages, messages);

  @override
  int get hashCode =>
      Object.hash(canSend, muted, otherReadAt, more, Object.hashAll(messages));

  @override
  String toString() => 'ThreadPage(messages: ${messages.length}, more: $more)';
}

/// What the server answered to a sent message: the id it stored (the same
/// one when a retry hit `duplicate`).
@immutable
class MessageReceipt {
  const new({required this.id, this.duplicate = false});

  final String id;
  final bool duplicate;

  @override
  String toString() => 'MessageReceipt(duplicate: $duplicate)';
}

/// Where a message of the outbox stands.
enum OutboxState { pending, failed }

/// A message written offline or while sending, kept until the server has it.
/// Never printed.
@immutable
class OutboxMessage {
  const new({
    required this.clientId,
    required this.membershipId,
    required this.body,
    required this.createdAt,
    this.state = OutboxState.pending,
    this.problem,
  });

  /// The idempotency key sent with every try.
  final String clientId;
  final String membershipId;
  final String body;

  /// A UTC instant: when the person pressed Send.
  final DateTime createdAt;
  final OutboxState state;

  /// Why it failed (state [OutboxState.failed]).
  final MessageProblem? problem;

  bool get failed => state == OutboxState.failed;

  OutboxMessage copyWith({OutboxState? state, MessageProblem? problem}) =>
      OutboxMessage(
        clientId: clientId,
        membershipId: membershipId,
        body: body,
        createdAt: createdAt,
        state: state ?? this.state,
        problem: state == OutboxState.pending ? null : problem ?? this.problem,
      );

  @override
  bool operator ==(Object other) =>
      other is OutboxMessage &&
      other.clientId == clientId &&
      other.membershipId == membershipId &&
      other.body == body &&
      other.createdAt == createdAt &&
      other.state == state &&
      other.problem == problem;

  @override
  int get hashCode =>
      Object.hash(clientId, membershipId, body, createdAt, state, problem);

  @override
  String toString() => 'OutboxMessage($state)';
}
