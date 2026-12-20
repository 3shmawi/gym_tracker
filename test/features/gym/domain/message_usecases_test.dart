import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/data/in_memory_coach_message_store.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_message.dart';
import 'package:gym_tracker/features/gym/domain/usecases/message_usecases.dart';

import '../../../helpers/message_fakes.dart';

OutboxMessage queued(String id, {String membership = 'm1', int minute = 0}) =>
    OutboxMessage(
      clientId: id,
      membershipId: membership,
      body: 'text $id',
      createdAt: DateTime.utc(2026, 12, 20, 12, minute),
    );

void main() {
  late FakeCoachMessagesRepository repo;
  late InMemoryCoachMessageStore store;

  setUp(() {
    repo = FakeCoachMessagesRepository();
    store = InMemoryCoachMessageStore();
  });

  group('LoadThread', () {
    test('the first page is cached, newest first', () async {
      repo.pages = [
        Success(threadPage([message('b'), message('a', minutesAgo: 5)])),
      ];
      final result = await LoadThread(repo, store)('m1');
      expect(result, isA<Success<ThreadPage>>());
      expect((await store.cached('m1')).map((m) => m.id), ['b', 'a']);
    });

    test('an older page is not cached', () async {
      repo.pages = [
        Success(threadPage([message('old')])),
      ];
      await LoadThread(repo, store)(
        'm1',
        before: (at: DateTime.utc(2026), id: 'x'),
      );
      expect(await store.cached('m1'), isEmpty);
      expect(repo.pageCursors.single!.id, 'x');
    });

    test('a failure keeps the cache', () async {
      await store.replaceCache('m1', [message('a')]);
      repo.pages = [const Failed(NetworkFailure())];
      final result = await LoadThread(repo, store)('m1');
      expect(result, isA<Failed<ThreadPage>>());
      expect((await store.cached('m1')).single.id, 'a');
    });

    test('cached() of a store that throws is empty', () async {
      expect(await LoadThread(repo, _BrokenStore()).cached('m1'), isEmpty);
    });
  });

  group('SendMessage', () {
    test('queues a cleaned text with a new client id', () async {
      var n = 0;
      final send = SendMessage(
        store,
        newId: () => 'id${++n}',
        now: () => DateTime.utc(2026, 12, 20, 12),
      );
      final result = await send('m1', '  hi\r\nthere  ');
      final message = (result as Success<OutboxMessage>).value;
      expect(message.clientId, 'id1');
      expect(message.body, 'hi\nthere');
      expect(message.state, OutboxState.pending);
      expect(await store.outbox(), [message]);
    });

    test('a text the server would refuse is queued nowhere', () async {
      for (final bad in ['', '   ', 'a' * 2001, 'a\u202eb', 'a\u0000b']) {
        final result = await SendMessage(store)('m1', bad);
        expect(
          (result as Failed<OutboxMessage>).failure,
          isA<ValidationFailure>(),
          reason: bad.length.toString(),
        );
      }
      expect(await store.outbox(), isEmpty);
    });

    test('a store that fails is a failure, not a throw', () async {
      final result = await SendMessage(_BrokenStore())('m1', 'hi');
      expect((result as Failed<OutboxMessage>).failure, isA<UnknownFailure>());
    });
  });

  group('DeleteMyMessage, ReportMessage, LoadUnread', () {
    test('delete asks the repository', () async {
      await DeleteMyMessage(repo)('x1');
      expect(repo.log, ['delete:x1']);
    });

    test('report sends the reason and a cleaned note', () async {
      await ReportMessage(repo)('x1', ReportReason.abuse, note: '  rude  ');
      expect(repo.reports.single, ('x1', ReportReason.abuse, 'rude'));
    });

    test('an empty note is no note', () async {
      await ReportMessage(repo)('x1', ReportReason.spam, note: '   ');
      expect(repo.reports.single.$3, isNull);
      await ReportMessage(repo)('x2', ReportReason.spam);
      expect(repo.reports.last.$3, isNull);
    });

    test('a note the server would refuse never leaves the phone', () async {
      for (final bad in ['a' * 501, 'a\u202eb', 'a\u0007b']) {
        final result = await ReportMessage(repo)(
          'x1',
          ReportReason.other,
          note: bad,
        );
        expect((result as Failed<void>).failure, isA<ValidationFailure>());
      }
      expect(repo.reports, isEmpty);
    });

    test('unread is the repository answer', () async {
      repo.unreadResult = const Success(3);
      expect((await LoadUnread(repo)('m1') as Success<int>).value, 3);
    });
  });

  group('DrainOutbox', () {
    test('sends oldest first, one at a time, with the client ids', () async {
      await store.enqueue(queued('c2', minute: 2));
      await store.enqueue(queued('c1', minute: 1));
      await store.enqueue(queued('c3', minute: 3));
      final result = await DrainOutbox(repo, store)();
      expect(repo.sent.map((s) => s.$2), ['c1', 'c2', 'c3']);
      expect(repo.sent.first, ('m1', 'c1', 'text c1'));
      expect(await store.outbox(), isEmpty);
      expect(result.sentCount, 3);
      expect(result.sent, {'m1': 3});
      expect(result.stopped, isFalse);
    });

    test('duplicate counts as sent', () async {
      await store.enqueue(queued('c1'));
      repo.sends = [const Success(MessageReceipt(id: 's', duplicate: true))];
      final result = await DrainOutbox(repo, store)();
      expect(result.sentCount, 1);
      expect(await store.outbox(), isEmpty);
    });

    test('rate_limited stops and keeps everything left pending', () async {
      await store.enqueue(queued('c1', minute: 1));
      await store.enqueue(queued('c2', minute: 2));
      await store.enqueue(queued('c3', minute: 3));
      repo.sends = [
        const Success(MessageReceipt(id: 's')),
        messageFailed(MessageProblem.rateLimited),
      ];
      final result = await DrainOutbox(repo, store)();
      expect(repo.sent.map((s) => s.$2), ['c1', 'c2']);
      expect(result.stopped, isTrue);
      final left = await store.outbox();
      expect(left.map((m) => m.clientId), ['c2', 'c3']);
      expect(left.every((m) => !m.failed), isTrue);
    });

    test('a network failure keeps all and stops', () async {
      await store.enqueue(queued('c1', minute: 1));
      await store.enqueue(queued('c2', minute: 2));
      repo.sends = [const Failed(NetworkFailure())];
      final result = await DrainOutbox(repo, store)();
      expect(repo.sent, hasLength(1));
      expect(result.stopped, isTrue);
      expect(result.sentCount, 0);
      expect((await store.outbox()).length, 2);
    });

    test('timeout, server and signed-out failures also stop', () async {
      for (final failure in <AppFailure>[
        const TimeoutFailure(),
        const ServerFailure(),
        const UnauthorizedFailure(),
        const UnknownFailure(),
      ]) {
        final s = InMemoryCoachMessageStore();
        final r = FakeCoachMessagesRepository()..sends = [Failed(failure)];
        await s.enqueue(queued('c1'));
        final result = await DrainOutbox(r, s)();
        expect(result.stopped, isTrue, reason: '$failure');
        expect((await s.outbox()).single.failed, isFalse);
      }
    });

    test('muted marks that message failed and goes on to the next', () async {
      await store.enqueue(queued('c1', minute: 1));
      await store.enqueue(queued('c2', minute: 2));
      repo.sends = [
        messageFailed(MessageProblem.muted),
        const Success(MessageReceipt(id: 's')),
      ];
      final result = await DrainOutbox(repo, store)();
      expect(repo.sent.map((s) => s.$2), ['c1', 'c2']);
      expect(result.failed, {'c1': MessageProblem.muted});
      expect(result.sentCount, 1);
      expect(result.stopped, isFalse);
      final left = await store.outbox();
      expect(left.single.clientId, 'c1');
      expect(left.single.failed, isTrue);
      expect(left.single.problem, MessageProblem.muted);
    });

    test('invalid and not_found mark failed too', () async {
      await store.enqueue(queued('c1', minute: 1));
      await store.enqueue(queued('c2', minute: 2));
      await store.enqueue(queued('c3', minute: 3));
      repo.sends = [
        messageFailed(MessageProblem.invalid),
        messageFailed(MessageProblem.notFound),
        const Failed(ValidationFailure()),
      ];
      final result = await DrainOutbox(repo, store)();
      expect(result.failed, {
        'c1': MessageProblem.invalid,
        'c2': MessageProblem.notFound,
        'c3': MessageProblem.invalid,
      });
      expect((await store.outbox()).every((m) => m.failed), isTrue);
    });

    test('a failed message is not sent again until it waits again', () async {
      await store.enqueue(queued('c1'));
      await store.markFailed('c1', MessageProblem.muted);
      await DrainOutbox(repo, store)();
      expect(repo.sent, isEmpty);
      await store.markPending('c1');
      await DrainOutbox(repo, store)();
      expect(repo.sent, hasLength(1));
    });

    test('one thread only when asked', () async {
      await store.enqueue(queued('a', minute: 1));
      await store.enqueue(queued('b', membership: 'm2', minute: 2));
      final result = await DrainOutbox(repo, store)(membershipId: 'm2');
      expect(repo.sent.map((s) => s.$2), ['b']);
      expect(result.sent, {'m2': 1});
      expect((await store.outbox()).single.clientId, 'a');
    });

    test('an empty outbox sends nothing', () async {
      final result = await DrainOutbox(repo, store)();
      expect(repo.sent, isEmpty);
      expect(result.sentCount, 0);
    });

    test('a store that fails sends nothing and does not throw', () async {
      final result = await DrainOutbox(repo, _BrokenStore())();
      expect(result.sentCount, 0);
    });
  });
}

class _BrokenStore extends InMemoryCoachMessageStore {
  @override
  Future<List<CoachMessage>> cached(String membershipId) =>
      throw StateError('no database');

  @override
  Future<void> enqueue(OutboxMessage message) =>
      throw StateError('no database');

  @override
  Future<List<OutboxMessage>> outbox({String? membershipId}) =>
      throw StateError('no database');
}
