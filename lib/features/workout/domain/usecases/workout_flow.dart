import 'package:gym_tracker/features/workout/domain/entities/cardio.dart';
import 'package:gym_tracker/features/workout/domain/entities/next_workout.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/domain/usecases/working_sets.dart';
import 'package:meta/meta.dart';

/// The set to do now.
@immutable
class SetCursor {
  const new({
    required this.exerciseIndex,
    required this.setNumber,
    required this.weight,
    required this.reps,
    required this.restAfter,
    required this.supersetPartner,
    this.secs,
    this.meters,
  });

  /// Index in the day's exercises.
  final int exerciseIndex;

  /// 1-based.
  final int setNumber;

  /// Prefilled: today's last set of this exercise; else, with a coach's
  /// target or a rep range, the suggested weight; else last time's second
  /// set (its first when there was one), a weight to adjust from rather than
  /// the heaviest; else 0 (first time: the member picks).
  final double weight;

  /// Prefilled. Fixed target: today's last set, else the target. Rep range:
  /// last time's working set of the same number at the same weight, else
  /// the bottom of the range ([WorkoutFlow.rangeReps]).
  final int reps;

  /// Seconds of rest after logging this set; 0 inside a superset round
  /// (go straight to the partner).
  final int restAfter;

  /// The other exercise of the superset, if any (for "A" / "B" labels).
  final int? supersetPartner;

  /// Cardio only: what is filled in ([Cardio.filledIn]); null = empty.
  final int? secs;
  final int? meters;
}

/// Order of sets in a day, with supersets: exercises linked by
/// [Exercise.supersetWithNext] are done round by round (A1, B1, rest,
/// A2, B2, rest…). Everything else is set by set with rest after each.
class WorkoutFlow {
  const new();

  /// Groups of exercise indexes: [0], [1], [4, 5] (superset), …
  List<List<int>> groups(WorkoutDay day) {
    final groups = <List<int>>[];
    var current = <int>[];
    for (var i = 0; i < day.exercises.length; i++) {
      current.add(i);
      if (!day.exercises[i].supersetWithNext || i == day.exercises.length - 1) {
        groups.add(current);
        current = [];
      }
    }
    return groups;
  }

  /// The planned order of (exercise index, set number).
  List<(int, int)> order(WorkoutDay day) => [
    for (final group in groups(day))
      for (
        var set = 1;
        set <=
            group
                .map((i) => day.exercises[i].targetSets)
                .reduce((a, b) => a > b ? a : b);
        set++
      )
        for (final i in group)
          if (set <= day.exercises[i].targetSets) (i, set),
  ];

  /// The first set's weight today from last time's sets: the second set
  /// (15, 20, 25 → 20), or the only one; 0 with none. Sets with 0 reps
  /// (logged by mistake) and warm-ups don't count.
  static double startWeight(List<LoggedSet> lastSets) {
    final done = [
      for (final s in countedSets(lastSets))
        if (s.reps > 0) s,
    ];
    if (done.isEmpty) return 0;
    return done.length >= 2 ? done[1].weight : done.first.weight;
  }

  /// The reps a rep-range set starts at (docs/designs/rep_ranges.md): what
  /// the member did on this set last time, so beating it is one tap. Only
  /// at the same weight: after a change (↑ or ↓, or the member moved the
  /// weight) last time's reps don't apply and the set starts at the bottom
  /// of the range. Failure sets drop (8, then 6), so set 2 reads last time's
  /// set 2, not today's set 1. No such set, or no history: the bottom.
  static int rangeReps(
    Exercise exercise,
    List<LoggedSet> lastTime, {
    required int setNumber,
    required double weight,
  }) {
    final working = workingSets(lastTime);
    if (working.isEmpty ||
        working.first.weight != weight ||
        setNumber > working.length) {
      return exercise.targetReps;
    }
    return working[setNumber - 1].reps;
  }

