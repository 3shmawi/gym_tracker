import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_share.dart';
import 'package:gym_tracker/features/nutrition/domain/repositories/nutrition_repositories.dart';
import 'package:gym_tracker/features/nutrition/domain/usecases/set_nutrition_share.dart';
import 'package:gym_tracker/features/nutrition/domain/usecases/sync_nutrition.dart';

import '../helpers.dart';

void main() {
  late NutritionStore store;
  late MemoryNutritionRemote remote;
  var backup = true;

  setUp(() async {
    store = await NutritionStore.open();
    remote = MemoryNutritionRemote();
    backup = true;
  });
  tearDown(() => store.close());

  Future<NutritionSyncOutcome> sync() => SyncNutrition(
    remote: remote,
    queue: store.queue,
    backupOn: () => backup,
  )();

  NutritionShare share(String m, [String since = '2026-12-15']) =>
      NutritionShare(membershipId: m, since: since);

  Future<NutritionDay?> stored(String? m, String date) async {
    final result = await store.repo.day(m, date);
    return ok<NutritionDay?>(result);
  }

  group('which days leave the phone', () {
    // backup, the shares, the day's source and date, and whether it is sent.
    const before = '2026-12-14';
    const from = '2026-12-15';
    const after = '2026-12-18';
    final shares = <String, List<String>>{
      'none': [],
      'this coach': [coachA],
      'other coach': [coachB],
    };
    for (final on in [true, false]) {
      for (final MapEntry(key: name, value: ids) in shares.entries) {
        for (final source in [null, coachA]) {
          for (final date in [before, from, after]) {
            final sent =
                on ||
                (source != null && ids.contains(source) && date != before);
            test('backup $on, share $name, ${source == null ? 'own' : 'coach'} '
                'day $date: sent $sent', () async {
              backup = on;
              remote.shares = [for (final id in ids) share(id)];
              await store.repo.saveDay(day(date, membershipId: source));
              expect(await sync(), NutritionSyncOutcome.done);
              expect(remote.sentKeys, sent ? hasLength(1) : isEmpty);
              expect(await store.queue.pending(), hasLength(sent ? 0 : 1));
            });
          }
        }
      }
    }

    test('backup off: own targets never leave', () async {
      backup = false;
      await store.repo.saveOwnTargets(targets);
      expect(await sync(), NutritionSyncOutcome.done);
      expect(remote.savedOwn, isEmpty);
    });

    test('backup turned off while sending stops the next chunk', () async {
      for (var i = 0; i < 150; i++) {
        final date = DateTime.utc(2026).add(Duration(days: i));
        await store.repo.saveDay(day(date.toIso8601String().substring(0, 10)));
      }
      remote.answer = (_) {
        backup = false;
        return const NutritionDaySaved(NutritionDayResult.stored);
      };
      await sync();
      expect([for (final b in remote.savedDays) b.length], [100]);
    });
  });

  test('days go in chunks of 100', () async {
    for (var i = 0; i < 205; i++) {
      final date = DateTime.utc(2026).add(Duration(days: i));
      await store.repo.saveDay(day(date.toIso8601String().substring(0, 10)));
    }
    expect(await sync(), NutritionSyncOutcome.done);
    expect([for (final b in remote.savedDays) b.length], [100, 100, 5]);
    expect(await store.queue.pending(), isEmpty);
  });

  test('refused stays on the phone and is not sent again', () async {
    remote.answer = (_) => const NutritionDaySaved(
      NutritionDayResult.refused,
      reason: 'day_out_of_range',
    );
    await store.repo.saveDay(day('2026-12-01'));
    expect(await sync(), NutritionSyncOutcome.done);
    await sync();
    expect(remote.savedDays, hasLength(1));
    expect(await stored(null, '2026-12-01'), isNotNull);
  });

  test("newer: the account's answer replaces the phone's", () async {
    await store.queue.setPullCursor(50);
    await store.repo.saveDay(day('2026-12-20'));
    remote
      ..answer = ((_) => const NutritionDaySaved(NutritionDayResult.newer))
      ..pages = [
        [
          RemoteNutritionDay(
            day: day(
              '2026-12-20',
              answer: NutritionAnswer.partly,
              at: DateTime.utc(2026, 12, 21),
            ),
            seq: 40,
          ),
        ],
      ];
    expect(await sync(), NutritionSyncOutcome.done);
    // Read from the start: the row may be behind the cursor.
    expect(remote.pulls, [0]);
    expect((await stored(null, '2026-12-20'))!.answer, NutritionAnswer.partly);
    expect(await store.queue.pending(), isEmpty);
  });

  test('an answer that settles nothing does not loop', () async {
    remote.answers = 0;
    await store.repo.saveDay(day('2026-12-20'));
    expect(await sync(), NutritionSyncOutcome.failed);
    expect(remote.savedDays, hasLength(1));
    expect(await store.queue.pending(), hasLength(1));
  });

  test('pull pages by the cursor until a short page', () async {
    final first = [
      for (var i = 0; i < 200; i++)
        RemoteNutritionDay(
          day: day(
            DateTime.utc(2026)
                .add(Duration(days: i))
                .toIso8601String()
                .substring(0, 10),
          ),
          seq: i + 1,
        ),
    ];
    remote.pages = [first, []];
    expect(await sync(), NutritionSyncOutcome.done);
    expect(remote.pulls, [0, 200]);
    expect(await store.queue.pullCursor(), 200);
  });

  test("the plans and shares replace the phone's", () async {
    remote
      ..plans = [
        RemoteCoachPlan(membershipId: coachA, version: 1, body: planBody()),
      ]
      ..shares = [share(coachA)];
    await sync();
    expect(ok(await store.repo.plan(coachA)), isNotNull);
    expect(ok(await store.repo.share(coachA)), isNotNull);
    remote
      ..plans = []
      ..shares = [];
    await sync();
    expect(ok(await store.repo.plan(coachA)), isNull);
    expect(ok(await store.repo.share(coachA)), isNull);
  });

  group('outcomes', () {
    for (final (failure, outcome) in const [
      (UnauthorizedFailure(), NutritionSyncOutcome.localOnly),
      (NetworkFailure(), NutritionSyncOutcome.retry),
      (ValidationFailure(), NutritionSyncOutcome.failed),
    ]) {
      test('$failure', () async {
        await store.repo.saveDay(day('2026-12-20'));
        remote.failWith = failure;
        expect(await sync(), outcome);
        remote
          ..failWith = null
          ..saveDaysFailure = failure;
        expect(await sync(), outcome);
        remote
          ..saveDaysFailure = null
          ..pullFailure = failure;
        expect(await sync(), outcome);
      });
    }

    test('own targets the account refuses do not hold the days', () async {
      await store.repo.saveOwnTargets(targets);
      await store.repo.saveDay(day('2026-12-20'));
      remote.ownFailure = const ValidationFailure();
      expect(await sync(), NutritionSyncOutcome.failed);
      expect(remote.sentKeys, hasLength(1));
    });
  });

  group('own targets', () {
    RemoteOwnTargets account(int version, {DateTime? at}) => RemoteOwnTargets(
      targets: otherTargets,
      version: version,
      updatedAt: at ?? DateTime.utc(2026, 12),
    );

    Future<(int, bool)> local() async {
      final own = (await store.queue.ownTargets())!;
      return (own.version, own.pending);
    }

    test('pending: saved on the stored version', () async {
      await store.repo.saveOwnTargets(targets);
      await sync();
      expect(remote.savedOwn, [(0, targets)]);
      expect(await local(), (1, false));
    });

    test('plan_changed, the phone newer: retried once', () async {
      await store.repo.saveOwnTargets(targets);
      remote
        ..changed = 1
        ..account = account(7);
      expect(await sync(), NutritionSyncOutcome.done);
      expect([for (final s in remote.savedOwn) s.$1], [0, 7]);
      expect(await local(), (8, false));
    });

    test('plan_changed, the account newer: taken', () async {
      await store.repo.saveOwnTargets(targets);
      remote
        ..changed = 1
        ..account = account(7, at: DateTime.utc(2027));
      await sync();
      expect(remote.savedOwn, hasLength(1));
      expect(await local(), (7, false));
      expect(ok(await store.repo.plan(null))!.targets, otherTargets);
    });

    test('plan_changed twice: later, not a loop', () async {
      await store.repo.saveOwnTargets(targets);
      remote
        ..changed = 5
        ..account = account(7);
      expect(await sync(), NutritionSyncOutcome.retry);
      expect(remote.savedOwn, hasLength(2));
    });

    test('nothing pending: a different version is taken', () async {
      remote.account = account(3);
      await sync();
      expect(await local(), (3, false));
      remote.account = account(4);
      await sync();
      expect(await local(), (4, false));
    });

    test('the account has none: sent again, numbers kept', () async {
      await store.repo.saveOwnTargets(targets);
      await sync();
      remote.account = null;
      await sync();
      expect(await local(), (0, true));
      await sync();
      expect(remote.savedOwn.last, (0, targets));
    });

    test('backup off: taken only when the phone has none', () async {
      backup = false;
      remote.account = account(3);
      await sync();
      expect(await local(), (3, false));
      remote.account = account(9);
      await sync();
      expect(await local(), (3, false));
      expect(remote.savedOwn, isEmpty);
    });
  });

  group('SetNutritionShare', () {
    SetNutritionShare set() => SetNutritionShare(
      remote,
      store.queue,
      now: () => DateTime(2026, 12, 20, 23, 30),
    );

    test("on starts from the phone's today, off removes it", () async {
      final on = ok(await set()(coachA, on: true));
      expect(on, share(coachA, '2026-12-20'));
      expect(remote.shareCalls, [(coachA, true, '2026-12-20')]);
      expect(ok(await store.repo.share(coachA)), on);
      expect(ok(await set()(coachA, on: false)), isNull);
      expect(ok(await store.repo.share(coachA)), isNull);
    });

    test('a failure changes nothing', () async {
      await store.queue.putShare(share(coachA));
      remote.failWith = const NetworkFailure();
      expect(await set()(coachA, on: false), isA<Failed<NutritionShare?>>());
      expect(ok(await store.repo.share(coachA)), isNotNull);
    });

    test('turning it on sends no earlier day', () async {
      backup = false;
      await store.repo.saveDay(day('2026-12-19', membershipId: coachA));
      await store.repo.saveDay(day('2026-12-20', membershipId: coachA));
      await set()(coachA, on: true);
      remote.shares = [share(coachA, '2026-12-20')];
      await sync();
      expect(remote.sentKeys, ['$coachA 2026-12-20']);
    });
  });

  group('during a run', () {
    Future<void> waiting(int count, {String? source = coachA}) async {
      for (var i = 0; i < count; i++) {
        final at = DateTime.utc(2026).add(Duration(days: i));
        await store.repo.saveDay(
          day(at.toIso8601String().substring(0, 10), membershipId: source),
        );
      }
    }

    test('sharing turned off stops the next batch', () async {
      backup = false;
      remote.shares = [share(coachA, '2026-01-01')];
      await waiting(150);
      remote.onSaveDays = () => store.queue.removeShare(coachA);
      await sync();
      expect(remote.savedDays, hasLength(1));
      expect(remote.savedDays.single, hasLength(100));
    });

    test('with backup on a removed share changes nothing', () async {
      remote.shares = [share(coachA, '2026-01-01')];
      await waiting(150);
      remote.onSaveDays = () => store.queue.removeShare(coachA);
      await sync();
      expect(remote.sentKeys, hasLength(150));
    });

    test('a share list read before the change does not undo it', () async {
      backup = false;
      await store.queue.putShare(share(coachA, '2026-01-01'));
      remote
        ..shares = [share(coachA, '2026-01-01')]
        ..onMyShares = () => store.queue.removeShare(coachA);
      await waiting(1);
      await sync();
      expect(await store.queue.shares(), isEmpty);
      expect(remote.savedDays, isEmpty);
    });

    test('another person: their coach data goes before anything', () async {
      await sync();
      await store.queue.putShare(share(coachB));
      await store.queue.setPullCursor(9);
      remote.person = 'person-2';
      await sync();
      expect(await store.queue.shares(), isEmpty);
      expect(remote.pulls.last, 0);
    });
  });
}
