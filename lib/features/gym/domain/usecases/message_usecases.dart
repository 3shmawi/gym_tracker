import 'package:gym_tracker/core/ids/uuid.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_message.dart';
import 'package:gym_tracker/features/gym/domain/repositories/coach_messages_repository.dart';

/// The newest page of a thread (or an older one). The newest page is also
/// kept on the phone (the newest 50 messages), so the thread shows at once
/// the next time and without a connection.
class LoadThread {
  const new(this._repo, this._store);

  final CoachMessagesRepository _repo;
  final CoachMessageStore _store;

  /// What the phone has of the thread, newest first. A store that fails is
  /// "nothing cached".
  Future<List<CoachMessage>> cached(String membershipId) async {
    try {
      return await _store.cached(membershipId);
    } on Object {
      return const [];
    }
  }

  Future<Result<ThreadPage>> call(
    String membershipId, {
    MessageCursor? before,
  }) async {
    final result = await _repo.page(membershipId, before: before);
    if (before == null && result is Success<ThreadPage>) {
      try {
        await _store.replaceCache(membershipId, result.value.messages);
      } on Object {
        // The cache is a convenience; the page is what was asked for.
      }
    }
    return result;
  }
}

/// Puts a message in the outbox. Sending is [DrainOutbox]'s job, so a message
/// written offline and one written online take the same road.
class SendMessage {
  const new(this._store, {this._newId, this._now});

  final CoachMessageStore _store;
  final String Function()? _newId;
  final DateTime Function()? _now;

  /// The queued message, or a `ValidationFailure` for a text the server
  /// would refuse (nothing is stored then).
  Future<Result<OutboxMessage>> call(String membershipId, String raw) async {
    final body = MessageText.clean(raw);
    if (!MessageText.isValid(body)) return const Failed(ValidationFailure());
    final message = OutboxMessage(
      clientId: (_newId ?? Uuid.v4)(),
      membershipId: membershipId,
      body: body,
      createdAt: (_now ?? DateTime.now)().toUtc(),
    );
    try {
      await _store.enqueue(message);
    } on Object catch (error) {
      return Failed(UnknownFailure(error));
    }
    return Success(message);
  }
}

/// Deletes the person's own message (the server allows 24 hours).
class DeleteMyMessage {
  const new(this._repo);

  final CoachMessagesRepository _repo;

  Future<Result<void>> call(String messageId) => _repo.deleteMine(messageId);
}

/// Reports a coach's message. A note the server would refuse is a
/// `ValidationFailure` without asking it.
class ReportMessage {
  const new(this._repo);

  final CoachMessagesRepository _repo;

  Future<Result<void>> call(
    String messageId,
    ReportReason reason, {
    String? note,
  }) async {
    final cleaned = note == null ? '' : MessageText.clean(note);
    if (cleaned.isNotEmpty && !MessageText.isValidNote(cleaned)) {
      return const Failed(ValidationFailure());
    }
    return await _repo.report(
      messageId,
      reason,
      cleaned.isEmpty ? null : cleaned,
    );
  }
}

/// How many of the coach's messages the person has not read.
class LoadUnread {
  const new(this._repo);

  final CoachMessagesRepository _repo;

  Future<Result<int>> call(String membershipId) => _repo.unread(membershipId);
}

/// What one run of [DrainOutbox] did.
class DrainResult {
  const new({
    this.sent = const {},
    this.failed = const {},
    this.stopped = false,
  });

  /// Threads that got a message, with how many.
  final Map<String, int> sent;

  /// Messages that were set aside as failed, with why (by client id).
  final Map<String, MessageProblem> failed;

  /// The run stopped early (rate limit, no network): what is left waits.
  final bool stopped;

  int get sentCount => sent.values.fold(0, (a, b) => a + b);

  @override
  String toString() => 'DrainResult(sent: $sentCount, stopped: $stopped)';
}

/// Sends the pending messages of the outbox, oldest first, one at a time,
/// each with its `client_id` (a retry after a lost answer gets `duplicate`,
/// which counts as sent).
///
/// - sent or `duplicate`: out of the outbox;
/// - `rate_limited` or a network, timeout or server failure: stop, everything
///   left stays pending until the next trigger;
/// - `muted`, `invalid`, `not_found` (and anything else the server refuses
///   for this message): that message is marked failed with the problem, and
///   the run goes on to the next.
class DrainOutbox {
  const new(this._repo, this._store);

  final CoachMessagesRepository _repo;
  final CoachMessageStore _store;

  Future<DrainResult> call({String? membershipId}) async {
    final List<OutboxMessage> items;
    try {
      items = await _store.outbox(membershipId: membershipId);
    } on Object {
      return const DrainResult();
    }
    final sent = <String, int>{};
    final failed = <String, MessageProblem>{};
    for (final item in items) {
      if (item.failed) continue;
      final result = await _repo.send(
        item.membershipId,
        item.clientId,
        item.body,
      );
      switch (result) {
        case Success():
          await _quietly(() => _store.remove(item.clientId));
          sent[item.membershipId] = (sent[item.membershipId] ?? 0) + 1;
        case Failed(:final failure):
          final problem = _problemOf(failure);
          if (problem == null || problem == MessageProblem.rateLimited) {
            return DrainResult(sent: sent, failed: failed, stopped: true);
          }
          await _quietly(() => _store.markFailed(item.clientId, problem));
          failed[item.clientId] = problem;
      }
    }
    return DrainResult(sent: sent, failed: failed);
  }

  /// The problem that sets one message aside; null when the failure says
  /// nothing about this message (the network, the server): try again later.
  static MessageProblem? _problemOf(AppFailure failure) => switch (failure) {
    MessageFailure(:final problem) => problem,
    ValidationFailure() => MessageProblem.invalid,
    NotFoundFailure() => MessageProblem.notFound,
    _ => null,
  };

  Future<void> _quietly(Future<void> Function() action) async {
    try {
      await action();
    } on Object {
      // The store failing must not stop the run.
    }
  }
}
