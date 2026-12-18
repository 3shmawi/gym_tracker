import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/entities/body_units.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_entry_rules.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_series.dart';

import '../helpers.dart';

void main() {
  group('parse', () {
    double? v(String s) => BodyEntryRules.parse(s).value;
    BodyEntryProblem? p(String s) => BodyEntryRules.parse(s).problem;

    test('plain, Arabic and Eastern Arabic digits and decimal marks', () {
      expect(v(' 82.5 '), 82.5);
      expect(v('82,5'), 82.5);
      expect(v('٨٢٫٥'), 82.5);
      expect(v('۸۲٫۵'), 82.5);
      expect(v('٨٢'), 82);
    });

    test('hostile input is refused with a typed problem', () {
      expect(p(''), BodyEntryProblem.empty);
      expect(p('   '), BodyEntryProblem.empty);
      for (final s in [
        'NaN',
        'Infinity',
        '-Infinity',
        '1e3',
        '1E3',
        '-5',
        '+5',
        '5.',
        '.5',
        '1.2.3',
        '0x10',
        "1'; DROP TABLE body_entries;--",
        '<script>',
        '8 2',
      ]) {
        expect(p(s), BodyEntryProblem.notANumber, reason: s);
      }
      expect(p('12345678'), BodyEntryProblem.tooLong);
      expect(p('1234567.1'), BodyEntryProblem.tooLong);
      expect(v('1234567'), 1234567);
    });
  });

  group('parseMetric', () {
    test('range is checked in metric after conversion', () {
      expect(
        BodyEntryRules.parseMetric(BodyMetric.weight, '19.9').problem,
        BodyEntryProblem.outOfRange,
      );
      expect(BodyEntryRules.parseMetric(BodyMetric.weight, '20').value, 20);
      expect(
        BodyEntryRules.parseMetric(BodyMetric.weight, '401').problem,
        BodyEntryProblem.outOfRange,
      );
      // 44 lb = 19.96 kg: too light; 45 lb = 20.41 kg: fine.
      expect(
        BodyEntryRules.parseMetric(
          BodyMetric.weight,
          '44',
          BodyUnits.imperial,
        ).problem,
        BodyEntryProblem.outOfRange,
      );
      expect(
        BodyEntryRules.parseMetric(
          BodyMetric.weight,
          '45',
          BodyUnits.imperial,
        ).value,
        closeTo(20.412, 1e-9),
      );
      expect(
        BodyEntryRules.parseMetric(
          BodyMetric.waist,
          '30',
          BodyUnits.imperial,
        ).value,
        76.2,
      );
    });

    test(
      'whole-number metrics refuse decimals and units do not touch them',
      () {
        expect(
          BodyEntryRules.parseMetric(BodyMetric.visceralFat, '7.5').problem,
          BodyEntryProblem.notWhole,
        );
        expect(
          BodyEntryRules.parseMetric(
            BodyMetric.visceralFat,
            '7',
            BodyUnits.imperial,
          ).value,
          7,
        );
        expect(
          BodyEntryRules.parseMetric(BodyMetric.inbodyScore, '0').value,
          0,
        );
        expect(
          BodyEntryRules.parseMetric(BodyMetric.bmr, '499').problem,
          BodyEntryProblem.outOfRange,
        );
        expect(
          BodyEntryRules.parseMetric(BodyMetric.bodyFat, '1.9').problem,
          BodyEntryProblem.outOfRange,
        );
      },
    );
  });

  group('check', () {
    final now = DateTime.utc(2026, 12, 18);
    BodyEntryProblem? check({
      Map<BodyMetric, double>? values,
      DateTime? at,
      String? note,
    }) => BodyEntryRules.check(
      values: values ?? {BodyMetric.weight: 80},
      measuredAt: at ?? now,
      now: now,
      note: note,
    );

    test('needs a metric in range', () {
      expect(check(values: {}), BodyEntryProblem.noMetric);
      expect(
        check(values: {BodyMetric.weight: double.nan}),
        BodyEntryProblem.outOfRange,
      );
      expect(
        check(values: {BodyMetric.weight: double.infinity}),
        BodyEntryProblem.outOfRange,
      );
      expect(
        check(values: {BodyMetric.visceralFat: 5.5}),
        BodyEntryProblem.outOfRange,
      );
      expect(check(), isNull);
    });

    test('dates', () {
      expect(
        check(at: DateTime.utc(2014, 12, 31)),
        BodyEntryProblem.dateTooEarly,
      );
      expect(check(at: DateTime.utc(2015)), isNull);
      expect(check(at: now.add(const Duration(hours: 23))), isNull);
      expect(
        check(at: now.add(const Duration(days: 1, minutes: 1))),
        BodyEntryProblem.dateInFuture,
      );
    });

    test('note: 1–200 code points, no control characters', () {
      expect(check(note: 'a' * 200), isNull);
      expect(check(note: 'a' * 201), BodyEntryProblem.noteTooLong);
      expect(check(note: '😀' * 200), isNull, reason: 'code points');
      expect(check(note: 'a\nb'), BodyEntryProblem.noteInvalid);
      expect(check(note: 'a\u0000b'), BodyEntryProblem.noteInvalid);
      expect(check(note: 'a\u007Fb'), BodyEntryProblem.noteInvalid);
      expect(check(note: "x'; DROP TABLE a;--"), isNull);
      expect(BodyEntryRules.cleanNote('  hi '), 'hi');
      expect(BodyEntryRules.cleanNote('   '), isNull);
    });
  });

  group('units', () {
    test('180 lb round-trips through 81.647 kg', () {
      const u = BodyUnits.imperial;
      final kg = u.fromInput(BodyMetric.weight, 180);
      expect(kg, 81.647);
      expect(u.toDisplay(BodyMetric.weight, kg), 180);
      expect(BodyUnits.metric.toDisplay(BodyMetric.weight, 81.647), 81.6);
    });

    test('lengths and passthroughs', () {
      const u = BodyUnits.imperial;
      expect(u.fromInput(BodyMetric.waist, 32), 81.3);
      expect(u.toDisplay(BodyMetric.waist, 81.3), 32);
      expect(u.fromInput(BodyMetric.bodyFat, 18.5), 18.5);
      expect(u.toDisplay(BodyMetric.bmr, 1800), 1800);
      expect(u.unitOf(BodyMetric.weight), 'lb');
      expect(u.unitOf(BodyMetric.neck), 'in');
      expect(u.unitOf(BodyMetric.bodyFat), '%');
      expect(BodyUnits.metric.unitOf(BodyMetric.weight), 'kg');
    });

    test('many pounds and inches survive a round trip', () {
      const u = BodyUnits.imperial;
      for (var lb = 50.0; lb <= 800; lb += 0.5) {
        final kg = u.fromInput(BodyMetric.weight, lb);
        expect(u.toDisplay(BodyMetric.weight, kg), lb, reason: '$lb');
      }
      for (var inch = 5.0; inch <= 100; inch += 0.5) {
        final cm = u.fromInput(BodyMetric.chest, inch);
        expect(u.toDisplay(BodyMetric.chest, cm), inch, reason: '$inch');
      }
    });
  });

  test('metric table matches the server columns and ranges', () {
    expect(
      [for (final m in BodyMetric.values) m.column],
      [
        'weight_kg',
        'body_fat_pct',
        'muscle_kg',
        'waist_cm',
        'chest_cm',
        'hips_cm',
        'arm_cm',
        'thigh_cm',
        'neck_cm',
        'body_water_kg',
        'visceral_fat',
        'bmr_kcal',
        'inbody_score',
      ],
    );
    expect(BodyMetric.weight.min, 20);
    expect(BodyMetric.inbodyScore.max, 100);
    expect(BodyMetric.fromColumn('waist_cm'), BodyMetric.waist);
    expect(BodyMetric.fromColumn('x'), isNull);
  });

  test('entry toString shows no values or note; equality', () {
    final e = entry(1, note: 'secret note');
    expect(e.toString(), isNot(contains('81.5')));
    expect(e.toString(), isNot(contains('secret')));
    expect(e, entry(1, note: 'secret note'));
    expect(e == entry(1, weight: 82), isFalse);
    expect(e.hashCode, entry(1, note: 'secret note').hashCode);
    expect(e.source, BodySource.self);
  });

  group('BodySeries', () {
    final now = DateTime.utc(2026, 12, 18);
    test('range, order, first/last/change, live entries only', () {
      final list = [
        entry(1, weight: 90, at: now.subtract(const Duration(days: 200))),
        entry(2, weight: 85, at: now.subtract(const Duration(days: 20))),
        entry(3, weight: 83, at: now.subtract(const Duration(days: 5))),
        entry(4, values: {BodyMetric.bodyFat: 20}),
        BodyEntry(
          id: uuid(9),
          measuredAt: now,
          values: const {},
          createdAt: now,
          updatedAt: now,
          deleted: true,
        ),
      ];
      final month = BodySeries.of(
        list,
        BodyMetric.weight,
        BodyRange.month,
        now,
      );
      expect([for (final p in month.points) p.value], [85, 83]);
      expect(month.change, -2);
      expect(month.first!.value, 85);
      expect(month.last!.value, 83);
      expect(
        BodySeries.of(list, BodyMetric.weight, BodyRange.year, now).points,
        hasLength(3),
      );
      expect(
        BodySeries.of(list, BodyMetric.weight, BodyRange.all, now).change,
        -7,
      );
      final one = BodySeries.of(
        list,
        BodyMetric.bodyFat,
        BodyRange.all,
        DateTime.utc(2027),
      );
      expect(one.points, hasLength(1));
      expect(one.change, isNull);
      expect(
        BodySeries.of(list, BodyMetric.neck, BodyRange.all, now).first,
        isNull,
      );
    });
  });
}
