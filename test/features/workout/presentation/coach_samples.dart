import 'package:gym_tracker/features/workout/data/datasources/plan_templates.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';

/// A coach's notes of the longest length allowed, 200 characters.
final String coachNoteEn = _full(
  'Keep your knees out and pause one second at the bottom. ',
);
final String coachNoteAr = _full('افتح ركبك لبره واقف ثانية تحت قبل ما تطلع. ');

String _full(String phrase) {
  final text = (phrase * 10).substring(0, 200);
  // A note never ends with a space.
  return text.endsWith(' ') ? '${text.substring(0, 199)}.' : text;
}

/// [exercise] with the coach's fields, as a sync brings it.
Exercise coached(Exercise exercise, {String? note, num? target, int? rir}) =>
    Exercise.fromJson({
      ...exercise.toJson(),
      'coach_note': ?note,
      'target_weight': ?target,
      'target_rir': ?rir,
    });

/// The 5-day template with the coach's [note], [target] and [rir] on the
/// exercises [ids].
WorkoutPlan coachedPlan({
  String? note,
  num? target = 100,
  int? rir,
  Set<String> ids = const {
    'flat_db_press',
    'wide_lat_pulldown',
    'alternating_db_curl',
    'cable_kickback',
  },
}) => WorkoutPlan(
  days: [
    for (final d in PlanTemplates.fiveDaySplit.days)
      WorkoutDay(
        id: d.id,
        name: d.name,
        exercises: [
          for (final e in d.exercises)
            if (ids.contains(e.id))
              coached(e, note: note, target: target, rir: rir)
            else
              e,
        ],
      ),
  ],
);
