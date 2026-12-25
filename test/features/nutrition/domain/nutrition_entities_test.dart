import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_plan.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_share.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_targets.dart';
import 'package:gym_tracker/features/nutrition/domain/usecases/nutrition_dates.dart';

import '../helpers.dart';

NutritionTargets t({int p = 100, int c = 100, int f = 50, int? w}) =>
    NutritionTargets(protein: p, carbs: c, fat: f, waterMl: w);

void main() {
  test('calories follow from the grams, shown to the nearest 10', () {
    expect(targets.kcal, 4 * 160 + 4 * 210 + 9 * 69);
    expect(targets.shownKcal, 2100);
    expect(t(c: 101).kcal, 1254);
    expect(t(c: 101).shownKcal, 1250);
  });

  test('every limit, both sides', () {
    const ok = <NutritionTargetsProblem?>[null];
    expect([t().problem], ok);
    expect(t(p: -1).problem, NutritionTargetsProblem.protein);
    expect(t(p: 1001).problem, NutritionTargetsProblem.protein);
    expect(t(p: 1000).problem, null);
    expect(t(c: -1).problem, NutritionTargetsProblem.carbs);
    expect(t(c: 1001).problem, NutritionTargetsProblem.carbs);
    expect(t(c: 1000).problem, null);
    expect(t(f: -1).problem, NutritionTargetsProblem.fat);
    expect(t(f: 401).problem, NutritionTargetsProblem.fat);
    expect(t(p: 0, c: 0, f: 400).problem, null);
    expect(t(w: -1).problem, NutritionTargetsProblem.water);
    expect(t(w: 10001).problem, NutritionTargetsProblem.water);
    expect(t(w: 0).problem, null);
    expect(t(w: 10000).problem, null);
    // 1,200 and 6,000 kcal are allowed.
    expect(t(p: 300, c: 0, f: 0).problem, null);
    expect(t(p: 299, c: 0, f: 0).problem, NutritionTargetsProblem.low);
    expect(t(p: 1000, c: 500, f: 0).problem, null);
    expect(t(p: 1000, c: 501, f: 0).problem, NutritionTargetsProblem.high);
  });

  test('an empty day is not logged, whatever else it holds', () {
    expect(day('2026-12-20', answer: null).isEmpty, isTrue);
    expect(day('2026-12-20', answer: null, waterMl: 0).isEmpty, isFalse);
    expect(day('2026-12-20').isEmpty, isFalse);
  });

  test("the answers use the server's words", () {
    expect(
      [for (final a in NutritionAnswer.values) a.wire],
      ['followed', 'partly', 'not_followed'],
    );
    expect(NutritionAnswer.fromWire('partly'), NutritionAnswer.partly);
    expect(NutritionAnswer.fromWire('nope'), isNull);
    expect(NutritionAnswer.fromWire(7), isNull);
  });

  test('equality, and no health values in toString', () {
    expect(day('2026-12-20'), day('2026-12-20'));
    expect(day('2026-12-20').hashCode, day('2026-12-20').hashCode);
    expect(day('2026-12-20'), isNot(day('2026-12-21')));
    expect(t(), t());
    expect(t().hashCode, t().hashCode);
    expect(
      const NutritionShare(membershipId: 'm', since: '2026-12-20'),
      const NutritionShare(membershipId: 'm', since: '2026-12-20'),
    );
    const plan = NutritionPlan(targets: targets, version: 2, seenVersion: 1);
    expect(
      plan,
      const NutritionPlan(targets: targets, version: 2, seenVersion: 1),
    );
    expect(
      '$targets $plan ${day('2026-12-20', waterMl: 750)}',
      isNot(contains('160')),
    );
  });

  test('changed since seen only when seen and newer', () {
    NutritionPlan p(int v, int? seen) =>
        NutritionPlan(targets: targets, version: v, seenVersion: seen);
    expect(p(2, null).changedSinceSeen, isFalse);
    expect(p(2, 2).changedSinceSeen, isFalse);
    expect(p(3, 2).changedSinceSeen, isTrue);
  });

  group('dates', () {
    test("the phone's calendar date", () {
      expect(nutritionDayOf(DateTime(2026, 1, 5, 23, 59)), '2026-01-05');
    });

    test('today and the 6 days before, over months and years', () {
      expect(editableNutritionDays(DateTime(2027, 1, 3, 0, 30)), [
        '2027-01-03',
        '2027-01-02',
        '2027-01-01',
        '2026-12-31',
        '2026-12-30',
        '2026-12-29',
        '2026-12-28',
      ]);
    });

    // Egypt, Europe and the US change their clocks in these weeks; run with
    // TZ=Africa/Cairo to see it on a zone whose midnight is skipped.
    test('a clock change skips and repeats no day', () {
      for (final start in [
        DateTime(2026, 3, 8),
        DateTime(2026, 3, 29),
        DateTime(2026, 4, 24),
        DateTime(2026, 10, 25),
        DateTime(2026, 10, 30),
        DateTime(2026, 11),
      ]) {
        for (var hour = 0; hour < 24; hour++) {
          final now = DateTime(start.year, start.month, start.day + 2, hour);
          final days = editableNutritionDays(now);
          expect(days.toSet(), hasLength(7), reason: '$now');
          expect(days.first, nutritionDayOf(now));
          for (var i = 0; i < 6; i++) {
            expect(
              DateTime.parse('${days[i]}T00:00:00Z')
                  .difference(DateTime.parse('${days[i + 1]}T00:00:00Z'))
                  .inHours,
              24,
            );
          }
        }
      }
    });

    test('only real dates', () {
      expect(isNutritionDay('2028-02-29'), isTrue);
      for (final bad in [
        '2026-02-29',
        '2026-13-01',
        '2026-1-1',
        '2026-01-01T00:00',
        "2026-01-01' OR 1=1",
        '',
      ]) {
        expect(isNutritionDay(bad), isFalse, reason: bad);
      }
    });
  });
}
