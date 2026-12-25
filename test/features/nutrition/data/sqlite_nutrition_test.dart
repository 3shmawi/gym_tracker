import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/nutrition/data/sqlite_nutrition_repository.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_share.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_targets.dart';
import 'package:gym_tracker/features/nutrition/domain/repositories/nutrition_repositories.dart';

import '../helpers.dart';

void main() {
  late NutritionStore store;

  setUp(() async => store = await NutritionStore.open());
  tearDown(() => store.close());

  SqliteNutritionRepository repo() => store.repo;

  test(
    'own targets are stored, wait to be sent and fire the streams',
    () async {
      var saves = 0;
      var changes = 0;
      repo().saves.listen((_) => saves++);
      repo().changes.listen((_) => changes++);
      expect(ok(await repo().plan(null)), isNull);
      ok(await repo().saveOwnTargets(targets));
      await pumpEventQueue();
      expect((saves, changes), (1, 1));
      final plan = ok(await repo().plan(null))!;
      expect(plan.targets, targets);
      expect(plan.version, 0);
      final local = (await store.queue.ownTargets())!;
      expect(local.pending, isTrue);

      // The clock stepping back never makes an edit look older.
      store.now = DateTime.utc(2020);
      await repo().saveOwnTargets(otherTargets);
      final next = (await store.queue.ownTargets())!;
      expect(next.editedAt.isAfter(local.editedAt), isTrue);
    },
  );

  test('targets with a problem are refused', () async {
    final result = await repo().saveOwnTargets(
      const NutritionTargets(protein: 1, carbs: 1, fat: 1),
    );
    expect((result as Failed<void>).failure, isA<ValidationFailure>());
    expect(ok(await repo().plan(null)), isNull);
  });

  test('hostile days are refused and nothing is stored', () async {
    for (final bad in [
      day("2026-12-20'; DROP TABLE meta;--"),
      day(''),
      day('2026-02-30'),
      day('2026-12-20', waterMl: -1),
      day('2026-12-20', waterMl: 20001),
      day('2026-12-20', membershipId: ''),
      NutritionDay(
        day: '2026-12-20',
        planVersion: 0,
        updatedAt: DateTime.utc(2026),
      ),
    ]) {
      expect(await repo().saveDay(bad), isA<Failed<void>>());
    }
    expect(await store.db.query('nutrition_days'), isEmpty);
    expect(
      await repo().saveDay(day('2026-12-20', waterMl: 20000)),
      isA<Success<void>>(),
    );
  });

  test('days are kept per source, listed by date', () async {
    await repo().saveDay(day('2026-12-20'));
    await repo().saveDay(day('2026-12-18'));
    await repo().saveDay(day('2026-12-19', membershipId: coachA));
    final own = ok(await repo().days(null, '2026-12-14', '2026-12-20'));
    expect([for (final d in own) d.day], ['2026-12-18', '2026-12-20']);
    expect(ok(await repo().day(coachA, '2026-12-19'))!.membershipId, coachA);
    expect(ok(await repo().day(coachB, '2026-12-19')), isNull);
  });

  test(
    'an unreadable row is skipped on read and marked when sending',
    () async {
      await repo().saveDay(day('2026-12-20'));
      await repo().saveDay(day('2026-12-19'));
      await store.db.update('nutrition_days', {
        'followed': 'perhaps',
      }, where: "day = '2026-12-19'");
      expect(
        ok(await repo().days(null, '2026-01-01', '2027-01-01')),
        hasLength(1),
      );
      expect(ok(await repo().day(null, '2026-12-19')), isNull);
      expect(
        [for (final d in await store.queue.pending()) d.day],
        ['2026-12-20'],
      );
      final row = (await store.db.query(
        'nutrition_days',
        where: "day = '2026-12-19'",
      )).single;
      expect(row['sync_problem'], 'unreadable');
    },
  );

  test('synced, refused and newer edits', () async {
    await repo().saveDay(day('2026-12-20'));
    final sent = (await store.queue.pending()).single;
    // Edited after it was sent: stays queued.
    await repo().saveDay(day('2026-12-20', answer: NutritionAnswer.partly));
    await store.queue.markSynced(null, '2026-12-20', sent.updatedAt);
    await store.queue.markProblem(null, '2026-12-20', sent.updatedAt, 'x');
    final again = (await store.queue.pending()).single;
    expect(again.answer, NutritionAnswer.partly);
    expect(again.updatedAt.isAfter(sent.updatedAt), isTrue);

    await store.queue.markProblem(null, '2026-12-20', again.updatedAt, 'bad');
    expect(await store.queue.pending(), isEmpty);
    // An edit clears the refusal.
    await repo().saveDay(day('2026-12-20'));
    final third = (await store.queue.pending()).single;
    await store.queue.markSynced(null, '2026-12-20', third.updatedAt);
    expect(await store.queue.pending(), isEmpty);
  });

  test('pull: an unsent edit wins, else the newest', () async {
    RemoteNutritionDay remote(NutritionAnswer a, int hour, int seq) =>
        RemoteNutritionDay(
          day: day(
            '2026-12-20',
            answer: a,
            at: DateTime.utc(2026, 12, 20, hour),
          ),
          seq: seq,
        );
    Future<NutritionAnswer?> stored() async =>
        ok(await repo().day(null, '2026-12-20'))!.answer;

    await repo().saveDay(day('2026-12-20'));
    await store.queue.applyRemote([remote(NutritionAnswer.partly, 23, 1)]);
    expect(await stored(), NutritionAnswer.followed);

    final sent = (await store.queue.pending()).single;
    await store.queue.markSynced(null, '2026-12-20', sent.updatedAt);
    await store.queue.applyRemote([remote(NutritionAnswer.partly, 9, 2)]);
    expect(await stored(), NutritionAnswer.followed);
    await store.queue.applyRemote([remote(NutritionAnswer.partly, 11, 3)]);
    expect(await stored(), NutritionAnswer.partly);
    expect(await store.queue.pending(), isEmpty);
  });

  test('coach plans: cached as received, seen version kept', () async {
    final body = {...planBody(note: 'Protein first.'), 'meals': <Object?>[]};
    RemoteCoachPlan plan(int v, [String m = coachA]) =>
        RemoteCoachPlan(membershipId: m, version: v, body: body);

    await store.queue.replaceCoachPlans([plan(1), plan(1, coachB)]);
    var mine = ok(await repo().plan(coachA))!;
    expect(
      (mine.version, mine.seenVersion, mine.note),
      (1, null, 'Protein first.'),
    );
    final raw =
        (await store.db.query(
              'nutrition_plans',
              where: 'source = ?',
              whereArgs: [coachA],
            )).single['body']!
            as String;
    expect(jsonDecode(raw), body);

    await repo().markPlanSeen(coachA);
    await store.queue.replaceCoachPlans([plan(2)]);
    mine = ok(await repo().plan(coachA))!;
    expect(mine.changedSinceSeen, isTrue);
    // The other one is gone.
    expect(ok(await repo().plan(coachB)), isNull);
    // A version that went back is a new plan.
    await store.queue.replaceCoachPlans([plan(1)]);
    expect(ok(await repo().plan(coachA))!.seenVersion, isNull);
    // Own targets are untouched by all this.
    await repo().saveOwnTargets(targets);
    await store.queue.replaceCoachPlans([]);
    expect(ok(await repo().plan(null)), isNotNull);
    expect(ok(await repo().plan(coachA)), isNull);
  });

  test('a plan body the app cannot read shows nothing', () async {
    await store.queue.replaceCoachPlans([
      const RemoteCoachPlan(
        membershipId: coachA,
        version: 1,
        body: {'targets': 'lots'},
      ),
    ]);
    expect(ok(await repo().plan(coachA)), isNull);
    await store.db.update('nutrition_plans', {'body': '{broken'});
    expect(ok(await repo().plan(coachA)), isNull);
  });

  test('shares are replaced, put and removed', () async {
    const a = NutritionShare(membershipId: coachA, since: '2026-12-20');
    await store.queue.replaceShares([a]);
    expect(ok(await repo().share(coachA)), a);
    await store.queue.replaceShares([]);
    expect(ok(await repo().share(coachA)), isNull);
    await store.queue.putShare(a);
    await store.queue.removeShare(coachA);
    expect(ok(await repo().share(coachA)), isNull);
  });

  Future<void> everything() async {
    await repo().saveOwnTargets(targets);
    await repo().saveDay(day('2026-12-20'));
    await repo().saveDay(day('2026-12-20', membershipId: coachA));
    await store.queue.replaceCoachPlans([
      RemoteCoachPlan(membershipId: coachA, version: 1, body: planBody()),
    ]);
    await store.queue.replaceShares([
      const NutritionShare(membershipId: coachA, since: '2026-12-20'),
    ]);
    await store.queue.setPullCursor(9);
    await repo().setHideCalories(value: true);
    await repo().setShareAsked(coachA);
    await repo().setAdultConfirmed();
    await store.private.setMeta('other', '1');
  }

  test('settings are kept in meta', () async {
    expect(ok(await repo().hideCalories()), isFalse);
    expect(ok(await repo().adultConfirmed()), isFalse);
    expect(ok(await repo().shareAsked(coachA)), isFalse);
    await everything();
    expect(ok(await repo().hideCalories()), isTrue);
    expect(ok(await repo().adultConfirmed()), isTrue);
    expect(ok(await repo().shareAsked(coachA)), isTrue);
    expect(ok(await repo().shareAsked(coachB)), isFalse);
    await repo().setHideCalories(value: false);
    expect(ok(await repo().hideCalories()), isFalse);
  });

  test('clearAccountData keeps days and own targets', () async {
    await everything();
    await repo().clearAccountData();
    expect(ok(await repo().plan(null)), isNotNull);
    expect(ok(await repo().plan(coachA)), isNull);
    expect(ok(await repo().share(coachA)), isNull);
    expect(await store.queue.pullCursor(), 0);
    expect(ok(await repo().shareAsked(coachA)), isFalse);
    expect(ok(await repo().hideCalories()), isTrue);
    expect(await store.db.query('nutrition_days'), hasLength(2));
  });

  test('clear leaves nothing about nutrition', () async {
    await everything();
    await repo().clear();
    for (final table in [
      'nutrition_plans',
      'nutrition_days',
      'nutrition_shares',
    ]) {
      expect(await store.db.query(table), isEmpty, reason: table);
    }
    expect([for (final r in await store.db.query('meta')) r['key']], ['other']);
  });

  test("resetAll: the account's data was erased", () async {
    await everything();
    final own = (await store.queue.ownTargets())!;
    await store.queue.markOwnSynced(own.editedAt, 4);
    for (final d in await store.queue.pending()) {
      await store.queue.markProblem(d.membershipId, d.day, d.updatedAt, 'x');
    }
    await store.queue.resetAll();
    expect(await store.queue.pending(), hasLength(2));
    expect(await store.queue.pullCursor(), 0);
    expect(ok(await repo().share(coachA)), isNull);
    expect(ok(await repo().plan(coachA)), isNotNull);
    final after = (await store.queue.ownTargets())!;
    expect((after.version, after.pending), (0, true));
    final rows = await store.db.query('nutrition_days');
    expect(rows.map((r) => r['server_seq']).toSet(), {null});
  });

  test('a newer own edit stays queued on the stored version', () async {
    await repo().saveOwnTargets(targets);
    final sent = (await store.queue.ownTargets())!;
    await repo().saveOwnTargets(otherTargets);
    await store.queue.markOwnSynced(sent.editedAt, 3);
    final now = (await store.queue.ownTargets())!;
    expect((now.version, now.pending, now.targets), (3, true, otherTargets));
    // The account's row never replaces an unsent edit it wasn't weighed
    // against.
    await store.queue.takeOwnTargets(
      RemoteOwnTargets(
        targets: targets,
        version: 5,
        updatedAt: DateTime.utc(2027),
      ),
      replacing: sent.editedAt,
    );
    expect((await store.queue.ownTargets())!.targets, otherTargets);
  });

  test('unreadable own targets are never sent', () async {
    await repo().saveOwnTargets(targets);
    await store.db.update('nutrition_plans', {'body': 'nope'});
    expect(await store.queue.ownTargets(), isNull);
    expect((await store.db.query('nutrition_plans')).single['pending'], 0);
  });

  test('database errors carry only the step', () async {
    await store.db.execute('DROP TABLE nutrition_days');
    final result = await repo().saveDay(day('2026-12-20', waterMl: 1234));
    final failure = (result as Failed<void>).failure;
    expect('${failure.cause}', 'NutritionStoreError(day_save)');
    await expectLater(
      store.queue.pending(),
      throwsA(isA<NutritionStoreError>()),
    );
  });

  test('unavailable: reads fail, clear is remembered', () async {
    var erases = 0;
    final none = UnavailableNutritionRepository(onClear: () async => erases++);
    expect(
      (await none.plan(null) as Failed<Object?>).failure,
      isA<NutritionUnavailableFailure>(),
    );
    expect(await none.saveDay(day('2026-12-20')), isA<Failed<void>>());
    expect(await none.clearAccountData(), isA<Failed<void>>());
    expect(await none.clear(), isA<Success<void>>());
    expect(erases, 1);
  });

  test('the empty queue holds nothing', () async {
    const queue = EmptyNutritionQueue();
    await queue.resetAll();
    expect(await queue.pending(), isEmpty);
    expect(await queue.pullCursor(), 0);
    expect(await queue.ownTargets(), isNull);
  });

  test('another person on the phone: the account data goes', () async {
    await everything();
    await store.queue.startFor('me');
    expect(ok(await repo().plan(coachA)), isNotNull);
    expect(await store.queue.pullCursor(), isNot(0));
    await store.queue.startFor('me');
    expect(ok(await repo().plan(coachA)), isNotNull);
    await store.queue.startFor('someone else');
    expect(ok(await repo().plan(coachA)), isNull);
    expect(ok(await repo().share(coachA)), isNull);
    expect(ok(await repo().shareAsked(coachA)), isFalse);
    expect(await store.queue.pullCursor(), 0);
    expect(ok(await repo().plan(null)), isNotNull);
    expect(await store.db.query('nutrition_days'), hasLength(2));
  });

  test("saved own targets are not taken for another person's", () async {
    await store.queue.startFor('me');
    await repo().saveOwnTargets(targets);
    final mine = (await store.queue.ownTargets())!;
    await store.queue.markOwnSynced(mine.editedAt, 3);
    await store.queue.startFor('me');
    expect((await store.queue.ownTargets())!.version, 3);
    await store.queue.startFor('someone else');
    final own = (await store.queue.ownTargets())!;
    expect(own.version, 0);
    expect(own.pending, isFalse);
  });

  test('clear and clearAccountData forget the person', () async {
    for (final erase in [repo().clear, repo().clearAccountData]) {
      await store.queue.startFor('me');
      await erase();
      expect(
        await store.db.query('meta', where: "key = 'nutrition.person'"),
        isEmpty,
      );
    }
  });

  test('hasUnsent: waiting and refused days, pending own targets', () async {
    expect(await store.queue.hasUnsent(), isFalse);
    await repo().saveDay(day('2026-12-20'));
    expect(await store.queue.hasUnsent(), isTrue);
    final sent = (await store.queue.pending()).single;
    await store.queue.markProblem(null, sent.day, sent.updatedAt, 'refused');
    expect(await store.queue.pending(), isEmpty);
    expect(await store.queue.hasUnsent(), isTrue);
    await store.queue.markSynced(null, sent.day, sent.updatedAt);
    expect(await store.queue.hasUnsent(), isFalse);
    await repo().saveOwnTargets(targets);
    expect(await store.queue.hasUnsent(), isTrue);
    final own = (await store.queue.ownTargets())!;
    await store.queue.markOwnSynced(own.editedAt, 1);
    expect(await store.queue.hasUnsent(), isFalse);
  });

  test('replaceShares read before a local change is skipped', () async {
    final before = store.queue.shareRevision;
    await store.queue.putShare(
      const NutritionShare(membershipId: coachA, since: '2026-12-20'),
    );
    await store.queue.replaceShares(const [], revision: before);
    expect(await store.queue.shares(), hasLength(1));
    await store.queue.replaceShares(
      const [],
      revision: store.queue.shareRevision,
    );
    expect(await store.queue.shares(), isEmpty);
  });
}
