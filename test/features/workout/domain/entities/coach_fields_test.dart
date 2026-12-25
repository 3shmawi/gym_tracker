import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/workout/domain/entities/cardio.dart';
import 'package:gym_tracker/features/workout/domain/entities/next_workout.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/domain/usecases/plan_rules.dart';
import 'package:gym_tracker/features/workout/domain/usecases/suggest_weight.dart';
import 'package:gym_tracker/features/workout/domain/usecases/workout_flow.dart';
import 'package:gym_tracker/features/workout/presentation/workout_analytics.dart';

/// A coach's note and target weight on a plan exercise
/// (docs/designs/coach_exercise_notes.md).
const squat = Exercise(
  id: 'squat',
  name: LocalizedName(ar: 'سكوات', en: 'Squat'),
  targetReps: 5,
  coachNote: 'Knees out',
  targetWeight: 100,
);

Map<String, Object?> json([Map<String, Object?> extra = const {}]) => {
  'id': 'squat',
  'name': {'ar': 'سكوات', 'en': 'Squat'},
  'sets': 3,
  'reps': 5,
  'rest': 90,
  'step': 2.5,
  'superset': false,
  ...extra,
};

WorkoutPlan planOf(Exercise e) => WorkoutPlan(
  days: [
    WorkoutDay(
      id: 'd',
      name: const LocalizedName(ar: 'ي', en: 'D'),
      exercises: [e],
    ),
  ],
);

