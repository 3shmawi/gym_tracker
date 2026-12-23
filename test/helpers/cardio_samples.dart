import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';

/// 20 minutes on the treadmill, one round.
const treadmill = Exercise(
  id: 'treadmill',
  name: LocalizedName(ar: 'مشاية', en: 'Treadmill'),
  targetSets: 1,
  targetReps: 1,
  restSeconds: 60,
  unit: ExerciseUnit.cardio,
  targetSecs: 1200,
);

/// Two runs of 5 km in under 30 minutes.
const run5k = Exercise(
  id: 'outdoor_run',
  name: LocalizedName(ar: 'جري في الشارع', en: 'Outdoor run'),
  targetSets: 2,
  targetReps: 1,
  restSeconds: 60,
  unit: ExerciseUnit.cardio,
  targetSecs: 1800,
  targetMeters: 5000,
);

/// Three rows of 500 m.
const rower = Exercise(
  id: 'rowing_machine',
  name: LocalizedName(ar: 'جهاز التجديف', en: 'Rowing machine'),
  targetReps: 1,
  restSeconds: 60,
  unit: ExerciseUnit.cardio,
  targetMeters: 500,
  inMeters: true,
);

/// A day of cardio only.
const cardioPlan = WorkoutPlan(
  days: [
    WorkoutDay(
      id: 'cardio-day',
      name: LocalizedName(ar: 'كارديو', en: 'Cardio'),
      exercises: [treadmill, run5k, rower],
    ),
  ],
);

LoggedSet cardioSet(String id, {int? secs, int? meters}) =>
    LoggedSet.cardio(exerciseId: id, secs: secs, meters: meters);

/// Two weeks of the cardio day; the first run is a bare set from an old app.
final List<WorkoutSession> cardioSessions = [
  WorkoutSession(
    dayId: 'cardio-day',
    finishedAt: DateTime(2026, 10, 20, 19),
    sets: const [LoggedSet(exerciseId: 'outdoor_run', weight: 0, reps: 1)],
  ),
  WorkoutSession(
    dayId: 'cardio-day',
    finishedAt: DateTime(2026, 10, 27, 19),
    sets: [
      cardioSet('treadmill', secs: 1200, meters: 3000),
      cardioSet('outdoor_run', secs: 1780, meters: 5000),
      cardioSet('outdoor_run', secs: 3930, meters: 10000),
      cardioSet('rowing_machine', meters: 500),
    ],
  ),
];

/// Three runs of 5 km, each quicker than the one before (the newest last).
final List<WorkoutSession> runSessions = [
  for (final (day, secs) in [(13, 1860), (20, 1810), (27, 1780)])
    WorkoutSession(
      dayId: 'cardio-day',
      finishedAt: DateTime(2026, 10, day, 19),
      sets: [cardioSet('outdoor_run', secs: secs, meters: 5000)],
    ),
];
