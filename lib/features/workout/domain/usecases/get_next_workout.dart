import 'package:gym_tracker/features/workout/domain/entities/chosen_day.dart';
import 'package:gym_tracker/features/workout/domain/entities/level.dart';
import 'package:gym_tracker/features/workout/domain/entities/next_workout.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/domain/usecases/suggest_weight.dart';
import 'package:gym_tracker/features/workout/domain/usecases/working_sets.dart';

/// Works out the next workout from the plan and finished sessions.
///
/// The plan advances only when a workout is finished: the day after the
/// last finished one, wrapping around. If the member skipped a day, the
/// same workout waits ([NextWorkout.waitingSince] is set).
///
/// Days are matched by id, so reordering or deleting days never points a
/// finished workout at the wrong day. When the last finished day was
/// deleted, the plan starts again from day 1 (a plan edit pins the waiting
/// day first, see `KeepNextWorkout`).
///
/// Per workspace (solo, a gym or a coaching space): "done today", which day
/// comes next, "trained today" and "waiting since" use only the sessions
/// logged in the active workspace ([call]'s `workspace`, a membership id;
/// null = solo), because plan templates reuse day ids. Last sets and weight
/// suggestions prefer that workspace and fall back to any workspace. Notes,
/// level, progress and history are personal and not handled here.
///
/// Move games rounds (`WorkoutSession.isMove`) are left out: they are not
/// plan days.
///
/// The member can pick the next day themselves (`chosenDay`, e.g. joining
/// mid-plan); that wins until the next finished workout. Unknown ids are
/// ignored. A day pinned by an edit ([ChosenDay.byEdit]) keeps the
/// "waiting since" banner.
class GetNextWorkout {
  const new({this.suggestWeight = const SuggestWeight()});

  final SuggestWeight suggestWeight;

  NextWorkout call(
    WorkoutPlan plan,
    List<WorkoutSession> history, {
    required DateTime now,
    required String? workspace,
    ChosenDay? chosenDay,
    bool workoutInProgress = false,
    LevelProgress level = LevelProgress.start,
  }) {
    if (plan.days.isEmpty) {
      throw ArgumentError.value(plan, 'plan', 'has no days');
    }
    final sorted = [...history]
      ..sort((a, b) => a.finishedAt.compareTo(b.finishedAt));
    final mine = [
      for (final s in sorted)
        if (s.membershipId == workspace) s,
    ];
    // A Move games round is not a plan day: it never moves the plan on, and
    // a round today doesn't mean today's workout is done.
    final last = mine.where((s) => !s.isMove).lastOrNull;
    final chosenIndex = plan.indexOfDay(chosenDay?.dayId);
    final chosen = chosenIndex < 0 ? null : chosenIndex;
    final lastIndex = plan.indexOfDay(last?.dayId);
    final dayIndex =
        chosen ?? (lastIndex < 0 ? 0 : (lastIndex + 1) % plan.days.length);
    final day = plan.days[dayIndex];

    return NextWorkout(
      dayIndex: dayIndex,
      days: plan.days,
      day: day,
      waitingSince: chosen == null || chosenDay!.byEdit
          ? _waitingSince(last, now)
          : null,
      trainedToday: !workoutInProgress && _sameDay(last?.finishedAt, now),
      level: level,
      doneToday: _doneToday(plan, mine, now),
      exercises: [
        for (final exercise in day.exercises)
          () {
            final lastSets = _lastSetsFor(exercise, mine, sorted);
            return ExercisePreview(
              exercise: exercise,
              lastSets: lastSets,
              suggestion: suggestWeight(exercise, lastSets),
            );
          }(),
      ],
    );
  }

  /// Workouts finished today, newest first. Exercises in the order first
  /// logged, found by id in any day of the plan (ids no longer in the plan
  /// are left out; a workout left with none is left out).
  static List<DoneToday> _doneToday(
    WorkoutPlan plan,
    List<WorkoutSession> sorted,
    DateTime now,
  ) {
    final byId = <String, Exercise>{};
    for (final d in plan.days) {
      for (final e in d.exercises) {
        byId.putIfAbsent(e.id, () => e);
      }
    }
    final done = <DoneToday>[];
    for (final s in sorted.reversed) {
      if (s.isMove || !_sameDay(s.finishedAt, now)) continue;
      final ids = <String>[];
      for (final set in countedSets(s.sets)) {
        if (!ids.contains(set.exerciseId)) ids.add(set.exerciseId);
      }
      final exercises = [
        for (final id in ids)
          if (byId[id] != null)
            DoneExercise(exercise: byId[id]!, sets: countedSets(s.setsFor(id))),
      ];
      if (exercises.isEmpty) continue;
      done.add(
        DoneToday(
          dayId: s.dayId,
          dayName: plan.dayById(s.dayId)?.name,
          finishedAt: s.finishedAt,
          exercises: exercises,
        ),
      );
    }
    return done;
  }

  /// The most recent session that has this exercise (it may be another
  /// day of the plan with the same exercise, e.g. day 1 and day 4). Looks in
  /// this workspace's sessions first, then in all of them.
  ///
  /// A cardio exercise counts only the cardio sets (a bare set of an old app
  /// isn't "last time"), any other unit only the others. Warm-ups are left
  /// out, so a workout with only warm-ups for it is passed over.
  List<LoggedSet> _lastSetsFor(
    Exercise exercise,
    List<WorkoutSession> mine,
    List<WorkoutSession> all,
  ) {
    for (final from in [mine, all]) {
      for (final session in from.reversed) {
        final sets = [
          for (final s in countedSets(session.setsFor(exercise.id)))
            if (s.isCardio == exercise.isCardio) s,
        ];
        if (sets.isNotEmpty) return sets;
      }
    }
    return const [];
  }

  /// The next workout was due the day after the last one. If today is past
  /// that, it has been waiting since then.
  static bool _sameDay(DateTime? finished, DateTime now) {
    if (finished == null) return false;
    final f = finished.toLocal();
    return f.year == now.year && f.month == now.month && f.day == now.day;
  }

  DateTime? _waitingSince(WorkoutSession? last, DateTime now) {
    if (last == null) return null;
    final finished = last.finishedAt.toLocal();
    final due = DateTime(finished.year, finished.month, finished.day + 1);
    final today = DateTime(now.year, now.month, now.day);
    return today.isAfter(due) ? due : null;
  }
}
