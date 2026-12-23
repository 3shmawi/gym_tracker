import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/workout/domain/entities/cardio.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/domain/usecases/get_exercise_history.dart';
import 'package:gym_tracker/features/workout/domain/usecases/summarize_workout.dart';

import '../../../../helpers/cardio_samples.dart';

LoggedSet _r({int? secs, int? meters, String id = 'outdoor_run'}) =>
    cardioSet(id, secs: secs, meters: meters);

const _bare = LoggedSet(exerciseId: 'outdoor_run', weight: 0, reps: 1);

WorkoutSession _on(int day, List<LoggedSet> sets) => WorkoutSession(
  dayId: 'cardio-day',
  finishedAt: DateTime(2026, 10, day),
  sets: sets,
);

void main() {
  group('Cardio.record', () {
    (int?, int?, RecordKind)? record(
      List<LoggedSet> today,
      List<LoggedSet> earlier,
    ) {
      final r = Cardio.record(today, earlier);
      return r == null ? null : (r.round.secs, r.round.meters, r.kind);
    }

    test('the first time and bare sets are no record', () {
      expect(record([_r(secs: 1800, meters: 5000)], const []), isNull);
      expect(record([_r(secs: 1800, meters: 5000)], const [_bare]), isNull);
      expect(record(const [_bare], [_r(secs: 1800, meters: 5000)]), isNull);
    });

    test('longest distance needs a further distance, to 100 m', () {
      final earlier = [_r(secs: 1800, meters: 5000), _r(meters: 3000)];
      expect(record([_r(meters: 5100)], earlier), (
        null,
        5100,
        RecordKind.longestDistance,
      ));
      // 5.04 km is the same 5 km: not longer, but it can be faster.
      expect(record([_r(meters: 5040)], earlier), isNull);
      expect(record([_r(secs: 1790, meters: 5040)], earlier), (
        1790,
        5040,
        RecordKind.fastestTime,
      ));
    });

    test('under 100 m a metre more is longer', () {
      expect(record([_r(meters: 51)], [_r(meters: 50)]), (
        null,
        51,
        RecordKind.longestDistance,
      ));
      expect(record([_r(meters: 50)], [_r(meters: 50)]), isNull);
    });

    test('fastest beats every earlier round of that distance; a tie does '
        'not', () {
      final earlier = [
        _r(secs: 1860, meters: 5000),
        _r(secs: 1810, meters: 5000),
        _r(meters: 5000),
        _r(secs: 4000, meters: 10000),
      ];
      expect(record([_r(secs: 1780, meters: 5000)], earlier), (
        1780,
        5000,
        RecordKind.fastestTime,
      ));
      expect(record([_r(secs: 1810, meters: 5000)], earlier), isNull);
      expect(record([_r(secs: 1830, meters: 5000)], earlier), isNull);
    });

    test('two distances: the longer one is shown', () {
      final earlier = [
        _r(secs: 1800, meters: 5000),
        _r(secs: 4000, meters: 10000),
      ];
      final today = [
        _r(secs: 1700, meters: 5000),
        _r(secs: 3900, meters: 10000),
      ];
      expect(record(today, earlier), (3900, 10000, RecordKind.fastestTime));
      expect(record(today.reversed.toList(), earlier), (
        3900,
        10000,
        RecordKind.fastestTime,
      ));
    });

    test('longest time only when no round ever had a distance', () {
      expect(record([_r(secs: 1300)], [_r(secs: 1200), _r(secs: 900)]), (
        1300,
        null,
        RecordKind.longestTime,
      ));
      expect(record([_r(secs: 1200)], [_r(secs: 1200)]), isNull);
      expect(
        record([_r(secs: 1300)], [_r(secs: 1200), _r(meters: 1000)]),
        isNull,
      );
      expect(
        record([_r(secs: 1300), _r(meters: 100)], [_r(secs: 1200)]),
        isNull,
      );
    });

    test('time only, then a distance: no record for it', () {
      expect(record([_r(secs: 1100, meters: 3000)], [_r(secs: 1200)]), isNull);
    });
  });

  test('summary: one record an exercise, over every earlier round, in the '
      'order of today', () {
    final summary = const SummarizeWorkout()(
      [
        _r(secs: 1500, id: 'treadmill'),
        const LoggedSet(exerciseId: 'press', weight: 30, reps: 5),
        _r(secs: 1780, meters: 5000),
        _r(secs: 1790, meters: 5000),
      ],
      [
        // Not the best round of its workout, still compared.
        _on(1, [_r(secs: 1770, meters: 5000), _r(secs: 4000, meters: 10000)]),
        _on(2, [
          _r(secs: 1800, meters: 5000),
          _r(secs: 1200, id: 'treadmill'),
          const LoggedSet(exerciseId: 'press', weight: 20, reps: 5),
        ]),
      ],
      startedAt: DateTime(2026, 11),
      now: DateTime(2026, 11, 1, 1),
    );
    expect(
      [for (final r in summary.records) (r.exerciseId, r.kind)],
      [('treadmill', RecordKind.longestTime), ('press', RecordKind.weight)],
    );
    final first = summary.records.first;
    expect((first.weight, first.reps, first.secs), (0, 1, 1500));
  });

  group('changes', () {
    CardioChange? change(LoggedSet from, LoggedSet to) =>
        Cardio.change(from, to);

    test('the time at the same distance, else the distance, else the time', () {
      expect(
        change(_r(secs: 1810, meters: 5000), _r(secs: 1780, meters: 5040)),
        const CardioChange(CardioChangeKind.time, -30),
      );
      expect(
        change(_r(secs: 100, meters: 5000), _r(secs: 100, meters: 5000))!.delta,
        0,
      );
      expect(
        change(_r(meters: 5000), _r(secs: 100, meters: 6000)),
        const CardioChange(CardioChangeKind.distance, 1000),
      );
      final longer = change(_r(secs: 600), _r(secs: 900))!;
      expect((longer.kind, longer.isUp), (CardioChangeKind.duration, true));
      expect(change(_r(meters: 5000), _r(secs: 1, meters: 5000)), isNull);
      expect(change(_r(secs: 600), _r(meters: 5000)), isNull);
      expect(change(_r(secs: 600, meters: 100), _r(secs: 600)), isNull);
    });

    test('history passes over a workout with only bare sets', () {
      final h = const GetExerciseHistory()(cardioPlan, [
        _on(1, [_r(secs: 1860, meters: 5000)]),
        _on(2, const [_bare]),
        _on(3, [_r(secs: 1780, meters: 5000)]),
        _on(4, const [_bare]),
      ], 'outdoor_run')!;
      expect(
        [for (final e in h.entries) e.cardioChange],
        [null, const CardioChange(CardioChangeKind.time, -80), null, null],
      );
      expect(h.entries.first.bestRound, isNull);
      final p = h.progress;
      expect((p.first!.date.day, p.latest!.date.day, p.workouts), (1, 3, 4));
      expect(p.best!.secs, 1780);
      expect(p.cardioGain, const CardioChange(CardioChangeKind.time, -80));
      expect(p.gain, isNull);
    });

    test('one best round has no gain; only bare sets have none at all', () {
      for (final (sessions, secs) in [
        (
          [
            _on(1, const [_bare]),
            _on(2, [_r(secs: 1780, meters: 5000)]),
          ],
          1780,
        ),
        (
          [
            _on(1, const [_bare]),
            _on(2, const [_bare]),
          ],
          null,
        ),
      ]) {
        final p = const GetExerciseHistory()(
          cardioPlan,
          sessions,
          'outdoor_run',
        )!.progress;
        expect((p.best?.secs, p.latest!.date.day), (secs, 2));
        expect(p.cardioGain, isNull);
      }
    });
  });

  test('pace', () {
    expect(Cardio.paceSecs(1780, 5000), 356);
  });
}
