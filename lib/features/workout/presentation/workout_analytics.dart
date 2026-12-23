import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';

/// Properties of the workout events: counts only, never a note, a weight, a
/// name or an id.
abstract final class WorkoutAnalytics {
  /// `workout_finished`. `coach_notes` / `coach_targets`: how many of the
  /// day's exercises had the coach's note / target weight.
  static Map<String, Object> finished({
    required WorkoutDay day,
    required int dayNumber,
    required int sets,
    required int plannedSets,
    required int minutes,
    required int records,
    int cardioRounds = 0,
  }) => {
    'day': dayNumber,
    'sets': sets,
    'planned_sets': plannedSets,
    'minutes': minutes,
    'records': records,
    'cardio_rounds': cardioRounds,
    'coach_notes': day.exercises.where((e) => e.coachNote != null).length,
    'coach_targets': day.exercises.where((e) => e.targetWeight != null).length,
  };
}
