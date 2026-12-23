import 'package:gym_tracker/features/workout/domain/entities/level.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:meta/meta.dart';

/// What the next set's weight comes from: last time, or the coach.
enum Trend {
  /// Hit every target rep last time: add one weight step.
  up,

  /// Close to the target: same weight again.
  keep,

  /// Fell well short: one step lighter.
  down,

  /// Never done: the member picks a weight.
  firstTime,

  /// The coach set a target weight: it is the weight.
  coach,

  /// Cardio: nothing to suggest.
  none,
}

@immutable
class WeightSuggestion {
  const new({required this.trend, this.weight});

  /// kg; null when [trend] is [Trend.firstTime].
  final double? weight;
  final Trend trend;

  @override
  bool operator ==(Object other) =>
      other is WeightSuggestion &&
      other.weight == weight &&
      other.trend == trend;

  @override
  int get hashCode => Object.hash(weight, trend);

  @override
  String toString() => 'WeightSuggestion($weight, $trend)';
}

/// One row of the next workout: the exercise, last time, the suggestion.
@immutable
class ExercisePreview {
  const new({
    required this.exercise,
    required this.lastSets,
    required this.suggestion,
  });

  final Exercise exercise;
  final List<LoggedSet> lastSets;
  final WeightSuggestion suggestion;
}

/// An exercise done in a workout finished today, with the sets of that
/// workout.
@immutable
class DoneExercise {
  const new({required this.exercise, required this.sets});

  final Exercise exercise;
  final List<LoggedSet> sets;
}

/// A workout finished today, for the "Done today" card on home (each
/// exercise opens its notes).
@immutable
class DoneToday {
  const new({
    required this.dayId,
    required this.finishedAt,
    required this.exercises,
    this.dayName,
  });

  final String dayId;

  /// Null when the day was deleted from the plan since.
  final LocalizedName? dayName;
  final DateTime finishedAt;
  final List<DoneExercise> exercises;
}

/// The workout waiting for the member.
@immutable
class NextWorkout {
  const new({
    required this.dayIndex,
    required this.days,
    required this.day,
    required this.exercises,
    this.waitingSince,
    this.trainedToday = false,
    this.level = LevelProgress.start,
    this.doneToday = const [],
  });

  /// 0-based; shown as "Day dayIndex+1 of totalDays".
  final int dayIndex;

  /// Every day of the plan, for "choose another day".
  final List<WorkoutDay> days;
  int get totalDays => days.length;
  final WorkoutDay day;
  final List<ExercisePreview> exercises;

  /// Set when a day was skipped: the date this workout was first due. The
  /// plan doesn't move on by itself, so the screen says it waited.
  final DateTime? waitingSince;

  /// A workout was already finished today (and none is in progress):
  /// starting another asks first.
  final bool trainedToday;

  /// The member's level, shown above the workout.
  final LevelProgress level;

  /// Every workout finished today (newest first, Move rounds left out),
  /// whether or not another one is in progress.
  final List<DoneToday> doneToday;
}
