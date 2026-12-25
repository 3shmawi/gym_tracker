import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/workout/domain/entities/cardio.dart';
import 'package:gym_tracker/features/workout/domain/entities/next_workout.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_draft.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/domain/usecases/cardio_entry.dart';
import 'package:gym_tracker/features/workout/domain/usecases/edit_plan.dart';
import 'package:gym_tracker/features/workout/domain/usecases/get_next_workout.dart';
import 'package:gym_tracker/features/workout/domain/usecases/plan_rules.dart';
import 'package:gym_tracker/features/workout/domain/usecases/restore_cardio_targets.dart';
import 'package:gym_tracker/features/workout/domain/usecases/summarize_workout.dart';

import '../../../../helpers/cardio_samples.dart';

WorkoutPlan _plan(Exercise e) => WorkoutPlan(
  days: [
    WorkoutDay(
      id: 'd',
      name: const LocalizedName(ar: 'يوم', en: 'Day'),
      exercises: [e],
    ),
  ],
);

void main() {
  group('Exercise', () {
    test('cardio targets are kept by JSON; other units carry none', () {
      for (final e in [treadmill, run5k, rower]) {
        expect(Exercise.fromJson(e.toJson()), e);
        expect(e.step, 0);
        expect(Exercise.isValidTargetWeight(10, ExerciseUnit.cardio), isFalse);
      }
      expect(rower.toJson()['dist'], 'm');
      // The cardio keys on another unit are not read.
      final strength = Exercise.fromJson({...treadmill.toJson(), 'unit': 'kg'});
      expect(strength.targetSecs, isNull);
    });

    test('wrong types and an unknown distance unit throw', () {
      for (final bad in <Map<String, Object?>>[
        {'secs': '600'},
        {'meters': 1.5},
        {'dist': 'mi'},
      ]) {
        expect(
          () => Exercise.fromJson({...treadmill.toJson(), ...bad}),
          throwsA(anything),
          reason: '$bad',
        );
      }
    });
  });

  group('Cardio rules', () {
    test('distances match to 100 m, under 100 m exactly', () {
      expect(Cardio.sameDistance(5000, 5049), isTrue);
      expect(Cardio.sameDistance(5000, 5050), isFalse);
      expect(Cardio.sameDistance(50, 51), isFalse);
      expect(Cardio.sameDistance(50, 50), isTrue);
    });

    test('pace and the 60 km/h warning', () {
      expect(Cardio.paceSecs(1800, 5000), 360);
      expect(Cardio.paceSecs(60, 99), isNull);
      expect(Cardio.paceSecs(null, 5000), isNull);
      expect(Cardio.tooFast(60, 1000), isFalse);
      expect(Cardio.tooFast(59, 1000), isTrue);
      expect(Cardio.tooFast(null, 1000), isFalse);
    });

    test('best round: longest, then quickest, timed first', () {
      LoggedSet r({int? secs, int? meters}) =>
          cardioSet('x', secs: secs, meters: meters);
      expect(
        Cardio.bestRound([r(meters: 1000, secs: 300), r(meters: 2000)]),
        r(meters: 2000),
      );
      expect(
        Cardio.bestRound([r(meters: 1000), r(meters: 1000, secs: 300)]),
        r(meters: 1000, secs: 300),
      );
      expect(
        Cardio.bestRound([
          r(meters: 1000, secs: 300),
          r(meters: 1000, secs: 250),
        ]),
        r(meters: 1000, secs: 250),
      );
      expect(Cardio.bestRound([r(secs: 60), r(secs: 90)]), r(secs: 90));
      expect(
        Cardio.bestRound(const [
          LoggedSet(exerciseId: 'x', weight: 20, reps: 1),
        ]),
        isNull,
      );
    });

    test('what is filled in', () {
      ({int? secs, int? meters}) fill(
        Exercise e, {
        List<LoggedSet> today = const [],
        List<LoggedSet> last = const [],
        int set = 1,
      }) => Cardio.filledIn(e, today: today, last: last, setNumber: set);

      final last = [
        cardioSet('r', secs: 1700, meters: 5000),
        cardioSet('r', secs: 1800, meters: 5000),
      ];
      expect(fill(run5k), (secs: null, meters: 5000));
      expect(fill(run5k, last: last), (secs: 1700, meters: 5000));
      expect(fill(run5k, last: last, set: 9), (secs: 1800, meters: 5000));
      // The target changed from 10 km to 5 km: the old time is not carried.
      expect(fill(run5k, last: [cardioSet('r', secs: 3600, meters: 10000)]), (
        secs: null,
        meters: 5000,
      ));
      expect(fill(treadmill), (secs: 1200, meters: null));
      expect(
        fill(treadmill, last: [cardioSet('t', secs: 1200, meters: 3000)]),
        (secs: 1200, meters: 3000),
      );
      expect(fill(treadmill, last: [cardioSet('t', secs: 900, meters: 2000)]), (
        secs: 1200,
        meters: null,
      ));
      expect(fill(run5k, today: [cardioSet('r', secs: 100)], last: last), (
        secs: 100,
        meters: null,
      ));
    });
  });

  group('LoggedSet', () {
    test('cardio keys only when set, and they come back', () {
      final s = cardioSet('t', secs: 60, meters: 200);
      expect((s.weight, s.reps, s.isCardio), (0, 1, true));
      expect(LoggedSet.fromJson(s.toJson()), s);
      expect(cardioSet('t', secs: 60).toJson(), isNot(contains('meters')));
      const plain = LoggedSet(exerciseId: 'a', weight: 1, reps: 2);
      expect(plain.toJson().keys, ['exercise', 'weight', 'reps']);
    });

    test('the id of a workout did not change with the new fields', () {
      // Computed by the code before cardio.
      final s = WorkoutSession(
        dayId: 'day-1',
        finishedAt: DateTime.utc(2026, 11, 3, 18, 30, 5, 0, 123456),
        sets: const [
          LoggedSet(exerciseId: 'flat_db_press', weight: 22.5, reps: 12),
          LoggedSet(exerciseId: 'plank', weight: 0, reps: 45),
        ],
      );
      expect(
        s.clientId,
        '2fc2b94cbe6b8a4a3d05d44e874425b616b904638413ad56eb16222be16aa22e',
      );
    });
  });

  group('LoggedSet effort (rir, warmup)', () {
    const plain = {'exercise': 'squat', 'weight': 60.0, 'reps': 8};
    LoggedSet read(Map<String, Object?> extra) =>
        LoggedSet.fromJson({...plain, ...extra});

    test('round trip; a plain set is written as before', () {
      for (final s in const [
        LoggedSet(exerciseId: 'squat', weight: 60, reps: 8, rir: 0),
        LoggedSet(exerciseId: 'squat', weight: 60, reps: 8, rir: 5),
        LoggedSet(exerciseId: 'squat', weight: 60, reps: 8, warmup: true),
      ]) {
        expect(LoggedSet.fromJson(s.toJson()), s);
        expect(LoggedSet.fromJson(s.toJson()).hashCode, s.hashCode);
        expect(s, isNot(read({})));
      }
      expect(read({}).toJson(), plain);
    });

    test('a hostile value is dropped, never thrown on', () {
      for (final bad in <Object?>['2', 2.5, -1, 6, null, true, <int>[]]) {
        expect(read({'rir': bad}).rir, isNull, reason: '$bad');
      }
      for (final bad in <Object?>['true', 1, false, null]) {
        expect(read({'warmup': bad}).warmup, isFalse, reason: '$bad');
      }
      final both = read({'rir': 2, 'warmup': true});
      expect((both.rir, both.warmup), (null, true));
      for (final cardio in <Map<String, Object?>>[
        {'secs': 60},
        {'meters': 100},
      ]) {
        final s = read({...cardio, 'rir': 2, 'warmup': true});
        expect((s.rir, s.warmup), (null, false), reason: '$cardio');
      }
    });

    test('the workout id ignores them', () {
      String id(Map<String, Object?> extra) => WorkoutSession(
        dayId: 'day-1',
        finishedAt: DateTime.utc(2026, 10, 2),
        sets: [read(extra)],
      ).clientId;
      expect(id({'rir': 2}), id({}));
      expect(id({'warmup': true}), id({}));
    });
  });

  group('CardioTimer', () {
    final start = DateTime.utc(2026, 11, 2, 18);

    test('counts from the clock: killed, clock back, at most 10 hours', () {
      final t = CardioTimer(
        exerciseId: 'treadmill',
        collectedMs: 5900,
        startedAt: start,
      );
      expect(t.seconds(start.add(const Duration(minutes: 1))), 65);
      expect(t.seconds(start.subtract(const Duration(hours: 1))), 5);
      expect(t.seconds(start.add(const Duration(hours: 30))), 36000);
      expect(CardioTimer.tryParse(t.toJson()), t);
    });

    test('anything else is no timer, never a crash', () {
      for (final bad in <Object?>[
        null,
        'x',
        <String, Object?>{},
        {'exercise': '', 'collected_ms': 0},
        {'exercise': 'a' * 65, 'collected_ms': 0},
        {'exercise': 'a', 'collected_ms': -1},
        {'exercise': 'a', 'collected_ms': 36000001},
        {'exercise': 'a', 'collected_ms': '1'},
        {'exercise': 'a', 'collected_ms': 1, 'started_at': 'soon'},
        {'exercise': 'a', 'collected_ms': 1, 'started_at': 5},
      ]) {
        expect(CardioTimer.tryParse(bad), isNull, reason: '$bad');
      }
    });

    test('is kept in the draft', () {
      final draft = WorkoutDraft(
        dayId: 'd',
        startedAt: start,
        cardioTimer: const CardioTimer(exerciseId: 'a', collectedMs: 10),
      );
      expect(
        WorkoutDraft.fromJson(draft.toJson()).cardioTimer,
        draft.cardioTimer,
      );
      expect(draft.copyWith(cardioTimer: () => null).cardioTimer, isNull);
    });
  });

  group('history and summary', () {
    const press = Exercise(
      id: 'treadmill',
      name: LocalizedName(ar: 'م', en: 'T'),
      targetSets: 1,
    );
    final old = WorkoutSession(
      dayId: 'd',
      finishedAt: DateTime(2026, 10, 30),
      sets: const [LoggedSet(exerciseId: 'treadmill', weight: 20, reps: 1)],
    );
    final run = WorkoutSession(
      dayId: 'd',
      finishedAt: DateTime(2026, 10, 20),
      sets: [cardioSet('treadmill', secs: 900)],
    );
    NextWorkout next(Exercise e) => const GetNextWorkout()(
      _plan(e),
      [run, old],
      now: DateTime(2026, 11),
      workspace: null,
    );

    test('last time is of the same kind, and cardio suggests nothing', () {
      final cardio = next(treadmill).exercises.single;
      expect(cardio.lastSets, run.sets);
      expect(cardio.suggestion.trend, Trend.none);
      expect(cardio.suggestion.weight, isNull);
      expect(next(press).exercises.single.lastSets, old.sets);
    });

    test('a bare weight set on a cardio id: no volume, no record', () {
      final summary = const SummarizeWorkout()(
        const [LoggedSet(exerciseId: 'treadmill', weight: 40, reps: 1)],
        [run, old],
        startedAt: DateTime(2026, 11),
        now: DateTime(2026, 11, 1, 1),
      );
      expect((summary.sets, summary.volume), (1, 0));
      expect(summary.records, isEmpty);
    });

    test("today's cardio is added up", () {
      final summary = const SummarizeWorkout()(
        [
          cardioSet('treadmill', secs: 600, meters: 1000),
          cardioSet('outdoor_run', meters: 5000),
        ],
        const [],
        startedAt: DateTime(2026, 11),
        now: DateTime(2026, 11, 1, 1),
        units: const {
          'treadmill': ExerciseUnit.cardio,
          'outdoor_run': ExerciseUnit.cardio,
        },
      );
      expect((summary.cardioSecs, summary.cardioMeters), (600, 6000));
      expect(summary.hasCardio, isTrue);
      expect(summary.hasWeightVolume, isFalse);
    });
  });

  group('plan', () {
    test('adding, the target and what is refused', () {
      const edit = EditPlan();
      const plan = WorkoutPlan(
        days: [
          WorkoutDay(
            id: 'd',
            name: LocalizedName(ar: 'يوم', en: 'Day'),
            exercises: [],
          ),
        ],
      );
      final added = edit.addExercise(
        plan,
        'd',
        const LocalizedName(ar: 'حبل', en: 'Ropes'),
        id: 'ex-ropes',
        cardio: true,
      );
      final e = added.days.single.exercises.single;
      expect(
        (e.targetSets, e.targetReps, e.restSeconds, e.targetSecs),
        (1, 1, 60, 1200),
      );
      final changed = edit.setCardioTarget(
        added,
        'd',
        e.id,
        const CardioTarget(meters: 3000),
      );
      expect(changed.days.single.exercises.single.targetMeters, 3000);
      expect(changed.days.single.exercises.single.targetSecs, isNull);
      for (final bad in const [
        CardioTarget(),
        CardioTarget(secs: 0),
        CardioTarget(secs: 36001),
        CardioTarget(meters: 300001),
      ]) {
        expect(
          () => edit.setCardioTarget(added, 'd', e.id, bad),
          throwsA(isA<Object>()),
          reason: '$bad',
        );
      }
      expect(
        () => edit.setTargets(added, 'd', e.id, unit: ExerciseUnit.kg),
        throwsA(isA<Object>()),
      );
      expect(
        edit
            .setTargets(added, 'd', e.id, reps: 9)
            .days
            .single
            .exercises
            .single
            .targetReps,
        1,
      );
      expect(
        () => edit.setRange(added, 'd', e.id, top: 15),
        throwsA(isA<Object>()),
      );
    });

    test('the rules refuse a cardio exercise without a valid target', () {
      expect(validatePlan(cardioPlan), isNull);
      expect(
        validatePlan(
          _plan(treadmill.withCardio(const CardioTarget(secs: 99999))),
        ),
        'bad cardio target',
      );
    });
  });

  group('restoreCardioTargets', () {
    const dropped = Exercise(
      id: 'treadmill',
      name: LocalizedName(ar: 'مشاية', en: 'My treadmill'),
      targetSets: 2,
      restSeconds: 30,
      targetWeight: 10,
    );

    test('gives the unit and targets back, keeping the rest', () {
      final e = restoreCardioTargets(
        _plan(dropped),
        _plan(treadmill),
      ).days.single.exercises.single;
      expect(
        (e.unit, e.targetSecs, e.targetReps),
        (ExerciseUnit.cardio, 1200, 1),
      );
      expect((e.targetSets, e.restSeconds, e.name.en), (2, 30, 'My treadmill'));
      expect(e.targetWeight, isNull);
    });

    test('nothing to restore returns the same plan', () {
      final phone = _plan(dropped);
      expect(identical(restoreCardioTargets(phone, phone), phone), isTrue);
      expect(
        identical(restoreCardioTargets(phone, cardioPlan), phone),
        isTrue,
        reason: 'another day id',
      );
    });
  });

  group('typing', () {
    test('km, metres and time', () {
      expect(CardioEntry.km('5.25').value, 5250);
      expect(CardioEntry.km('٥').value, 5000);
      expect(CardioEntry.meters('2000').value, 2000);
      expect(CardioEntry.time(minutes: '29', seconds: '40').value, 1780);
      expect(CardioEntry.time(minutes: '600').value, 36000);
    });

    test('hostile or wrong input is a problem, never a throw', () {
      for (final bad in [
        '',
        ' ',
        '-1',
        '0',
        '1,000',
        '1e9',
        'NaN',
        "1'; drop table--",
        '<script>',
        '9' * 500,
        '1.234',
      ]) {
        expect(CardioEntry.km(bad).value, isNull, reason: bad);
        expect(CardioEntry.meters(bad).value, isNull, reason: bad);
        expect(CardioEntry.time(minutes: bad).value, isNull, reason: bad);
      }
      expect(CardioEntry.km('1.234').problem, CardioEntryProblem.tooPrecise);
      for (final time in [
        CardioEntry.time(seconds: '60'),
        CardioEntry.time(hours: '1', minutes: '60'),
        CardioEntry.time(minutes: '601'),
        CardioEntry.time(hours: '11'),
        CardioEntry.time(hours: '10', seconds: '1'),
      ]) {
        expect(time.problem, CardioEntryProblem.outOfRange);
      }
    });
  });
}
