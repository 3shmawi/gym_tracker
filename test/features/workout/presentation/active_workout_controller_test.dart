import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/workout/data/datasources/plan_templates.dart';
import 'package:gym_tracker/features/workout/data/repositories/local_workout_repository.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_draft.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/presentation/active_workout_controller.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/scoped_workout_repository.dart';

T ok<T>(Result<T> r) => (r as Success<T>).value;

void main() {
  late LocalWorkoutRepository repo;
  var now = DateTime(2026, 11, 2, 18);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    repo = LocalWorkoutRepository(await SharedPreferences.getInstance());
    now = DateTime(2026, 11, 2, 18);
    await repo.savePlan(PlanTemplates.fiveDaySplit);
    await repo.saveSession(
      WorkoutSession(
        dayId: legacyDayId(4),
        finishedAt: DateTime(2026, 10, 30),
        sets: [
          for (var i = 0; i < 3; i++)
            const LoggedSet(
              exerciseId: 'wide_lat_pulldown',
              weight: 50,
              reps: 12,
            ),
        ],
      ),
    );
  });

  Future<ProviderContainer> start(int day) async {
    await repo.saveDraft(WorkoutDraft(dayId: legacyDayId(day), startedAt: now));
    final c = ProviderContainer(
      overrides: [
        workoutRepositoryProvider.overrideWithValue(repo),
        clockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(c.dispose);
    await c.read(activeWorkoutControllerProvider.future);
    return c;
  }

  ActiveWorkout state(ProviderContainer c) =>
      c.read(activeWorkoutControllerProvider).value!;
  ActiveWorkoutController ctl(ProviderContainer c) =>
      c.read(activeWorkoutControllerProvider.notifier);

  test('no draft → null', () async {
    final c = ProviderContainer(
      overrides: [workoutRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(c.dispose);
    expect(await c.read(activeWorkoutControllerProvider.future), isNull);
  });

  test(
    'a draft for a day the plan no longer has → null, not a crash',
    () async {
      await repo.saveDraft(
        WorkoutDraft(dayId: legacyDayId(99), startedAt: now),
      );
      final c = ProviderContainer(
        overrides: [workoutRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(c.dispose);
      expect(await c.read(activeWorkoutControllerProvider.future), isNull);
    },
  );

  test('logging saves the set, starts the rest and moves to set 2', () async {
    final c = await start(0);
    expect(state(c).cursor!.exerciseIndex, 0);
    await ctl(c).logSet(weight: 22.5, reps: 12);

    final s = state(c);
    expect(s.draft.sets.single.weight, 22.5);
    expect(s.draft.restEndsAt, now.add(const Duration(seconds: 90)));
    expect((s.cursor!.exerciseIndex, s.cursor!.setNumber), (0, 2));
    // Saved to the phone right away.
    expect(ok(await repo.loadDraft())!.sets, hasLength(1));
  });

  test("the second exercise starts at last time's second set", () async {
    final c = await start(0);
    for (var i = 0; i < 3; i++) {
      await ctl(c).logSet(weight: 22.5, reps: 12);
    }
    final cursor = state(c).cursor!;
    expect(cursor.exerciseIndex, 1);
    // Last time 50×12 ×3: the home screen suggests 52.5 (↑), the dock
    // starts at 50 and the member adds the step if they want it.
    expect(cursor.weight, 50);
    expect(state(c).previews[1].suggestion.weight, 52.5);
  });

  group('out of order (field test 2026-11-03)', () {
    test('alternate two exercises: A1, B1, A2, B2…', () async {
      final c = await start(0);
      await ctl(c).logSet(weight: 20, reps: 12); // A1
      await ctl(c).pick(1);
      expect(state(c).cursor!.exerciseIndex, 1, reason: 'B now');
      expect(state(c).draft.restEndsAt, isNotNull, reason: 'rest kept');
      await ctl(c).logSet(weight: 50, reps: 12); // B1
      expect(
        (state(c).cursor!.exerciseIndex, state(c).cursor!.setNumber),
        (1, 2),
        reason: 'stays on the picked exercise',
      );
      await ctl(c).pick(0);
      expect(
        (state(c).cursor!.exerciseIndex, state(c).cursor!.setNumber),
        (0, 2),
      );
      // Kept on the phone: survives a killed app.
      expect(ok(await repo.loadDraft())!.focusId, state(c).day.exercises[0].id);
    });

    test('a finished pick goes back to the plan', () async {
      final c = await start(0);
      await ctl(c).pick(1);
      final b = state(c).day.exercises[1];
      for (var i = 0; i < b.targetSets; i++) {
        await ctl(c).logSet(weight: 50, reps: 12);
      }
      expect(state(c).draft.focusId, isNull);
      expect(state(c).cursor!.exerciseIndex, 0);
    });

    test('finished, current or out-of-range picks are ignored', () async {
      final c = await start(0);
      final a = state(c).day.exercises[0];
      for (var i = 0; i < a.targetSets; i++) {
        await ctl(c).logSet(weight: 20, reps: 12);
      }
      final before = state(c).draft;
      await ctl(c).pick(0);
      await ctl(c).pick(-1);
      await ctl(c).pick(999);
      await ctl(c).pick(state(c).cursor!.exerciseIndex);
      expect(state(c).draft.focusId, before.focusId);
    });
  });

  test('+15 s and skip change the rest', () async {
    final c = await start(0);
    await ctl(c).logSet(weight: 20, reps: 12);
    await ctl(c).addRest(const Duration(seconds: 15));
    expect(state(c).draft.restEndsAt, now.add(const Duration(seconds: 105)));
    await ctl(c).endRest();
    expect(state(c).draft.restEndsAt, isNull);
  });

  test('superset: no rest after A, rest after B (day 2)', () async {
    final c = await start(1);
    for (var i = 0; i < 12; i++) {
      await ctl(c).logSet(weight: 10, reps: 12);
      await ctl(c).endRest();
    }
    expect(state(c).cursor!.exerciseIndex, 4);
    await ctl(c).logSet(weight: 12.5, reps: 12);
    expect(state(c).draft.restEndsAt, isNull, reason: 'straight to B');
    expect(state(c).cursor!.exerciseIndex, 5);
    await ctl(c).logSet(weight: 15, reps: 12);
    expect(state(c).draft.restEndsAt, isNotNull, reason: 'rest after B');
    expect(state(c).cursor!.exerciseIndex, 4);
  });

  test('superset: a pick of B first still alternates (day 2)', () async {
    final c = await start(1);
    for (var i = 0; i < 12; i++) {
      await ctl(c).logSet(weight: 10, reps: 12);
      await ctl(c).endRest();
    }
    await ctl(c).pick(5);
    expect(state(c).cursor!.exerciseIndex, 5);
    await ctl(c).logSet(weight: 15, reps: 12);
    expect(state(c).cursor!.exerciseIndex, 4, reason: 'A owes the round');
    expect(state(c).draft.restEndsAt, isNull);
    await ctl(c).logSet(weight: 12.5, reps: 12);
    expect(state(c).draft.restEndsAt, isNotNull, reason: 'round done');
    final cursor = state(c).cursor!;
    expect(cursor.exerciseIndex, anyOf(4, 5));
    expect(cursor.setNumber, 2, reason: 'the superset continues');
  });

  test('edit and delete a logged set', () async {
    final c = await start(0);
    await ctl(c).logSet(weight: 22.5, reps: 12);
    await ctl(c).editSet(0, weight: 25, reps: 10);
    expect(state(c).draft.sets.single.weight, 25);
    expect(state(c).draft.sets.single.reps, 10);
    await ctl(c).deleteSet(0);
    expect(state(c).draft.sets, isEmpty);
    expect(state(c).cursor!.setNumber, 1);
  });

  test("an edit keeps the set's rir and warmup", () async {
    await repo.saveDraft(
      WorkoutDraft(
        dayId: legacyDayId(0),
        startedAt: now,
        sets: const [
          LoggedSet(exerciseId: 'a', weight: 20, reps: 12, rir: 2),
          LoggedSet(exerciseId: 'a', weight: 10, reps: 12, warmup: true),
        ],
      ),
    );
    final c = ProviderContainer(
      overrides: [
        workoutRepositoryProvider.overrideWithValue(repo),
        clockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(c.dispose);
    await c.read(activeWorkoutControllerProvider.future);
    await ctl(c).editSet(0, weight: 25, reps: 10);
    await ctl(c).editSet(1, weight: 15, reps: 10);
    final sets = state(c).draft.sets;
    expect((sets[0].weight, sets[0].rir), (25, 2));
    expect((sets[1].weight, sets[1].warmup), (15, true));
  });

  test('out-of-range edits and deletes are ignored', () async {
    final c = await start(0);
    await ctl(c).logSet(weight: 20, reps: 12);
    await ctl(c).editSet(5, weight: 1, reps: 1);
    await ctl(c).deleteSet(-1);
    expect(state(c).draft.sets.single.weight, 20);
  });

  test('hostile numbers are clamped, never stored as-is', () async {
    final c = await start(0);
    await ctl(c).logSet(weight: double.nan, reps: -5);
    await ctl(c).logSet(weight: 1000000000, reps: 100000);
    await ctl(c).logSet(weight: double.infinity, reps: 12);
    final sets = state(c).draft.sets;
    expect(sets[0].weight, 0);
    expect(sets[0].reps, 0);
    expect(sets[1].weight, ActiveWorkoutController.maxWeight);
    expect(sets[1].reps, ActiveWorkoutController.maxReps);
    expect(sets[2].weight, 0);
  });

  test('a restarted app resumes where it was', () async {
    final c = await start(0);
    await ctl(c).logSet(weight: 22.5, reps: 12);
    final again = ProviderContainer(
      overrides: [
        workoutRepositoryProvider.overrideWithValue(repo),
        clockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(again.dispose);
    final resumed = await again.read(activeWorkoutControllerProvider.future);
    expect(resumed!.draft.sets, hasLength(1));
    expect(resumed.cursor!.setNumber, 2);
    expect(resumed.draft.restEndsAt, isNotNull);
  });

  test('finish saves the workout, clears the draft and advances', () async {
    final c = await start(0);
    await ctl(c).logSet(weight: 52.5, reps: 12);
    now = now.add(const Duration(minutes: 50));
    expect(await ctl(c).finish(), isTrue);

    expect(c.read(activeWorkoutControllerProvider).value, isNull);
    expect(ok(await repo.loadDraft()), isNull);
    final history = ok(await repo.loadHistory());
    expect(history.last.dayId, 'day-1');
    expect(history.last.sets.single.weight, 52.5);
    expect(history.last.finishedAt.isAtSameMomentAs(now), isTrue);

    final next = await c.read(nextWorkoutControllerProvider.future);
    expect(next!.dayIndex, 1);
  });

  test('summary counts a heavier pulldown as a record', () async {
    final c = await start(0);
    for (var i = 0; i < 3; i++) {
      await ctl(c).logSet(weight: 22.5, reps: 12);
    }
    await ctl(c).logSet(weight: 52.5, reps: 12);
    final summary = state(c).summary;
    expect(summary.sets, 4);
    expect(summary.records.single.exerciseId, 'wide_lat_pulldown');
  });

  test('the last set of the day starts no rest', () async {
    final c = await start(0);
    final total = state(c).plannedSets;
    for (var i = 0; i < total; i++) {
      await ctl(c).logSet(weight: 10, reps: 12);
      if (i < total - 1) await ctl(c).endRest();
    }
    expect(state(c).cursor, isNull);
    expect(state(c).draft.restEndsAt, isNull);
  });

  group('the plan is edited during the workout', () {
    Future<void> reload(ProviderContainer c, WorkoutPlan plan) async {
      await repo.savePlan(plan);
      c.invalidate(activeWorkoutControllerProvider);
      await c.read(activeWorkoutControllerProvider.future);
    }

    WorkoutDay day1() => PlanTemplates.fiveDaySplit.dayById('day-1')!;
    WorkoutPlan withDay(WorkoutDay d) => WorkoutPlan(
      days: [
        for (final x in PlanTemplates.fiveDaySplit.days)
          if (x.id == d.id) d else x,
      ],
    );

    test('an exercise added shows up and the cursor stays', () async {
      final c = await start(0);
      await ctl(c).logSet(weight: 20, reps: 12);
      final d = day1();
      await reload(
        c,
        withDay(
          d.copyWith(
            exercises: [
              ...d.exercises,
              const Exercise(
                id: 'new_one',
                name: LocalizedName(ar: 'جديد', en: 'New'),
              ),
            ],
          ),
        ),
      );
      final s = state(c);
      expect(s.day.exercises.last.id, 'new_one');
      expect(s.draft.sets, hasLength(1));
      expect((s.cursor!.exerciseIndex, s.cursor!.setNumber), (0, 2));
      expect(s.exercisesDone, 0);
    });

    test(
      'an exercise deleted keeps its logged sets, saved on finish',
      () async {
        final c = await start(0);
        await ctl(c).logSet(weight: 20, reps: 12);
        final d = day1();
        await reload(
          c,
          withDay(d.copyWith(exercises: d.exercises.skip(1).toList())),
        );
        final s = state(c);
        expect(s.day.exercises.any((e) => e.id == 'flat_db_press'), isFalse);
        expect(s.draft.sets, hasLength(1));
        expect(s.cursor!.exerciseIndex, 0);
        expect(s.exercisesDone, 0);
        expect(s.summary.sets, 1);
        expect(await ctl(c).finish(), isTrue);
        final saved = ok(await repo.loadHistory()).last;
        expect(saved.sets.single.exerciseId, 'flat_db_press');
      },
    );

    test('a target lowered below what is logged counts it done', () async {
      final c = await start(0);
      await ctl(c).logSet(weight: 20, reps: 12);
      await ctl(c).logSet(weight: 20, reps: 12);
      final d = day1();
      await reload(
        c,
        withDay(
          d.copyWith(
            exercises: [
              d.exercises.first.copyWith(targetSets: 1),
              ...d.exercises.skip(1),
            ],
          ),
        ),
      );
      final s = state(c);
      expect(s.exercisesDone, 1);
      expect(s.cursor!.exerciseIndex, 1);
      await ctl(c).logSet(weight: 50, reps: 12);
      expect(await ctl(c).finish(), isTrue);
      expect(ok(await repo.loadHistory()).last.sets, hasLength(3));
    });
  });

  test('last sets come from the repository workspace first', () async {
    await repo.saveSession(
      WorkoutSession(
        dayId: legacyDayId(0),
        finishedAt: DateTime(2026, 10, 25),
        sets: const [
          LoggedSet(exerciseId: 'wide_lat_pulldown', weight: 40, reps: 12),
        ],
        membershipId: 'm-coach',
      ),
    );
    await repo.saveDraft(WorkoutDraft(dayId: legacyDayId(0), startedAt: now));
    final c = ProviderContainer(
      overrides: [
        workoutRepositoryProvider.overrideWithValue(
          ScopedWorkoutRepository(repo, 'm-coach'),
        ),
        clockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(c.dispose);
    final w = (await c.read(activeWorkoutControllerProvider.future))!;
    final pulldown = w.previews.firstWhere(
      (p) => p.exercise.id == 'wide_lat_pulldown',
    );
    // The solo workout (50 kg) is newer, but this workspace's wins.
    expect(pulldown.lastSets.first.weight, 40);
  });
}
