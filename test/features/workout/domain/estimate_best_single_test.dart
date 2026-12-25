import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/workout/domain/entities/exercise_history.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/domain/usecases/estimate_best_single.dart';

LoggedSet _set(double weight, int reps, {bool warmup = false, int? rir}) =>
    LoggedSet(
      exerciseId: 'x',
      weight: weight,
      reps: reps,
      warmup: warmup,
      rir: rir,
    );

/// [entries] newest first, as `GetExerciseHistory` gives them.
ExerciseHistory _history(
  List<HistoryEntry> entries, [
  ExerciseUnit unit = ExerciseUnit.kg,
]) => ExerciseHistory(
  progress: ExerciseProgress(
    exercise: Exercise(
      id: 'x',
      name: const LocalizedName(en: 'X', ar: 'س'),
      unit: unit,
    ),
  ),
  entries: entries,
);

HistoryEntry _entry(DateTime date, List<LoggedSet> sets) =>
    HistoryEntry(date: date, sets: sets);

void main() {
  const estimate = EstimateBestSingle();
  final now = DateTime(2026, 11, 3, 20);
  double? latest(List<LoggedSet> sets) =>
      estimate(_history([_entry(now, sets)]), now)?.latest;

  group('EstimateBestSingle', () {
    test('Epley: 100 × 5 is 116.7', () {
      expect(latest([_set(100, 5)]), closeTo(116.667, 0.001));
    });

    test('one rep is the weight itself', () {
      expect(latest([_set(100, 1)]), 100);
    });

    test('1 to 10 reps only, and a weight above zero', () {
      expect(latest([_set(60, 10)]), 80);
      expect(latest([_set(60, 11)]), isNull);
      expect(latest([_set(60, 0)]), isNull);
      expect(latest([_set(0, 5)]), isNull);
    });

    test('a heavier warm-up and cardio never count', () {
      expect(
        latest([
          _set(100, 5, warmup: true),
          _set(60, 5),
          const LoggedSet.cardio(exerciseId: 'x', secs: 60),
        ]),
        70,
      );
    });

    test('the best estimate, not the heaviest set', () {
      // 90 × 10 = 120 beats 100 × 3 = 110.
      expect(latest([_set(100, 3), _set(90, 10)]), 120);
    });

    test('only kg exercises', () {
      for (final unit in ExerciseUnit.values) {
        final got = estimate(
          _history([
            _entry(now, [_set(50, 5)]),
          ], unit),
          now,
        );
        expect(got != null, unit == ExerciseUnit.kg, reason: unit.name);
      }
    });

    test('oldest first, one per workout, change from the first', () {
      final got = estimate(
        _history([
          _entry(DateTime(2026, 11, 2), [_set(110, 1)]),
          _entry(DateTime(2026, 10, 20), [_set(60, 15)]),
          _entry(DateTime(2026, 10, 2), [_set(100, 1), _set(90, 1)]),
        ]),
        now,
      )!;
      expect(got.points.map((p) => p.value), [100, 110]);
      expect(got.points.first.date, DateTime(2026, 10, 2));
      expect(got.change, 10);
    });

    test('one point has no change', () {
      final got = estimate(
        _history([
          _entry(now, [_set(100, 1)]),
        ]),
        now,
      )!;
      expect(got.change, isNull);
    });

    test('nothing to estimate: null', () {
      expect(estimate(_history(const []), now), isNull);
    });

    bool counted(DateTime date, DateTime today) =>
        estimate(
          _history([
            _entry(date, [_set(100, 1)]),
          ]),
          today,
        ) !=
        null;

    test('the same day 3 months back is in, the day before is not', () {
      expect(counted(DateTime(2026, 8, 3), now), isTrue);
      expect(counted(DateTime(2026, 8, 2, 23, 59), now), isFalse);
    });

    test('a shorter month ends the window on its last day', () {
      final may31 = DateTime(2026, 5, 31, 9);
      expect(counted(DateTime(2026, 2, 28), may31), isTrue);
      expect(counted(DateTime(2026, 2, 27, 23), may31), isFalse);
      // Across a year, into a leap February.
      final may30 = DateTime(2028, 5, 30);
      expect(counted(DateTime(2028, 2, 29), may30), isTrue);
      expect(counted(DateTime(2028, 2, 28), may30), isFalse);
      expect(counted(DateTime(2025, 11, 15), DateTime(2026, 2, 15)), isTrue);
    });
  });

  group('HistoryEntry.effort', () {
    int? effort(List<LoggedSet> sets) => _entry(now, sets).effort;

    test('the fewest reps left at the heaviest weight', () {
      expect(
        effort([
          _set(40, 8, rir: 0),
          _set(60, 8, rir: 3),
          _set(60, 7, rir: 1),
          _set(60, 7),
        ]),
        1,
      );
    });

    test('null when no set at the heaviest weight was answered', () {
      expect(effort([_set(40, 8, rir: 2), _set(60, 8)]), isNull);
    });
  });
}
