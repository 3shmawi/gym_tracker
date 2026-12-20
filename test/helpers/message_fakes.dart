import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_message.dart';
import 'package:gym_tracker/features/gym/domain/repositories/coach_messages_repository.dart';

/// A message of the coach (or mine), `minutesAgo` before noon of
/// 20 Dec 2026 (UTC).
CoachMessage message(
  String id, {
  String body = 'Hello',
  bool mine = false,
  bool deleted = false,
  DateTime? at,
  int minutesAgo = 0,
}) => CoachMessage(
  id: id,
  mine: mine,
  fromCoach: !mine,
  body: deleted ? null : body,
  deleted: deleted,
  createdAt: (at ?? DateTime.utc(2026, 12, 20, 12)).subtract(
    Duration(minutes: minutesAgo),
  ),
  clientId: mine ? 'c-$id' : null,
);

ThreadPage threadPage(
  List<CoachMessage> messages, {
  bool canSend = true,
  bool muted = false,
  bool more = false,
  DateTime? otherReadAt,
}) => ThreadPage(
  canSend: canSend,
  muted: muted,
  messages: messages,
  more: more,
  otherReadAt: otherReadAt,
);

/// [CoachMessagesRepository] with answers set by the test and a log of calls
/// (no text in the log, only the call and the ids).
class FakeCoachMessagesRepository implements CoachMessagesRepository {
  final List<String> log = [];

  /// The pages answered, first call first; the last one repeats.
  List<Result<ThreadPage>> pages = [Success(threadPage(const []))];
  final List<MessageCursor?> pageCursors = [];
  int _page = 0;

  /// Results of the sends, first call first; the last one repeats. A send is
  /// by default accepted.
  List<Result<MessageReceipt>> sends = [
    const Success(MessageReceipt(id: 'srv')),
  ];
  int _send = 0;

  /// What was sent: `(membershipId, clientId, body)`.
  final List<(String, String, String)> sent = [];

  Result<void> markReadResult = const Success(null);
  Result<void> deleteResult = const Success(null);
  Result<void> reportResult = const Success(null);
  Result<int> unreadResult = const Success(0);
  final List<(String, ReportReason, String?)> reports = [];

  @override
  Future<Result<ThreadPage>> page(
    String membershipId, {
    MessageCursor? before,
  }) async {
    log.add('page');
    pageCursors.add(before);
    final i = _page < pages.length ? _page : pages.length - 1;
    _page++;
    return pages[i];
  }

  @override
  Future<Result<MessageReceipt>> send(
    String membershipId,
    String clientId,
    String body,
  ) async {
    log.add('send');
    sent.add((membershipId, clientId, body));
    final i = _send < sends.length ? _send : sends.length - 1;
    _send++;
    return sends[i];
  }

  @override
  Future<Result<void>> markRead(String membershipId) async {
    log.add('markRead');
    return markReadResult;
  }

  @override
  Future<Result<void>> deleteMine(String messageId) async {
    log.add('delete:$messageId');
    return deleteResult;
  }

  @override
  Future<Result<void>> report(
    String messageId,
    ReportReason reason,
    String? note,
  ) async {
    log.add('report:$messageId');
    reports.add((messageId, reason, note));
    return reportResult;
  }

  @override
  Future<Result<int>> unread(String membershipId) async {
    log.add('unread');
    return unreadResult;
  }
}

Failed<T> messageFailed<T>(MessageProblem problem) =>
    Failed(MessageFailure(problem));
