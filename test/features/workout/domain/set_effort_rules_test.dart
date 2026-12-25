// Warm-ups never count (docs/designs/set_effort.md).
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/workout/domain/entities/chosen_day.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_draft.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/domain/usecases/get_exercise_history.dart';
import 'package:gym_tracker/features/workout/domain/usecases/get_next_workout.dart';
import 'package:gym_tracker/features/workout/domain/usecases/suggest_weight.dart';
import 'package:gym_tracker/features/workout/domain/usecases/summarize_workout.dart';
import 'package:gym_tracker/features/workout/domain/usecases/working_sets.dart';
import 'package:gym_tracker/features/workout/domain/usecases/workout_flow.dart';

const _name = LocalizedName(ar: 'بار مستوي', en: 'Bench');

const bench = Exercise(id: 'bench', name: _name, targetReps: 5);

LoggedSet set(double w, int r, {bool warmup = false, String id = 'bench'}) =>
    LoggedSet(exerciseId: id, weight: w, reps: r, warmup: warmup);

LoggedSet warm(double w, int r, {String id = 'bench'}) =>
    set(w, r, warmup: true, id: id);

WorkoutPlan planOf(List<Exercise> exercises) => WorkoutPlan(
  days: [WorkoutDay(id: 'd', name: _name, exercises: exercises)],
);

WorkoutSession session(int day, List<LoggedSet> sets) => WorkoutSession(
  dayId: 'd',
  finishedAt: DateTime(2026, 11, day, 10),
  sets: sets,
);

final List<LoggedSet> _hundreds = [set(100, 5), set(100, 5), set(100, 5)];

void main() {
  final plan = planOf([bench]);
  const flow = WorkoutFlow();

  test('countedSets leaves out warm-ups only', () {
    expect(countedSets([warm(60, 5), set(100, 5)]), [set(100, 5)]);
  });

  test('a 60 kg warm-up changes no suggestion, volume or record', () {
    final history = [session(1, _hundreds)];
    final withWarmup = [
      session(1, [warm(60, 5), ..._hundreds]),
    ];
    const suggest = SuggestWeight();
    expect(
      suggest(bench, withWarmup.single.sets).weight,
      suggest(bench, history.single.sets).weight,
    );
    WorkoutSummary summary(
      List<LoggedSet> today,
      List<WorkoutSession> before,
    ) => const SummarizeWorkout()(
      today,
      before,
      startedAt: DateTime(2026, 11, 2, 10),
      now: DateTime(2026, 11, 2, 11),
    );
    final plain = summary(_hundreds, history);
    final warmed = summary([warm(60, 5), ..._hundreds], withWarmup);
    expect(
      (warmed.sets, warmed.volume, warmed.records.length),
      (plain.sets, plain.volume, plain.records.length),
    );
  });

  test('the heaviest set marked as a warm-up is ignored', () {
    final sets = [warm(140, 5), set(100, 5)];
    expect(workingSets(sets), [set(100, 5)]);
    final summary = const SummarizeWorkout()(
      sets,
      [session(1, _hundreds)],
      startedAt: DateTime(2026, 11, 2, 10),
      now: DateTime(2026, 11, 2, 11),
    );
    expect(summary.records, isEmpty);
    expect(summary.volume, 500);
    // An old warm-up doesn't lower what a record has to beat either.
    final after = const SummarizeWorkout()(
      [set(105, 5)],
      [session(1, sets)],
      startedAt: DateTime(2026, 11, 2, 10),
      now: DateTime(2026, 11, 2, 11),
    );
    expect(after.records.single.weight, 105);
  });

  test('after only warm-ups the first set starts where it would have', () {
    final last = {
      'bench': [set(95, 5), set(100, 5)],
    };
    final plain = flow.next(plan.days.single, const [], last)!;
    final warmed = flow.next(plan.days.single, [warm(40, 10)], last)!;
    expect(
      (warmed.setNumber, warmed.weight, warmed.reps),
      (1, plain.weight, plain.reps),
    );
    expect(WorkoutFlow.startWeight([warm(20, 10), set(100, 5)]), 100);
  });

  test('a superset alternates on normal sets only', () {
    const a = Exercise(
      id: 'a',
      name: _name,
      supersetWithNext: true,
      restSeconds: 60,
    );
    const b = Exercise(id: 'b', name: _name);
    final day = planOf([a, b]).days.single;
    final logged = [warm(10, 8, id: 'a'), set(20, 8, id: 'a')];
    expect(flow.next(day, logged, const {})!.exerciseIndex, 1);
    expect(flow.afterLog(day, logged, 0), (next: 1, restSeconds: 0));
    final round = [...logged, warm(10, 8, id: 'b'), set(20, 8, id: 'b')];
    final next = flow.next(day, round, const {})!;
    expect((next.exerciseIndex, next.setNumber), (0, 2));
    expect(flow.afterLog(day, round, 1).restSeconds, 90);
  });

  test('last time with only warm-ups falls back to the workout before', () {
    final next = const GetNextWorkout()(
      plan,
      [
        session(1, _hundreds),
        session(2, [warm(60, 5)]),
      ],
      now: DateTime(2026, 11, 4),
      chosenDay: const ChosenDay('d'),
      workspace: null,
    );
    expect(next.exercises.single.lastSets, _hundreds);
  });

  test('done today shows normal sets and no warm-up only exercise', () {
    const other = Exercise(id: 'fly', name: _name);
    final next = const GetNextWorkout()(
      planOf([bench, other]),
      [
        session(2, [warm(60, 5), set(100, 5), warm(5, 10, id: 'fly')]),
      ],
      now: DateTime(2026, 11, 2, 20),
      workspace: null,
    );
    final done = next.doneToday.single.exercises.single;
    expect(done.exercise.id, 'bench');
    expect(done.sets, [set(100, 5)]);
  });

  test('history holds normal sets and counts the warm-ups', () {
    const get = GetExerciseHistory();
    final history = get(plan, [
      session(1, [warm(60, 5), warm(80, 3), warm(80, 0), ..._hundreds]),
      session(2, [warm(200, 5)]),
    ], 'bench')!;
    expect(history.entries.single.sets, _hundreds);
    expect(history.entries.single.warmups, 2);
    expect(history.progress.best, set(100, 5));
    // Only warm-ups is no history for an exercise outside the plan.
    expect(
      get(
        planOf(const <Exercise>[]),
        [
          session(1, [warm(60, 5)]),
        ],
        'bench',
        extra: const [bench],
      ),
      isNull,
    );
  });

  test('the draft counts without warm-ups', () {
    final draft = WorkoutDraft(
      dayId: 'd',
      startedAt: DateTime(2026, 11, 2),
      sets: [warm(60, 5), set(100, 5)],
    );
    expect(draft.countedSetsFor('bench'), [set(100, 5)]);
    expect(draft.setsFor('bench'), hasLength(2));
  });
}