  /// The next set to do, or null when every planned set is logged.
  ///
  /// [focus] (an `Exercise.id`) is the exercise the member picked to do
  /// now, out of order (alternating two machines, a busy bench): its next
  /// set comes first while it has sets left. Unknown or finished: ignored.
  ///
  /// [suggestions] (exercise id → the weight suggestion shown on Today,
  /// from finished workouts only, so fixed during the workout) set the
  /// first weight of an exercise with a rep range or a coach's target.
  SetCursor? next(
    WorkoutDay day,
    List<LoggedSet> logged,
    Map<String, List<LoggedSet>> lastTime, {
    String? focus,
    Map<String, WeightSuggestion> suggestions = const {},
  }) {
    final counted = countedSets(logged);
    final count = <String, int>{};
    for (final s in counted) {
      count[s.exerciseId] = (count[s.exerciseId] ?? 0) + 1;
    }
    final allGroups = groups(day);
    final picked = day.exercises.indexWhere((e) => e.id == focus);
    final planned = order(day);
    final steps =
        picked >= 0 && (count[focus] ?? 0) < day.exercises[picked].targetSets
        ? [(picked, (count[focus] ?? 0) + 1), ...planned]
        : planned;
    for (final (index, setNumber) in steps) {
      final exercise = day.exercises[index];
      if ((count[exercise.id] ?? 0) >= setNumber) continue;

      final group = allGroups.firstWhere((g) => g.contains(index));
      final lastInRound = group.lastWhere(
        (i) => day.exercises[i].targetSets >= setNumber,
      );
      final today = [
        for (final s in counted)
          if (s.exerciseId == exercise.id) s,
      ];
      final last = lastTime[exercise.id] ?? const <LoggedSet>[];
      final suggested = exercise.hasRange || exercise.targetWeight != null
          ? suggestions[exercise.id]?.weight
          : null;
      final weight = today.isNotEmpty
          ? today.last.weight
          : suggested ?? startWeight(last);
      final filled = exercise.isCardio
          ? Cardio.filledIn(
              exercise,
              today: today,
              last: last,
              setNumber: setNumber,
            )
          : null;
      return SetCursor(
        secs: filled?.secs,
        meters: filled?.meters,
        exerciseIndex: index,
        setNumber: setNumber,
        weight: weight,
        reps: exercise.hasRange
            ? rangeReps(exercise, last, setNumber: setNumber, weight: weight)
            : today.isNotEmpty
            ? today.last.reps
            : exercise.targetReps,
        restAfter: index == lastInRound ? exercise.restSeconds : 0,
        supersetPartner: group.length > 1
            ? group.firstWhere((i) => i != index)
            : null,
      );
    }
    return null;
  }

  /// After a set of [index] is logged ([logged] includes it): inside a
  /// superset, the exercise to do next, so the two alternate even when the
  /// member picked one out of order, and the rest to start.
  ///
  /// partner: a group member that owes this round (fewer sets than [index]
  /// and sets left), else, when [focused] (the picked exercise id) is in the
  /// group, the first group member with sets left (keeps the member in the
  /// superset), else null. rest: 0 when a partner owes the round; otherwise
  /// the rest of the round's last exercise (the last group member planned
  /// for this set number), or the exercise's own rest outside a superset.
  ({int? next, int restSeconds}) afterLog(
    WorkoutDay day,
    List<LoggedSet> logged,
    int index, {
    String? focused,
  }) {
    final exercises = day.exercises;
    // The plan can change mid-workout (an exercise deleted): an index that
    // is no longer there has nothing to rest or alternate after.
    if (index < 0 || index >= exercises.length) {
      return (next: null, restSeconds: 0);
    }
    final group = groups(day).firstWhere((g) => g.contains(index));
    if (group.length == 1) {
      return (next: null, restSeconds: exercises[index].restSeconds);
    }
    int done(int i) =>
        countedSets(logged)
            .where((s) => s.exerciseId == exercises[i].id)
            .length;
    bool hasLeft(int i) => done(i) < exercises[i].targetSets;
    final round = done(index);
    for (final i in group) {
      if (i != index && done(i) < round && hasLeft(i)) {
        return (next: i, restSeconds: 0);
      }
    }
    // Targets lowered mid-workout can leave no one planned for this round.
    final lastInRound = group.lastWhere(
      (i) => exercises[i].targetSets >= round,
      orElse: () => index,
    );
    final rest = exercises[lastInRound].restSeconds;
    if (focused != null && group.any((i) => exercises[i].id == focused)) {
      for (final i in group) {
        if (hasLeft(i)) return (next: i, restSeconds: rest);
      }
    }
    return (next: null, restSeconds: rest);
  }
}