void main() {
  group('JSON', () {
    test('round trip', () {
      final back = Exercise.fromJson(
        jsonDecode(jsonEncode(squat.toJson())) as Map<String, Object?>,
      );
      expect(back, squat);
      expect(back.hashCode, squat.hashCode);
      expect(back, isNot(Exercise.fromJson(json())));
    });

    test('absent means none, and nothing is written', () {
      final e = Exercise.fromJson(json());
      expect((e.coachNote, e.targetWeight), (null, null));
      expect(e.toJson().keys, isNot(contains('coach_note')));
      expect(e.toJson().keys, isNot(contains('target_weight')));
    });

    test('a malformed or hostile value reads as none, never throws', () {
      for (final note in <Object?>[
        null,
        1,
        ['a'],
        '',
        ' ',
        ' padded ',
        '\u00a0padded',
        'padded\ufeff',
        'ends with a line\n',
        'a\u0000b',
        'a\u202eb',
        'a' * 201,
      ]) {
        final e = Exercise.fromJson(json({'coach_note': note}));
        expect(e.coachNote, isNull, reason: '$note');
      }
      for (final note in [
        'a' * 200,
        '<img src=x onerror=alert(1)>',
        "'; DROP TABLE plans; --",
        'line one\nline two',
      ]) {
        expect(Exercise.fromJson(json({'coach_note': note})).coachNote, note);
      }
      for (final weight in <Object?>[
        null,
        '100',
        true,
        0,
        -5,
        1000.01,
        1.005,
        double.infinity,
        double.nan,
      ]) {
        final e = Exercise.fromJson(json({'target_weight': weight}));
        expect(e.targetWeight, isNull, reason: '$weight');
      }
      for (final weight in [0.01, 72.55, 999.99, 1000]) {
        expect(
          Exercise.fromJson(json({'target_weight': weight})).targetWeight,
          weight.toDouble(),
        );
      }
    });

    test('plates are whole; reps and seconds have no target', () {
      double? read(String unit, num weight) =>
          Exercise.fromJson(json({'unit': unit, 'target_weight': weight}))
              .targetWeight;
      expect(read('plate', 7), 7);
      expect(read('plate', 7.5), isNull);
      expect(read('plate', 1001), isNull);
      expect(read('reps', 10), isNull);
      expect(read('seconds', 10), isNull);
    });
  });

  group('target_rir', () {
    Exercise read(Object? rir, [String unit = 'kg']) =>
        Exercise.fromJson(json({'unit': unit, 'target_rir': rir}));

    test('round trip, written only when set', () {
      final e = read(2);
      expect(e.targetRir, 2);
      expect(Exercise.fromJson(e.toJson()), e);
      expect(Exercise.fromJson(e.toJson()).hashCode, e.hashCode);
      expect(e, isNot(Exercise.fromJson(json())));
      expect(Exercise.fromJson(json()).toJson(), isNot(contains('target_rir')));
    });

    test('a hostile value reads as none, never throws', () {
      for (final bad in <Object?>[null, '2', 2.5, -1, 6, true, <int>[]]) {
        expect(read(bad).targetRir, isNull, reason: '$bad');
      }
      for (final unit in ['kg', 'plate', 'reps']) {
        expect(read(0, unit).targetRir, 0);
        expect(read(5, unit).targetRir, 5);
      }
      expect(read(2, 'seconds').targetRir, isNull);
      expect(read(2, 'cardio').targetRir, isNull);
    });

    test('copies keep it; a unit that has none drops it', () {
      final e = read(2);
      expect(e.copyWith(targetSets: 4).targetRir, 2);
      expect(e.copyWith(unit: ExerciseUnit.plate).targetRir, 2);
      expect(e.copyWith(unit: ExerciseUnit.reps).targetRir, 2);
      expect(e.copyWith(unit: ExerciseUnit.seconds).targetRir, isNull);
      expect(e.copyWith(unit: ExerciseUnit.cardio).targetRir, isNull);
      expect(e.withRange(8).targetRir, 2);
      expect(e.withCardio(const CardioTarget(secs: 60)).targetRir, 2);
    });

    test('plan rules', () {
      Exercise e(int rir, [ExerciseUnit unit = ExerciseUnit.kg]) => Exercise(
        id: 'e',
        name: const LocalizedName(ar: 'ا', en: 'E'),
        unit: unit,
        targetRir: rir,
      );
      expect(validatePlan(planOf(e(0))), isNull);
      expect(validatePlan(planOf(e(5, ExerciseUnit.reps))), isNull);
      for (final bad in [e(-1), e(6), e(1, ExerciseUnit.seconds)]) {
        expect(validatePlan(planOf(bad)), 'target rir out of range');
      }
    });
  });

  group('copies', () {
    test('keep both; a real unit change drops the target', () {
      expect(squat.copyWith(targetSets: 4).coachNote, 'Knees out');
      expect(squat.copyWith(targetSets: 4).targetWeight, 100);
      expect(squat.copyWith(unit: ExerciseUnit.kg).targetWeight, 100);
      final plate = squat.copyWith(unit: ExerciseUnit.plate);
      expect((plate.coachNote, plate.targetWeight), ('Knees out', null));
      final range = squat.withRange(8);
      expect((range.coachNote, range.targetWeight), ('Knees out', 100));
    });
  });

  group('validatePlan', () {
    test('names what is wrong', () {
      expect(validatePlan(planOf(squat)), isNull);
      expect(
        validatePlan(
          planOf(
            const Exercise(
              id: 'e',
              name: LocalizedName(ar: 'ا', en: 'E'),
              coachNote: ' x',
            ),
          ),
        ),
        'bad coach note',
      );
      expect(
        validatePlan(
          planOf(
            const Exercise(
              id: 'e',
              name: LocalizedName(ar: 'ا', en: 'E'),
              unit: ExerciseUnit.reps,
              targetWeight: 5,
            ),
          ),
        ),
        'target weight out of range',
      );
      expect(PlanLimits.maxCoachNote, 200);
      expect(PlanLimits.maxTargetWeight, 1000);
    });
  });

  group('the weight', () {
    final history = [
      for (var i = 0; i < 3; i++)
        const LoggedSet(exerciseId: 'squat', weight: 80, reps: 5),
    ];
    WorkoutDay day(Exercise e) => planOf(e).days.single;
    SetCursor cursor(Exercise e, [List<LoggedSet> logged = const []]) =>
        const WorkoutFlow().next(
          day(e),
          logged,
          {'squat': history},
          suggestions: {'squat': const SuggestWeight()(e, history)},
        )!;

    test('the target comes before history, also with none', () {
      const coach = WeightSuggestion(weight: 100, trend: Trend.coach);
      expect(const SuggestWeight()(squat, history), coach);
      expect(const SuggestWeight()(squat, const []), coach);
    });

    test('fills the first set: fixed reps, a range, a plate', () {
      expect((cursor(squat).weight, cursor(squat).reps), (100, 5));
      final range = squat.withRange(8);
      expect((cursor(range).weight, cursor(range).reps), (100, 5));
      final plate = Exercise.fromJson(
        json({'unit': 'plate', 'target_weight': 7}),
      );
      expect(cursor(plate).weight, 7);
    });

    test("today's last set still wins", () {
      const set = LoggedSet(exerciseId: 'squat', weight: 95, reps: 4);
      expect((cursor(squat, [set]).weight, cursor(squat, [set]).reps), (95, 4));
    });

    test('without a target nothing changes', () {
      expect(cursor(Exercise.fromJson(json())).weight, 80);
    });
  });

  test('workout_finished carries counts, no text and no weight', () {
    final properties = WorkoutAnalytics.finished(
      day: planOf(squat).days.single,
      dayNumber: 1,
      sets: 3,
      plannedSets: 3,
      minutes: 40,
      records: 0,
    );
    expect(properties.keys, {
      'day',
      'sets',
      'planned_sets',
      'minutes',
      'records',
      'coach_notes',
      'coach_targets',
      'cardio_rounds',
      'warmup_sets',
      'effort_sets',
    });
    expect((properties['coach_notes'], properties['coach_targets']), (1, 1));
    expect(properties.values.every((v) => v is int), isTrue);
  });
}
