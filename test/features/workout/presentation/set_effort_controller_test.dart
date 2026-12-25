import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/workout/data/prefs_effort_question_store.dart';
import 'package:gym_tracker/features/workout/data/repositories/local_workout_repository.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_draft.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/presentation/active_workout_controller.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/features/workout/presentation/set_effort_flag.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/cardio_samples.dart';

T ok<T>(Result<T> r) => (r as Success<T>).value;

const _name = LocalizedName(ar: 'تمرين', en: 'Lift');

const _plan = WorkoutPlan(
  days: [
    WorkoutDay(
      id: 'day',
      name: _name,
      exercises: [
        Exercise(id: 'bench', name: _name, targetSets: 2),
        Exercise(id: 'plank', name: _name, unit: ExerciseUnit.seconds),
        Exercise(
          id: 'run',
          name: _name,
          targetReps: 1,
          unit: ExerciseUnit.cardio,
          targetSecs: 600,
        ),
      ],
    ),
  ],
);

void main() {
  late LocalWorkoutRepository repo;
  final now = DateTime(2026, 11, 2, 18);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    repo = LocalWorkoutRepository(await SharedPreferences.getInstance());
    ok(await repo.savePlan(_plan));
  });

  Future<ProviderContainer> start([List<LoggedSet> sets = const []]) async {
    await repo.saveDraft(
      WorkoutDraft(dayId: 'day', startedAt: now, sets: sets),
    );
    return await open(repo, now);
  }

  ActiveWorkout state(ProviderContainer c) =>
      c.read(activeWorkoutControllerProvider).value!;
  ActiveWorkoutController ctl(ProviderContainer c) =>
      c.read(activeWorkoutControllerProvider.notifier);

  test('a warm-up starts no rest and does not move on', () async {
    final c = await start();
    await ctl(c).logSet(weight: 60, reps: 5, warmup: true);
    final workout = state(c);
    expect(workout.draft.sets.single.warmup, isTrue);
    expect(workout.draft.restEndsAt, isNull);
    expect(workout.cursor!.exerciseIndex, 0);
    expect(workout.cursor!.setNumber, 1);
    expect(workout.draft.focusId, isNull);
    expect(workout.summary.sets, 0);
    expect(workout.effortSet, isNull);
    expect(ok(await repo.loadDraft())!.sets.single.warmup, isTrue);
  });

  test('warm-ups do not finish an exercise or stop a pick', () async {
    final c = await start([
      const LoggedSet(exerciseId: 'bench', weight: 60, reps: 5, warmup: true),
      const LoggedSet(exerciseId: 'bench', weight: 100, reps: 5),
    ]);
    expect(state(c).exercisesDone, 0);
    await ctl(c).pick(1);
    await ctl(c).pick(0);
    expect(state(c).cursor!.exerciseIndex, 0);
    await ctl(c).logSet(weight: 100, reps: 5);
    expect(state(c).exercisesDone, 1);
  });

  test('setEffort answers the last set, and clears it', () async {
    final c = await start();
    await ctl(c).logSet(weight: 100, reps: 5);
    await ctl(c).setEffort(2);
    expect(state(c).draft.sets.single.rir, 2);
    expect(ok(await repo.loadDraft())!.sets.single.rir, 2);
    await ctl(c).editSet(0, weight: 105, reps: 4);
    expect(state(c).draft.sets.single.rir, 2);
    await ctl(c).setEffort(null);
    expect(state(c).draft.sets.single.rir, isNull);
  });

  test('a restart still asks about the last set', () async {
    final c = await start();
    await ctl(c).logSet(weight: 100, reps: 5);
    c.dispose();
    final again = await open(repo, now);
    expect(state(again).effortSet, isNotNull);
    await ctl(again).setEffort(5);
    expect(state(again).draft.sets.single.rir, 5);
  });

  test('setEffort ignores what cannot be asked about', () async {
    for (final last in <LoggedSet?>[
      null,
      const LoggedSet(exerciseId: 'bench', weight: 1, reps: 5, warmup: true),
      const LoggedSet(exerciseId: 'bench', weight: 1, reps: 0),
      const LoggedSet(exerciseId: 'gone', weight: 1, reps: 5),
      const LoggedSet(exerciseId: 'plank', weight: 0, reps: 30),
      cardioSet('run', secs: 60),
      const LoggedSet(exerciseId: 'run', weight: 0, reps: 1),
    ]) {
      final c = await start([?last]);
      expect(state(c).effortSet, isNull, reason: '$last');
      await ctl(c).setEffort(2);
      expect(state(c).draft.sets, [?last]);
    }
  });

  test('a hostile number of reps left is refused', () async {
    final c = await start();
    await ctl(c).logSet(weight: 100, reps: 5);
    for (final rir in [-1, 6, 1 << 40, -(1 << 40)]) {
      await ctl(c).setEffort(rir);
    }
    expect(state(c).draft.sets.single.rir, isNull);
  });

  test('finishing saves the warm-up and the answer', () async {
    final c = await start();
    await ctl(c).logSet(weight: 60, reps: 5, warmup: true);
    await ctl(c).logSet(weight: 100, reps: 5);
    await ctl(c).setEffort(1);
    expect(state(c).summary.sets, 1);
    await ctl(c).finish();
    final sets = ok(await repo.loadHistory()).single.sets;
    expect(sets.map((s) => (s.warmup, s.rir)), [(true, null), (false, 1)]);
  });

  test('the flag is off with no value, and remembers on', () async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    // Read before the flag service has answered.
    expect(c.read(setEffortEnabledProvider), isFalse);
    FeatureFlags.overrides[Flags.setEffort] = true;
    addTearDown(FeatureFlags.overrides.clear);
    c
      ..invalidate(setEffortEnabledProvider)
      ..listen(setEffortEnabledProvider, (_, _) {});
    await pumpEventQueue();
    expect(c.read(setEffortEnabledProvider), isTrue);
  });

  test('"Ask for reps left" is on by default and kept', () async {
    final prefs = await SharedPreferences.getInstance();
    ProviderContainer phone() {
      final c = ProviderContainer(
        overrides: [
          effortQuestionStoreProvider.overrideWithValue(
            PrefsEffortQuestionStore(prefs),
          ),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    final first = phone();
    expect(first.read(askEffortProvider), isTrue);
    await first.read(askEffortProvider.notifier).set(on: false);
    expect(first.read(askEffortProvider), isFalse);
    expect(phone().read(askEffortProvider), isFalse);
    await prefs.setString(PrefsEffortQuestionStore.key, 'junk');
    expect(phone().read(askEffortProvider), isTrue);
  });
}

Future<ProviderContainer> open(
  LocalWorkoutRepository repo,
  DateTime now,
) async {
  final c = ProviderContainer(
    overrides: [
      workoutRepositoryProvider.overrideWithValue(repo),
      clockProvider.overrideWithValue(() => now),
    ],
  )..listen(activeWorkoutControllerProvider, (_, _) {});
  addTearDown(c.dispose);
  await c.read(activeWorkoutControllerProvider.future);
  return c;
}
