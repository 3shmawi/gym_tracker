import 'package:gym_tracker/features/workout/domain/entities/cardio.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:meta/meta.dart';

/// One finished workout's sets of one exercise.
@immutable
class HistoryEntry {
  const new({
    required this.date,
    required this.sets,
    this.change,
    this.bestRound,
    this.cardioChange,
    this.warmups = 0,
  });

  final DateTime date;

  /// In the order done, without warm-ups; never empty.
  final List<LoggedSet> sets;

  /// How many warm-up sets (with reps) the workout had.
  final int warmups;

  /// Heaviest weight minus the previous entry's heaviest (kg); null for the
  /// first time, 0 when it stayed the same.
  final double? change;

  /// Cardio only: the workout's best round; null with only bare sets.
  final LoggedSet? bestRound;

  /// Cardio only: from the previous entry with a best round to this one.
  final CardioChange? cardioChange;

  double get topWeight =>
      sets.map((s) => s.weight).reduce((a, b) => a > b ? a : b);

  /// The fewest reps left among the sets at [topWeight]; null when none of
  /// them was answered. The server's `rir_at_top`.
  int? get effort {
    final top = topWeight;
    int? fewest;
    for (final s in sets) {
      final rir = s.rir;
      if (s.weight != top || rir == null) continue;
      if (fewest == null || rir < fewest) fewest = rir;
    }
    return fewest;
  }
}

/// How one exercise moved from the first time to the latest.
@immutable
class ExerciseProgress {
  const new({
    required this.exercise,
    this.first,
    this.latest,
    this.best,
    this.workouts = 0,
    this.dayNumbers = const [],
    this.isCardio = false,
  });

  final Exercise exercise;

  /// Cardio by the plan, or because it has a cardio set: no weights, change
  /// or best set.
  final bool isCardio;

  /// The plan days it is on (1-based, plan order); empty for one that is
  /// only in the history (a Move games exercise).
  final List<int> dayNumbers;

  /// The first and latest time it was done; null when never done. For
  /// cardio, the first and latest with a best round, when there is one.
  final HistoryEntry? first;
  final HistoryEntry? latest;

  /// The heaviest set ever (most reps at that weight); for cardio the best
  /// round ever.
  final LoggedSet? best;

  /// Finished workouts that included it.
  final int workouts;

  bool get started => first != null;

  /// Latest heaviest weight minus the first one (kg); null when never done
  /// and for cardio.
  double? get gain =>
      first == null || isCardio ? null : latest!.topWeight - first!.topWeight;

  /// Cardio: the change from the first best round to the latest; null with
  /// only one.
  CardioChange? get cardioGain {
    final from = first?.bestRound;
    final to = latest?.bestRound;
    if (from == null || to == null || identical(first, latest)) return null;
    return Cardio.change(from, to);
  }
}

/// A plan day an exercise is on: "Day 1 · Chest & Back".
typedef PlanDayRef = ({int number, LocalizedName name});

/// Every time one exercise was done, newest first, and the progress.
@immutable
class ExerciseHistory {
  const new({
    required this.progress,
    required this.entries,
    this.days = const [],
  });

  final ExerciseProgress progress;

  /// The plan days it is on, in plan order (usually one; an exercise can be
  /// on more than one day).
  final List<PlanDayRef> days;

  /// Newest first.
  final List<HistoryEntry> entries;

  Exercise get exercise => progress.exercise;
}
