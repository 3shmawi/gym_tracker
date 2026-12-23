import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/workout/data/repositories/local_workout_repository.dart';
import 'package:gym_tracker/features/workout/domain/entities/cardio.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_draft.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/presentation/active_workout_controller.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/features/workout/presentation/plan_editor_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/cardio_samples.dart';

T ok<T>(Result<T> r) => (r as Success<T>).value;

void main() {
  late LocalWorkoutRepository repo;
  var now = DateTime(2026, 11, 2, 18);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    repo = LocalWorkoutRepository(await SharedPreferences.getInstance());
    now = DateTime(2026, 11, 2, 18);
    await repo.savePlan(cardioPlan);
  });

  ProviderContainer container() {
    final c = ProviderContainer(
      overrides: [
        workoutRepositoryProvider.overrideWithValue(repo),
        clockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<ProviderContainer> start({WorkoutDraft? draft}) async {
    await repo.saveDraft(
      draft ?? WorkoutDraft(dayId: 'cardio-day', startedAt: now),
    );
    final c = container()..listen(activeWorkoutControllerProvider, (_, _) {});
    await c.read(activeWorkoutControllerProvider.future);
    return c;
  }

  ActiveWorkout state(ProviderContainer c) =>
      c.read(activeWorkoutControllerProvider).value!;
  ActiveWorkoutController ctl(ProviderContainer c) =>
      c.read(activeWorkoutControllerProvider.notifier);

  test('logCardio saves the round, rests and moves on', () async {
    final c = await start();
    await ctl(c).logCardio(secs: 1200, meters: 3000);
    final set = state(c).draft.sets.single;
    expect((set.secs, set.meters, set.weight, set.reps), (1200, 3000, 0, 1));
    expect(state(c).draft.restEndsAt, now.add(const Duration(seconds: 60)));
    expect(state(c).cursor!.exerciseIndex, 1);
    expect(ok(await repo.loadDraft())!.sets, hasLength(1));
  });

  test(
    'nothing, a value outside the limits and a weight are refused',
    () async {
      final c = await start();
      await ctl(c).logCardio();
      await ctl(c).logCardio(secs: 0);
      await ctl(c).logCardio(secs: 36001);
      await ctl(c).logCardio(meters: 300001);
      await ctl(c).logSet(weight: 20, reps: 12);
      expect(state(c).draft.sets, isEmpty);
    },
  );

  test('a round can be edited', () async {
    final c = await start();
    await ctl(c).logCardio(secs: 1200);
    await ctl(c).editCardio(0, secs: 900, meters: 2000);
    expect(
      state(c).draft.sets.single,
      cardioSet('treadmill', secs: 900, meters: 2000),
    );
    await ctl(c).editCardio(0);
    await ctl(c).editSet(0, weight: 5, reps: 5);
    expect(state(c).draft.sets.single.secs, 900);
  });

  test('the stopwatch: start, stop, continue, reset, log', () async {
    final c = await start();
    await ctl(c).startTimer();
    expect(state(c).draft.cardioTimer!.running, isTrue);
    now = now.add(const Duration(seconds: 30));
    await ctl(c).stopTimer();
    expect(state(c).draft.cardioTimer!.seconds(now), 30);
    now = now.add(const Duration(seconds: 30));
    await ctl(c).startTimer();
    now = now.add(const Duration(seconds: 5));
    expect(state(c).draft.cardioTimer!.seconds(now), 35);
    await ctl(c).resetTimer();
    expect(state(c).draft.cardioTimer, isNull);
    await ctl(c).startTimer();
    await ctl(c).logCardio(secs: 10);
    expect(state(c).draft.cardioTimer, isNull);
  });

  test('a timer of another exercise is not taken over', () async {
    final c = await start();
    await ctl(c).startTimer();
    await ctl(c).pick(1);
    await ctl(c).startTimer();
    expect(state(c).draft.cardioTimer!.exerciseId, 'treadmill');
    await ctl(c).logCardio(meters: 5000);
    expect(state(c).draft.cardioTimer!.exerciseId, 'treadmill');
  });

  test('a timer that no longer fits is dropped', () async {
    for (final draft in [
      // Not in the day.
      WorkoutDraft(
        dayId: 'cardio-day',
        startedAt: now,
        cardioTimer: const CardioTimer(exerciseId: 'gone'),
      ),
      // No rounds left.
      WorkoutDraft(
        dayId: 'cardio-day',
        startedAt: now,
        sets: [cardioSet('treadmill', secs: 60)],
        cardioTimer: const CardioTimer(exerciseId: 'treadmill'),
      ),
    ]) {
      final c = await start(draft: draft);
      expect(state(c).draft.cardioTimer, isNull);
      expect(ok(await repo.loadDraft())!.cardioTimer, isNull);
    }
  });

  test('plan editor: add a cardio exercise and change its target', () async {
    final c = container()..listen(planEditorControllerProvider, (_, _) {});
    await c.read(planEditorControllerProvider.future);
    final editor = c.read(planEditorControllerProvider.notifier);
    final id = await editor.addExercise(
      'cardio-day',
      const LocalizedName(ar: 'حبل', en: 'Ropes'),
      cardio: true,
    );
    await editor.setCardioTarget(
      'cardio-day',
      id!,
      const CardioTarget(secs: 600, meters: 100, inMeters: true),
    );
    final saved = ok(await repo.loadPlan())!.days.single.exercises.last;
    expect(
      (saved.unit, saved.targetSecs, saved.targetMeters, saved.inMeters),
      (ExerciseUnit.cardio, 600, 100, true),
    );
    await editor.setCardioTarget('cardio-day', id, const CardioTarget());
    expect(ok(await repo.loadPlan())!.days.single.exercises.last, saved);
  });
}
