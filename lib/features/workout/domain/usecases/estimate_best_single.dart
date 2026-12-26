import 'package:gym_tracker/features/workout/domain/entities/exercise_history.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/usecases/working_sets.dart';
import 'package:meta/meta.dart';

/// One workout's best estimate.
typedef EstimatePoint = ({DateTime date, double value});

/// The estimated best single of one kg exercise over the last 3 months.
/// Worked out on the phone and never stored: not a record.
@immutable
class BestSingleEstimate {
  const new(this.points);

  /// Oldest first, one per workout that had a set to estimate from; never
  /// empty.
  final List<EstimatePoint> points;

  double get latest => points.last.value;

  /// Latest minus the first one; null with only one point.
  double? get change => points.length < 2 ? null : latest - points.first.value;
}

/// The Epley estimate of the best single from the sets of 1 to 10 reps.
class EstimateBestSingle {
  const new();

  /// Above this the formula is too far off.
  static const maxReps = 10;

  static const months = 3;

  /// weight × (1 + reps / 30); one rep is the weight itself.
  static double epley(double weight, int reps) =>
      reps == 1 ? weight : weight * (1 + reps / 30);

  /// Null when the exercise isn't weighed in kg, or no workout of the last
  /// 3 months before [now] had a set to estimate from. Warm-ups and cardio
  /// never count.
  BestSingleEstimate? call(ExerciseHistory history, DateTime now) {
    if (history.exercise.unit != ExerciseUnit.kg) return null;
    final since = _monthsBack(now);
    final points = <EstimatePoint>[];
    // Entries are newest first.
    for (final entry in history.entries.reversed) {
      if (entry.date.toLocal().isBefore(since)) continue;
      double? best;
      for (final s in countedSets(entry.sets)) {
        if (s.isCardio || s.weight <= 0 || s.reps < 1 || s.reps > maxReps) {
          continue;
        }
        final value = epley(s.weight, s.reps);
        if (best == null || value > best) best = value;
      }
      if (best != null) points.add((date: entry.date, value: best));
    }
    return points.isEmpty ? null : BestSingleEstimate(points);
  }

  /// The start of the same day [months] calendar months before [now], or of
  /// that month's last day when it is shorter (31 May → 28 February).
  static DateTime _monthsBack(DateTime now) {
    final today = now.toLocal();
    final lastDay = DateTime(today.year, today.month - months + 1, 0).day;
    return DateTime(
      today.year,
      today.month - months,
      today.day > lastDay ? lastDay : today.day,
    );
  }
}
