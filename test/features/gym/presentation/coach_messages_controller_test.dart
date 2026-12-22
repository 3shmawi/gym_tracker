import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/data/in_memory_coach_message_store.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_message.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_providers.dart';
import 'package:gym_tracker/features/gym/presentation/message_providers.dart';

import '../../../helpers/message_fakes.dart';

void main() {
  late FakeCoachMessagesRepository repo;
  late InMemoryCoachMessageStore store;
  var online = true;

  ProviderContainer make() {
    final container = ProviderContainer(
      overrides: [
        coachMessagesRepositoryProvider.overrideWithValue(repo),
        coachMessageStoreProvider.overrideWithValue(store),
        checkinOnlineProvider.overrideWith((ref) => Stream.value(online)),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  setUp(() {
    repo = FakeCoachMessagesRepository();
    store = InMemoryCoachMessageStore();
    online = true;
  });

  final provider = threadControllerProvider('m1');

  /// Opens the thread and lets what it started in the background finish.
  Future<ThreadController> open(ProviderContainer c) async {
    c
      ..listen(provider, (_, _) {})
      ..listen(checkinOnlineProvider, (_, _) {});
    await c.read(provider.future);
    await settle();
    final controller = c.read(provider.notifier);
    return controller;
  }

  ThreadData data(ProviderContainer c) => c.read(provider).requireValue;

  group('opening', () {
    test('the newest page, and the thread is read', () async {
      repo.pages = [
        Success(threadPage([message('b'), message('a', minutesAgo: 3)])),
      ];
      final c = make();
      await open(c);
      expect(data(c).messages.map((m) => m.id), ['b', 'a']);
      expect(data(c).fromCache, isFalse);
      expect(data(c).canSend, isTrue);
      expect(repo.log, contains('markRead'));
    });

    test('the first page is kept for next time', () async {
      repo.pages = [
        Success(threadPage([message('b')])),
      ];
      await open(make());
      expect((await store.cached('m1')).single.id, 'b');
    });

    test('the cache shows first, then the network page replaces it', () async {
      await store.replaceCache('m1', [message('cached')]);
      final gate = Completer<Result<ThreadPage>>();
      repo = _SlowRepo(gate);
      final c = make()..listen(provider, (_, _) {});
      final first = await c.read(provider.future);
      expect(first.messages.single.id, 'cached');
      expect(first.fromCache, isTrue);
      gate.complete(Success(threadPage([message('fresh')])));
      await settle();
      expect(data(c).messages.single.id, 'fresh');
      expect(data(c).fromCache, isFalse);
    });

    test('offline with a cache: the cache stays, no error', () async {
      await store.replaceCache('m1', [message('cached')]);
      repo.pages = [const Failed(NetworkFailure())];
      final c = make();
      await open(c);
      expect(c.read(provider).hasError, isFalse);
      expect(data(c).messages.single.id, 'cached');
      expect(data(c).fromCache, isFalse);
    });

    test('offline with nothing: an error to retry', () async {
      repo.pages = [const Failed(NetworkFailure())];
      final c = make()..listen(provider, (_, _) {});
      await expectLater(
        c.read(provider.future),
        throwsA(isA<NetworkFailure>()),
      );
    });

    test('offline with only a waiting message: the thread shows it', () async {
      await store.enqueue(
        OutboxMessage(
          clientId: 'c1',
          membershipId: 'm1',
          body: 'hello',
          createdAt: DateTime.utc(2026, 12, 20),
        ),
      );
      repo
        ..pages = [const Failed(NetworkFailure())]
        ..sends = [const Failed(NetworkFailure())];
      final c = make();
      await open(c);
      expect(data(c).outbox.single.clientId, 'c1');
      expect(data(c).canSend, isTrue);
    });

    test('muted and the coach read time come from the page', () async {
      repo.pages = [
        Success(
          threadPage(
            [message('a')],
            canSend: false,
            muted: true,
            otherReadAt: DateTime.utc(2026, 12, 20, 13),
          ),
        ),
      ];
      final c = make();
      await open(c);
      expect(data(c).canSend, isFalse);
      expect(data(c).muted, isTrue);
      expect(data(c).otherReadAt, DateTime.utc(2026, 12, 20, 13));
    });

    test('a failing mark-read is ignored', () async {
      repo
        ..pages = [
          Success(threadPage([message('a')])),
        ]
        ..markReadResult = const Failed(NetworkFailure());
      final c = make();
      await open(c);
      expect(c.read(provider).hasError, isFalse);
    });

    test('offline it does not pretend to read: the server says no', () async {
      repo.pages = [const Failed(NetworkFailure())];
      final c = make()..listen(provider, (_, _) {});
      await expectLater(c.read(provider.future), throwsA(anything));
      expect(repo.log, isNot(contains('markRead')));
    });
  });

  group('sending', () {
    test('online: goes out at once and the thread shows it', () async {
      repo.pages = [
        Success(threadPage(const [])),
        Success(threadPage([message('s1', mine: true, body: 'hi')])),
      ];
      final c = make();
      final controller = await open(c);
      expect(await controller.send('  hi  '), isNull);
      await settle();
      expect(repo.sent.single.$1, 'm1');
      expect(repo.sent.single.$3, 'hi');
      expect(data(c).outbox, isEmpty);
      expect(data(c).messages.single.id, 's1');
    });

    test('offline: waits in the outbox, nothing is lost', () async {
      online = false;
      repo.sends = [const Failed(NetworkFailure())];
      final c = make();
      final controller = await open(c);
      expect(await controller.send('later'), isNull);
      expect(data(c).outbox.single.body, 'later');
      expect(data(c).outbox.single.failed, isFalse);
    });

    test('a text the server would refuse is not taken', () async {
      final c = make();
      final controller = await open(c);
      final failure = await controller.send('a' * 2001);
      expect(failure, isA<ValidationFailure>());
      expect(data(c).outbox, isEmpty);
      expect(repo.sent, isEmpty);
    });

    test('muted: the message is marked not sent, retry sends it', () async {
      repo.sends = [
        messageFailed(MessageProblem.muted),
        const Success(MessageReceipt(id: 's1')),
      ];
      final c = make();
      final controller = await open(c);
      await controller.send('hi');
      final item = data(c).outbox.single;
      expect(item.failed, isTrue);
      expect(item.problem, MessageProblem.muted);
      await controller.retry(item.clientId);
      await settle();
      expect(data(c).outbox, isEmpty);
      expect(repo.sent, hasLength(2));
      expect(repo.sent.first.$2, repo.sent.last.$2, reason: 'same client id');
    });

    test('rate limited: stays waiting', () async {
      repo.sends = [messageFailed(MessageProblem.rateLimited)];
      final c = make();
      final controller = await open(c);
      await controller.send('hi');
      expect(data(c).outbox.single.failed, isFalse);
    });

    test('discard drops a message that could not be sent', () async {
      repo.sends = [messageFailed(MessageProblem.invalid)];
      final c = make();
      final controller = await open(c);
      await controller.send('hi');
      await controller.discard(data(c).outbox.single.clientId);
      expect(data(c).outbox, isEmpty);
      expect(await store.outbox(), isEmpty);
    });

    test('the messages go out in the order they were written', () async {
      online = false;
      repo.sends = [const Failed(NetworkFailure())];
      final c = make();
      final controller = await open(c);
      await controller.send('one');
      await Future<void>.delayed(const Duration(milliseconds: 2));
      await controller.send('two');
      repo.sends = [const Success(MessageReceipt(id: 's'))];
      repo.sent.clear();
      await c.read(messageSyncProvider).drain();
      expect(repo.sent.map((s) => s.$3), ['one', 'two']);
    });
  });

  group('older messages', () {
    test('the keyset is the oldest shown, and they are added below', () async {
      final first = [for (var i = 0; i < 3; i++) message('n$i', minutesAgo: i)];
      repo.pages = [
        Success(threadPage(first, more: true)),
        Success(threadPage([message('o1', minutesAgo: 10)])),
      ];
      final c = make();
      final controller = await open(c);
      expect(data(c).more, isTrue);
      expect(await controller.loadOlder(), isNull);
      expect(repo.pageCursors.last, (
        at: DateTime.utc(2026, 12, 20, 11, 58),
        id: 'n2',
      ));
      expect(data(c).messages.map((m) => m.id), ['n0', 'n1', 'n2', 'o1']);
      expect(data(c).more, isFalse, reason: 'it stops when there is no more');
      expect(await controller.loadOlder(), isNull);
      expect(repo.pageCursors, hasLength(2), reason: 'nothing more is asked');
    });

    test('a failure keeps what is shown and is returned', () async {
      repo.pages = [
        Success(threadPage([message('n0')], more: true)),
        const Failed(NetworkFailure()),
      ];
      final c = make();
      final controller = await open(c);
      expect(await controller.loadOlder(), isA<NetworkFailure>());
      expect(data(c).messages.single.id, 'n0');
      expect(data(c).more, isTrue);
      expect(data(c).loadingOlder, isFalse);
    });

    test('a refresh keeps the older pages already loaded', () async {
      final newest = [
        for (var i = 0; i < 3; i++) message('n$i', minutesAgo: i),
      ];
      repo.pages = [
        Success(threadPage(newest, more: true)),
        Success(threadPage([message('o1', minutesAgo: 10)])),
        Success(threadPage([message('new'), ...newest], more: true)),
      ];
      final c = make();
      final controller = await open(c);
      await controller.loadOlder();
      await controller.refresh();
      expect(data(c).messages.map((m) => m.id), [
        'new',
        'n0',
        'n1',
        'n2',
        'o1',
      ]);
    });
  });

  group('delete and report', () {
    test('delete asks the server and reads the thread again', () async {
      repo.pages = [
        Success(threadPage([message('mine', mine: true)])),
        Success(threadPage([message('mine', mine: true, deleted: true)])),
      ];
      final c = make();
      final controller = await open(c);
      expect(await controller.delete(data(c).messages.single), isNull);
      expect(repo.log, contains('delete:mine'));
      expect(data(c).messages.single.deleted, isTrue);
    });

    test('too late is returned for a message', () async {
      repo
        ..pages = [
          Success(threadPage([message('mine', mine: true)])),
        ]
        ..deleteResult = messageFailed(MessageProblem.tooLate);
      final c = make();
      final controller = await open(c);
      final failure = await controller.delete(data(c).messages.single);
      expect((failure! as MessageFailure).problem, MessageProblem.tooLate);
    });

    test('report sends the reason and the note', () async {
      repo.pages = [
        Success(threadPage([message('coachs')])),
      ];
      final c = make();
      final controller = await open(c);
      expect(
        await controller.report(
          data(c).messages.single,
          ReportReason.danger,
          'bad advice',
        ),
        isNull,
      );
      expect(repo.reports.single, (
        'coachs',
        ReportReason.danger,
        'bad advice',
      ));
    });

    test('a failed report is returned', () async {
      repo
        ..pages = [
          Success(threadPage([message('coachs')])),
        ]
        ..reportResult = const Failed(NetworkFailure());
      final c = make();
      final controller = await open(c);
      expect(
        await controller.report(
          data(c).messages.single,
          ReportReason.spam,
          null,
        ),
        isA<NetworkFailure>(),
      );
    });
  });

  group('refreshing', () {
    test(
      'a signal-style refresh reads the newest page and reads the thread',
      () async {
        repo.pages = [
          Success(threadPage([message('a')])),
          Success(threadPage([message('b'), message('a')])),
        ];
        final c = make();
        final controller = await open(c);
        repo.log.clear();
        await controller.refresh();
        await settle();
        expect(data(c).messages.map((m) => m.id), ['b', 'a']);
        expect(repo.log, contains('markRead'));
      },
    );

    test('a failed refresh keeps what is shown', () async {
      repo.pages = [
        Success(threadPage([message('a')])),
        const Failed(NetworkFailure()),
      ];
      final c = make();
      final controller = await open(c);
      await controller.refresh();
      expect(data(c).messages.single.id, 'a');
      expect(c.read(provider).hasError, isFalse);
    });

    test('asked while one is in flight: one more after it, and the later '
        'answer stays', () async {
      final gated = _GatedRepo();
      repo = gated;
      final c = make()..listen(provider, (_, _) {});
      final opening = c.read(provider.future);
      await settle();
      gated.gates.single.complete(Success(threadPage([message('a')])));
      await opening;
      await settle();
      final controller = c.read(provider.notifier);

      final first = controller.refresh();
      final second = controller.refresh();
      final third = controller.refresh();
      await settle();
      expect(gated.gates, hasLength(2), reason: 'no parallel read');

      gated.gates[1].complete(
        Success(threadPage([message('b'), message('a')])),
      );
      await settle();
      expect(gated.gates, hasLength(3), reason: 'one more, not two');

      gated.gates[2].complete(
        Success(threadPage([message('c'), message('b'), message('a')])),
      );
      await Future.wait([first, second, third]);
      await settle();
      expect(gated.gates, hasLength(3));
      expect(data(c).messages.map((m) => m.id), ['c', 'b', 'a']);
    });
  });

  group('the unread count', () {
    test('is the repository answer; a failure is an error value', () async {
      repo.unreadResult = const Success(4);
      final c = make()..listen(coachUnreadProvider('m1'), (_, _) {});
      expect(await c.read(coachUnreadProvider('m1').future), 4);
      repo.unreadResult = const Failed(NetworkFailure());
      c.invalidate(coachUnreadProvider('m1'));
      await settle();
      final value = c.read(coachUnreadProvider('m1'));
      expect(value.hasError, isTrue);
      expect(value.error, isA<NetworkFailure>());
    });
  });
}

/// Lets the microtasks and short delays a thread starts run.
Future<void> settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// Every read waits for the test to answer it.
class _GatedRepo extends FakeCoachMessagesRepository {
  final gates = <Completer<Result<ThreadPage>>>[];

  @override
  Future<Result<ThreadPage>> page(
    String membershipId, {
    MessageCursor? before,
  }) {
    final gate = Completer<Result<ThreadPage>>();
    gates.add(gate);
    return gate.future;
  }
}

class _SlowRepo extends FakeCoachMessagesRepository {
  new(this._gate);

  final Completer<Result<ThreadPage>> _gate;

  @override
  Future<Result<ThreadPage>> page(
    String membershipId, {
    MessageCursor? before,
  }) => _gate.future;
}
