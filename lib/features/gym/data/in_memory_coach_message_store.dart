import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_message.dart';
import 'package:gym_tracker/features/gym/domain/repositories/coach_messages_repository.dart';

/// [CoachMessageStore] in memory: tests, and a start where the phone's
/// database did not open (messages then wait only until the app closes).
class InMemoryCoachMessageStore implements CoachMessageStore {
  new({this.onClear});

  /// Remembers an erase for the next start: older messages may still be on
  /// the phone.
  final Future<void> Function()? onClear;

  final Map<String, List<CoachMessage>> _cache = {};
  final List<OutboxMessage> _outbox = [];

  static const cacheSize = 50;

  @override
  Future<List<CoachMessage>> cached(String membershipId) async =>
      List.of(_cache[membershipId] ?? const []);

  @override
  Future<void> replaceCache(
    String membershipId,
    List<CoachMessage> newestFirst,
  ) async {
    _cache[membershipId] = newestFirst.take(cacheSize).toList();
  }

  @override
  Future<List<OutboxMessage>> outbox({String? membershipId}) async => [
    for (final m in _outbox)
      if (membershipId == null || m.membershipId == membershipId) m,
  ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));

  @override
  Future<void> enqueue(OutboxMessage message) async {
    _outbox
      ..removeWhere((m) => m.clientId == message.clientId)
      ..add(message);
  }

  @override
  Future<void> remove(String clientId) async =>
      _outbox.removeWhere((m) => m.clientId == clientId);

  @override
  Future<void> markFailed(String clientId, MessageProblem problem) async {
    final i = _outbox.indexWhere((m) => m.clientId == clientId);
    if (i >= 0) {
      _outbox[i] = _outbox[i].copyWith(
        state: OutboxState.failed,
        problem: problem,
      );
    }
  }

  @override
  Future<void> markPending(String clientId) async {
    final i = _outbox.indexWhere((m) => m.clientId == clientId);
    if (i >= 0) _outbox[i] = _outbox[i].copyWith(state: OutboxState.pending);
  }

  @override
  Future<void> clearAll() async {
    _cache.clear();
    _outbox.clear();
    await onClear?.call();
  }
}
