import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_plan.dart';
import 'package:gym_tracker/features/gym/domain/usecases/sync_gym_plan.dart';
import 'package:gym_tracker/features/workout/data/datasources/plan_templates.dart';
import 'package:gym_tracker/features/workout/data/repositories/local_workout_repository.dart';
import 'package:gym_tracker/features/workout/domain/entities/chosen_day.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_draft.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/plan_sync_fakes.dart';

void main() {
  late FakePlanServer server;
  late MemoryPlanStore store;
  late LocalWorkoutRepository workouts;
  final now = DateTime.utc(2026, 11, 3, 10);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    workouts = LocalWorkoutRepository(await SharedPreferences.getInstance());
    server = FakePlanServer();
    store = MemoryPlanStore();
  });

  SyncGymPlan sync() => SyncGymPlan(server, store, workouts, now: () => now);

  PlanSyncOutcome outcome(Result<PlanSyncOutcome> r) =>
      (r as Success<PlanSyncOutcome>).value;

  test(
    'the first plan is stored, with no toast (nothing changed for them)',
    () async {
      server.plan = gymPlan(updatedBy: 'captain');
      final o = outcome(await sync()('m1'));
      expect(o.replaced, isTrue);
      expect(o.toast, isFalse);
      expect(store.data['m1']!.version, 1);
    },
  );

  test(
    'a captain change replaces the local plan and shows the toast once',
    () async {
      store.data['m1'] = const StoredGymPlan(
        plan: PlanTemplates.fiveDaySplit,
        version: 1,
        seenVersion: 1,
      );
      server.plan = gymPlan(
        version: 2,
        updatedBy: 'captain',
        plan: renamedDay1(),
      );
      final o = outcome(await sync()('m1'));
      expect(o.replaced, isTrue);
      expect(o.toast, isTrue);
      expect(store.data['m1']!.plan.days.first.name.en, 'Renamed');
      expect(store.data['m1']!.seenVersion, 2);
      // The same version again: nothing, and no second toast.
      final again = outcome(await sync()('m1'));
      expect(again.replaced, isFalse);
      expect(again.toast, isFalse);
    },
  );

  test('my own change coming back is not announced', () async {
    store.data['m1'] = const StoredGymPlan(
      plan: PlanTemplates.fiveDaySplit,
      version: 1,
      seenVersion: 1,
    );
    server.plan = gymPlan(version: 2, updatedBy: 'm1', plan: renamedDay1());
    final o = outcome(await sync()('m1'));
    expect(o.replaced, isTrue);
    expect(o.toast, isFalse);
  });

  test('an older version never replaces a newer local plan', () async {
    store.data['m1'] = StoredGymPlan(plan: renamedDay1(), version: 5);
    for (final v in [1, 4]) {
      server.plan = gymPlan(version: v, updatedBy: 'captain');
      expect(outcome(await sync()('m1')).replaced, isFalse, reason: '$v');
    }
    expect(store.data['m1']!.plan.days.first.name.en, 'Renamed');
  });

  group('the same version', () {
    /// The server's plan with the coach's fields the phone's copy (saved by
    /// an older app) lacks.
    final withNote = coachPlan(note: 'Knees out', target: 100);
    final without = coachPlan();

    test('with other content replaces the copy, with no toast', () async {
      store.data['m1'] = StoredGymPlan(
        plan: without,
        version: 5,
        seenVersion: 4,
      );
      server.plan = gymPlan(version: 5, updatedBy: 'captain', plan: withNote);
      final o = outcome(await sync()('m1'));
      expect(o.replaced, isTrue);
      expect(o.toast, isFalse);
      final stored = store.data['m1']!;
      expect(stored.plan.days.first.exercises.first.coachNote, 'Knees out');
      expect(stored.plan.days.first.exercises.first.targetWeight, 100);
      expect(stored.version, 5);
      expect(stored.seenVersion, 4);
    });

    test('with the same content changes nothing', () async {
      final stored = StoredGymPlan(plan: withNote, version: 5);
      store.data['m1'] = stored;
      server.plan = gymPlan(version: 5, updatedBy: 'captain', plan: withNote);
      expect(outcome(await sync()('m1')).replaced, isFalse);
      expect(store.data['m1'], same(stored));
    });

    test('during a workout nothing changes and nothing waits', () async {
      final stored = StoredGymPlan(plan: without, version: 5);
      store.data['m1'] = stored;
      await workouts.saveDraft(
        WorkoutDraft(dayId: without.days.first.id, startedAt: now),
      );
      server.plan = gymPlan(version: 5, updatedBy: 'captain', plan: withNote);
      final o = outcome(await sync()('m1'));
      expect((o.replaced, o.deferred, o.toast), (false, false, false));
      expect(store.data['m1'], same(stored));

      // The next sync after the workout does it, still with no toast.
      await workouts.saveDraft(null);
      final after = outcome(await sync()('m1'));
      expect((after.replaced, after.toast), (true, false));
    });

    test('offline keeps the copy, note and all', () async {
      store.data['m1'] = StoredGymPlan(plan: withNote, version: 5);
      server.failFetch = const NetworkFailure();
      expect(outcome(await sync()('m1')).offline, isTrue);
      expect(store.data['m1']!.plan, isNot(isNull));
      expect(
        store.data['m1']!.plan.days.first.exercises.first.coachNote,
        'Knees out',
      );
    });

    test('an unsent edit still goes first', () async {
      server.plan = gymPlan(version: 5, updatedBy: 'm1', plan: without);
      store.data['m1'] = StoredGymPlan(
        plan: withNote,
        version: 5,
        unsynced: true,
      );
      final o = outcome(await sync()('m1'));
      expect(o.uploaded, isTrue);
      expect(server.saves, 1);
      expect(store.data['m1']!.version, 6);
    });
  });

  test(
    'the waiting workout stays the same after the captain reorders days',
    () async {
      await workouts.savePlan(PlanTemplates.fiveDaySplit);
      final days = PlanTemplates.fiveDaySplit.days;
      await workouts.saveSession(
        WorkoutSession(
          dayId: days[0].id,
          finishedAt: now.subtract(const Duration(days: 1)),
          sets: const [],
          membershipId: 'm1',
        ),
      );
      store.data['m1'] = const StoredGymPlan(
        plan: PlanTemplates.fiveDaySplit,
        version: 1,
      );
      // Day 3 is put before day 2: by the history alone day 3 would now wait,
      // but the member was about to do day 2.
      server.plan = gymPlan(
        version: 2,
        updatedBy: 'captain',
        plan: WorkoutPlan(days: [days[0], days[2], days[1], ...days.skip(3)]),
      );
      await sync()('m1');
      final chosen =
          (await workouts.loadChosenDay() as Success<ChosenDay?>).value;
      expect(chosen?.dayId, days[1].id);
      expect(chosen?.byEdit, isTrue);
    },
  );

  test(
    'when the waiting day is deleted, the next one after it waits',
    () async {
      await workouts.savePlan(PlanTemplates.fiveDaySplit);
      final days = PlanTemplates.fiveDaySplit.days;
      await workouts.saveSession(
        WorkoutSession(
          dayId: days[0].id,
          finishedAt: now.subtract(const Duration(days: 1)),
          sets: const [],
          membershipId: 'm1',
        ),
      );
      store.data['m1'] = const StoredGymPlan(
        plan: PlanTemplates.fiveDaySplit,
        version: 1,
      );
      server.plan = gymPlan(
        version: 2,
        updatedBy: 'captain',
        plan: planWithout(PlanTemplates.fiveDaySplit, days[1].id),
      );
      await sync()('m1');
      // The history alone already points at day 3: no pin is needed.
      final chosen =
          (await workouts.loadChosenDay() as Success<ChosenDay?>).value;
      expect(chosen, isNull);
    },
  );

  test(
    'a workout in progress is untouched; the plan waits until it ends',
    () async {
      store.data['m1'] = const StoredGymPlan(
        plan: PlanTemplates.fiveDaySplit,
        version: 1,
        seenVersion: 1,
      );
      await workouts.saveDraft(
        WorkoutDraft(
          dayId: PlanTemplates.fiveDaySplit.days.first.id,
          startedAt: now,
        ),
      );
      server.plan = gymPlan(
        version: 2,
        updatedBy: 'captain',
        plan: renamedDay1(),
      );
      final o = outcome(await sync()('m1'));
      expect(o.deferred, isTrue);
      expect(o.replaced, isFalse);
      expect(o.toast, isTrue, reason: 'they are told right away');
      expect(store.data['m1']!.plan.days.first.name.en, isNot('Renamed'));
      expect(store.data['m1']!.pending?.version, 2);

      // The workout ends; the new plan applies, without a second toast.
      await workouts.saveDraft(null);
      final applied = outcome(await sync().applyPending('m1'));
      expect(applied.replaced, isTrue);
      expect(store.data['m1']!.plan.days.first.name.en, 'Renamed');
      expect(store.data['m1']!.pending, isNull);
      expect(outcome(await sync().applyPending('m1')).replaced, isFalse);
    },
  );

  group('a plan edit made offline', () {
    StoredGymPlan offlineEdit({int base = 1}) => StoredGymPlan(
      plan: renamedDay1(),
      version: base,
      seenVersion: base,
      unsynced: true,
    );

    test('is sent first, on the version it was made on', () async {
      server.plan = gymPlan(updatedBy: 'm1');
      store.data['m1'] = offlineEdit();
      final o = outcome(await sync()('m1'));
      expect(o.uploaded, isTrue);
      expect(o.replaced, isFalse);
      expect(o.toast, isFalse);
      expect(server.plan!.version, 2);
      expect(server.plan!.plan.days.first.name.en, 'Renamed');
      final stored = store.data['m1']!;
      expect(stored.unsynced, isFalse);
      expect(stored.version, 2);
      expect(stored.plan.days.first.name.en, 'Renamed');
    });

    test('still offline: kept, and sent next time', () async {
      server
        ..plan = gymPlan(updatedBy: 'm1')
        ..failSave = const NetworkFailure();
      store.data['m1'] = offlineEdit();
      expect(outcome(await sync()('m1')).offline, isTrue);
      expect(store.data['m1']!.unsynced, isTrue);
      expect(server.fetches, 0);

      server.failSave = null;
      expect(outcome(await sync()('m1')).uploaded, isTrue);
      expect(store.data['m1']!.unsynced, isFalse);
    });

    test('the captain changed the plan meanwhile: the captain wins', () async {
      server.plan = gymPlan(version: 2, updatedBy: 'captain');
      store.data['m1'] = offlineEdit();
      final o = outcome(await sync()('m1'));
      expect(o.dropped, isTrue);
      expect(o.replaced, isTrue);
      expect(o.toast, isTrue);
      final stored = store.data['m1']!;
      expect(stored.unsynced, isFalse);
      expect(stored.version, 2);
      expect(stored.plan.days.first.name.en, isNot('Renamed'));
    });

    test('refused (right taken away): the server plan replaces it', () async {
      server
        ..plan = gymPlan(updatedBy: 'captain')
        ..failSave = const UnauthorizedFailure();
      store.data['m1'] = offlineEdit();
      final o = outcome(await sync()('m1'));
      expect(o.dropped, isTrue);
      expect(o.replaced, isTrue);
      expect(store.data['m1']!.plan.days.first.name.en, isNot('Renamed'));
      expect(store.data['m1']!.unsynced, isFalse);
    });

    test('refused, then offline: not sent again', () async {
      server
        ..plan = gymPlan(version: 2, updatedBy: 'captain')
        ..failFetch = const NetworkFailure();
      store.data['m1'] = offlineEdit();
      expect(outcome(await sync()('m1')).offline, isTrue);
      expect(store.data['m1']!.unsynced, isFalse);
      expect(server.saves, 1);
    });
  });

  test('offline keeps the local copy and says so', () async {
    store.data['m1'] = const StoredGymPlan(
      plan: PlanTemplates.fiveDaySplit,
      version: 3,
    );
    for (final f in [const NetworkFailure(), const TimeoutFailure()]) {
      server.failFetch = f;
      final o = outcome(await sync()('m1'));
      expect(o.offline, isTrue);
      expect(o.replaced, isFalse);
    }
    expect(store.data['m1']!.version, 3);
  });

  test('another failure is reported, and nothing changes', () async {
    store.data['m1'] = const StoredGymPlan(
      plan: PlanTemplates.fiveDaySplit,
      version: 3,
    );
    server.failFetch = const UnauthorizedFailure();
    final r = await sync()('m1');
    expect((r as Failed<PlanSyncOutcome>).failure, isA<UnauthorizedFailure>());
    expect(store.data['m1']!.version, 3);
  });

  test('a plan the captain took away clears the copy', () async {
    store.data['m1'] = const StoredGymPlan(
      plan: PlanTemplates.fiveDaySplit,
      version: 3,
    );
    server.plan = null;
    final o = outcome(await sync()('m1'));
    expect(o.replaced, isTrue);
    expect(store.data, isEmpty);
  });

  test('no plan at all is not an error', () async {
    server.plan = null;
    final o = outcome(await sync()('m1'));
    expect(o.replaced, isFalse);
  });

  test("only this membership's workout in progress holds the plan", () async {
    store.data['m1'] = const StoredGymPlan(
      plan: PlanTemplates.fiveDaySplit,
      version: 1,
    );
    server.plan = gymPlan(version: 2, plan: renamedDay1());
    final draft = WorkoutDraft(dayId: 'day-1', startedAt: now);
    await workouts.saveDraft(draft);
    await workouts.forWorkspace('other').saveDraft(draft);
    final own = workouts.forWorkspace('m1');

    final o = outcome(
      await SyncGymPlan(server, store, own, now: () => now)('m1'),
    );
    expect(o.deferred, isFalse);
    expect(o.replaced, isTrue);

    await own.saveDraft(draft);
    server.plan = gymPlan(version: 3);
    final held = outcome(
      await SyncGymPlan(server, store, own, now: () => now)('m1'),
    );
    expect(held.deferred, isTrue);
    expect(store.data['m1']!.version, 2);
  });
}

/// A one-exercise plan, with the coach's fields when given.
WorkoutPlan coachPlan({String? note, double? target}) => WorkoutPlan(
  days: [
    WorkoutDay(
      id: 'd1',
      name: const LocalizedName(ar: 'رجل', en: 'Legs'),
      exercises: [
        Exercise(
          id: 'squat',
          name: const LocalizedName(ar: 'سكوات', en: 'Squat'),
          coachNote: note,
          targetWeight: target,
        ),
      ],
    ),
  ],
);
