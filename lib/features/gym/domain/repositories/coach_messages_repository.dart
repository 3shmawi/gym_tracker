import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_message.dart';

/// Messages with a coach, the client's side (migration 0060). Answers are
/// results; the text of a message is never in a failure.
abstract interface class CoachMessagesRepository {
  /// The newest page of the thread, or the one before [before].
  Future<Result<ThreadPage>> page(String membershipId, {MessageCursor? before});

  /// Sends [body] (already cleaned). [clientId] makes a retry safe: the
  /// server answers the stored message with `duplicate`.
  Future<Result<MessageReceipt>> send(
    String membershipId,
    String clientId,
    String body,
  );

  /// The thread was read now.
  Future<Result<void>> markRead(String membershipId);

  /// Deletes the person's own message (within 24 hours).
  Future<Result<void>> deleteMine(String messageId);

  /// Reports a coach's message. `duplicate` (already reported) is success.
  Future<Result<void>> report(
    String messageId,
    ReportReason reason,
    String? note,
  );

  /// How many of the coach's messages are not read yet.
  Future<Result<int>> unread(String membershipId);
}

/// What the phone keeps of threads: the newest messages of each thread (to
/// show at once and offline) and the outbox. It holds message text: it is
/// cleared on sign-out and on account deletion, never logged.
abstract interface class CoachMessageStore {
  /// The newest 50 messages of the thread as last cached, newest first.
  Future<List<CoachMessage>> cached(String membershipId);

  /// Replaces the thread's cache by [newestFirst] (cut to 50).
  Future<void> replaceCache(
    String membershipId,
    List<CoachMessage> newestFirst,
  );

  /// The outbox, oldest first; of one thread when [membershipId] is given.
  Future<List<OutboxMessage>> outbox({String? membershipId});

  Future<void> enqueue(OutboxMessage message);

  /// Takes a sent (or discarded) message out of the outbox.
  Future<void> remove(String clientId);

  Future<void> markFailed(String clientId, MessageProblem problem);

  /// A failed message waits again (the person tapped retry).
  Future<void> markPending(String clientId);

  /// Both tables, for everyone (sign-out, account deletion).
  Future<void> clearAll();
}
