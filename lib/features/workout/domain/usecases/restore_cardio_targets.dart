import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';

/// Gives the phone's plan its cardio targets back after an old app dropped
/// them (docs/designs/cardio_logging.md, "The phone after the update"): an
/// exercise that is cardio in [account] and not on the [phone], with the same
/// day and exercise id, gets the unit and targets. Its sets, rest, name, order
/// and superset stay; the rep range, target weight and target reps left go.
/// Everything else
/// is left alone; [phone] itself is returned when nothing changes.
WorkoutPlan restoreCardioTargets(WorkoutPlan phone, WorkoutPlan account) {
  var changed = false;
  Exercise restored(String dayId, Exercise e) {
    final from = account
        .dayById(dayId)
        ?.exercises
        .where((x) => x.id == e.id)
        .firstOrNull;
    if (e.isCardio || from == null || !from.isCardio) return e;
    changed = true;
    return Exercise(
      id: e.id,
      name: e.name,
      targetSets: e.targetSets,
      targetReps: 1,
      restSeconds: e.restSeconds,
      weightStep: e.weightStep,
      supersetWithNext: e.supersetWithNext,
      unit: ExerciseUnit.cardio,
      coachNote: e.coachNote,
      targetSecs: from.targetSecs,
      targetMeters: from.targetMeters,
      inMeters: from.inMeters,
    );
  }

  final days = [
    for (final d in phone.days)
      d.copyWith(exercises: [for (final e in d.exercises) restored(d.id, e)]),
  ];
  return changed ? WorkoutPlan(days: days) : phone;
}
