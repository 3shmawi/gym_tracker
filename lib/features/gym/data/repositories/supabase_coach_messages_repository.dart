import 'dart:async';

import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_message.dart';
import 'package:gym_tracker/features/gym/domain/repositories/coach_messages_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Calls an RPC and returns its JSON answer. The default asks Supabase;
/// tests pass answers.
typedef MessagesRpc = Future<Object?> Function(
  String function,
  Map<String, Object?> params,
);

/// Asks `notify_members` to push the message with this id at once.
typedef MessageSentNotify = Future<void> Function(String messageId);

/// [CoachMessagesRepository] on Supabase: the RPCs of migration 0060
/// (`send_coach_message`, `coach_messages_page`, `mark_thread_read`,
/// `delete_my_message`, `report_message`, `my_thread_unread`). Never reads a
/// table: the tables are closed to the app. No text is ever logged; a failure
/// carries a word, not what was written. A successful send asks
/// `notify_members` to push at once (the scheduled sweep is the backup).
class SupabaseCoachMessagesRepository implements CoachMessagesRepository {
  const new(this._client, {this.rpc, this.notify, this.retries = 2});

  final SupabaseClient _client;

  /// Calls the RPCs; the default asks Supabase. Tests pass answers.
  final MessagesRpc? rpc;

  /// Asks `notify_members` to push a sent message; the default calls the
  /// Edge Function. Tests pass a fake.
  final MessageSentNotify? notify;

  /// Network and server errors are tried again this many times. A send is
  /// safe to repeat: its `client_id` makes the server answer `duplicate`.
  final int retries;

  Future<Object?> _call(String function, Map<String, Object?> params) {
    final override = rpc;
    if (override != null) return override(function, params);
    return _client.rpc<Object?>(function, params: params);
  }

  /// Fire and forget: a push that fails never fails the send, and nothing is
  /// logged (no id, no text).
  Future<void> _notifySent(String messageId) async {
    try {
      final override = notify;
      if (override != null) {
        await override(messageId);
      } else {
        await _client.functions.invoke(
          'notify_members',
          body: {'message_id': messageId},
        );
      }
    } on Object {
      // Swallowed on purpose: the scheduled sweep sends it later.
    }
  }

  /// The answer as a map; `{ok: false, error}` becomes a [MessageFailure]
  /// (or a `NotFoundFailure` for an unknown word, a `FormatException` for an
  /// answer of the wrong shape).
  Map<String, Object?> _answer(Object? reply) {
    final map = reply is Map ? Map<String, Object?>.from(reply) : null;
    if (map == null) throw const FormatException('unexpected message answer');
    if (map['ok'] == true) return map;
    final error = map['error'];
    if (map['ok'] == false && error is String) {
      final problem = MessageProblem.fromWire(error);
      if (problem != null) throw MessageFailure(problem);
      throw const FormatException('unexpected message answer');
    }
    throw const FormatException('unexpected message answer');
  }

  @override
  Future<Result<ThreadPage>> page(
    String membershipId, {
    MessageCursor? before,
  }) => guard(() async {
    final map = _answer(
      await _call('coach_messages_page', {
        'p_membership': membershipId,
        if (before != null) ...{
          'p_before_at': before.at.toUtc().toIso8601String(),
          'p_before_id': before.id,
        },
        'p_limit': 50,
      }),
    );
    return ThreadPage.fromJson(map);
  }, retries: retries);

  @override
  Future<Result<MessageReceipt>> send(
    String membershipId,
    String clientId,
    String body,
  ) => guard(() async {
    if (!MessageText.isValid(body)) throw const ValidationFailure();
    final map = _answer(
      await _call('send_coach_message', {
        'p_membership': membershipId,
        'p_client_id': clientId,
        'p_body': body,
      }),
    );
    final id = map['id'];
    if (id is! String || id.isEmpty || id.length > 64) {
      throw const FormatException('message answer without id');
    }
    unawaited(_notifySent(id));
    return MessageReceipt(id: id, duplicate: map['duplicate'] == true);
  }, retries: retries);

  @override
  Future<Result<void>> markRead(String membershipId) => guard(() async {
    _answer(await _call('mark_thread_read', {'p_membership': membershipId}));
  }, retries: 0);

  @override
  Future<Result<void>> deleteMine(String messageId) => guard(() async {
    _answer(await _call('delete_my_message', {'p_message': messageId}));
  }, retries: retries);

  @override
  Future<Result<void>> report(
    String messageId,
    ReportReason reason,
    String? note,
  ) => guard(() async {
    _answer(
      await _call('report_message', {
        'p_message': messageId,
        'p_reason': reason.wire,
        'p_note': ?note,
      }),
    );
  }, retries: retries);

  @override
  Future<Result<int>> unread(String membershipId) => guard(() async {
    final map = _answer(
      await _call('my_thread_unread', {'p_membership': membershipId}),
    );
    final n = map['unread'];
    if (n is! int || n < 0) {
      throw const FormatException('unread is not a count');
    }
    return n;
  }, retries: retries);
}
