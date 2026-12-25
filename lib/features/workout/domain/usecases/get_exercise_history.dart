import 'package:gym_tracker/features/workout/domain/entities/cardio.dart';
import 'package:gym_tracker/features/workout/domain/entities/exercise_history.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/domain/usecases/working_sets.dart';

/// The member's progress per exercise, from their finished workouts.
///
/// History is matched by exercise id, so an exercise that is on two plan
/// days (or was renamed) keeps one history. Sets with 0 reps (logged by
/// mistake) and warm-ups are left out.
class GetExerciseHistory {
  const new();

  /// One exercise's history, or null when [exerciseId] isn't in the plan
  /// (nor one of [extra] with history).
  ExerciseHistory? call(
    WorkoutPlan plan,
    List<WorkoutSession> history,
    String exerciseId, {
    List<Exercise> extra = const [],
  }) {
    final exercise = _exercises(
      plan,
      history,
      extra,
    ).where((e) => e.id == exerciseId);
    if (exercise.isEmpty) return null;
    final oldestFirst = _entries(history, exercise.first);
    return ExerciseHistory(
      progress: _progress(exercise.first, oldestFirst),
      entries: oldestFirst.reversed.toList(),
      days: [
        for (final (i, day) in plan.days.indexed)
          if (day.exercises.any((e) => e.id == exerciseId))
            (number: i + 1, name: day.name),
      ],
    );
  }

  /// Every exercise of the plan once, in plan order, then each of [extra]
  /// that is not in the plan but has history (push-ups from Move games).
  List<ExerciseProgress> overview(
    WorkoutPlan plan,
    List<WorkoutSession> history, {
    List<Exercise> extra = const [],
  }) => [
    for (final e in _exercises(plan, history, extra))
      _progress(
        e,
        _entries(history, e),
        dayNumbers: [
          for (final (i, day) in plan.days.indexed)
            if (day.exercises.any((x) => x.id == e.id)) i + 1,
        ],
      ),
  ];

  static List<Exercise> _exercises(
    WorkoutPlan plan,
    List<WorkoutSession> history,
    List<Exercise> extra,
  ) {
    final seen = <String>{};
    return [
      for (final day in plan.days)
        for (final e in day.exercises)
          if (seen.add(e.id)) e,
      for (final e in extra)
        if (!seen.contains(e.id) &&
            history.any(
              (s) => countedSets(s.setsFor(e.id)).any((set) => set.reps > 0),
            ) &&
            seen.add(e.id))
          e,
    ];
  }

  /// Oldest first, with the change from the entry before.
  static List<HistoryEntry> _entries(
    List<WorkoutSession> history,
    Exercise exercise,
  ) {
    final exerciseId = exercise.id;
    final cardio = _isCardio(exercise, history);
    final sessions = [...history]
      ..sort((a, b) => a.finishedAt.compareTo(b.finishedAt));
    final entries = <HistoryEntry>[];
    LoggedSet? previousRound;
    for (final s in sessions) {
      final sets = [
        for (final set in countedSets(s.setsFor(exerciseId)))
          if (set.reps > 0) set,
      ];
      if (sets.isEmpty) continue;
      final previous = entries.isEmpty ? null : entries.last;
      final warmups = s
          .setsFor(exerciseId)
          .where((set) => set.warmup && set.reps > 0)
          .length;
      final entry = HistoryEntry(date: s.finishedAt, sets: sets);
      final round = cardio ? Cardio.bestRound(sets) : null;
      entries.add(
        HistoryEntry(
          date: entry.date,
          sets: sets,
          warmups: warmups,
          change: previous == null || cardio
              ? null
              : entry.topWeight - previous.topWeight,
          bestRound: round,
          cardioChange: round == null || previousRound == null
              ? null
              : Cardio.change(previousRound, round),
        ),
      );
      previousRound = round ?? previousRound;
    }
    return entries;
  }

  static bool _isCardio(Exercise exercise, List<WorkoutSession> history) =>
      exercise.isCardio ||
      history.any((s) => s.setsFor(exercise.id).any((set) => set.isCardio));

  static ExerciseProgress _progress(
    Exercise exercise,
    List<HistoryEntry> oldestFirst, {
    List<int> dayNumbers = const [],
  }) {
    final cardio =
        exercise.isCardio ||
        oldestFirst.any((e) => e.sets.any((s) => s.isCardio));
    LoggedSet? best;
    for (final e in cardio ? const <HistoryEntry>[] : oldestFirst) {
      for (final s in e.sets) {
        if (best == null ||
            s.weight > best.weight ||
            (s.weight == best.weight && s.reps > best.reps)) {
          best = s;
        }
      }
    }
    if (cardio) {
      best = Cardio.bestRound([for (final e in oldestFirst) ...e.sets]);
    }
    // Cardio compares rounds, so a workout with only bare sets is passed over.
    final withRound = [
      for (final e in oldestFirst)
        if (e.bestRound != null) e,
    ];
    final compared = withRound.isEmpty ? oldestFirst : withRound;
    return ExerciseProgress(
      exercise: exercise,
      first: compared.firstOrNull,
      latest: compared.lastOrNull,
      best: best,
      workouts: oldestFirst.length,
      dayNumbers: dayNumbers,
      isCardio: cardio,
    );
  }
}
