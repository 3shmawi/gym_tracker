import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/gym/domain/entities/checkin.dart';
import 'package:gym_tracker/features/nutrition/data/nutrition_json.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_meal.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_week.dart';
import 'package:gym_tracker/features/nutrition/domain/usecases/nutrition_meals.dart';
import 'package:gym_tracker/features/nutrition/domain/usecases/nutrition_week.dart';

Map<String, Object?> option([String id = 'o1']) => {
  'id': id,
  'name': 'Rice',
  'foods': 'Rice 200 g\nSalad',
  'protein_g': 10,
  'carbs_g': 60,
  'fat_g': 3,
};

Map<String, Object?> meal([String id = 'm1']) => {
  'id': id,
  'name': 'Lunch',
  'options': [option()],
};

void main() {
  test('meals: read with their options; calories from the macros', () {
    final meals = parseMeals([
      meal(),
      {
        'id': 'm2',
        'name': 'عشا',
        'options': [
          {'id': 'o1', 'name': 'Tuna'},
        ],
      },
    ]);
    expect(meals.length, 2);
    expect(meals.first.options.single.macros!.kcal, 307);
    expect(meals.first.options.single.macros!.shownKcal, 310);
    expect(meals.last.options.single.macros, isNull);
    expect(meals.last.options.single.foods, isNull);
    expect(meals.first.optionFor('gone').id, 'o1');
  });

  test('one broken meal or option drops them all', () {
    Map<String, Object?> withOption(Map<String, Object?> change) => {
      ...meal(),
      'options': [
        {...option(), ...change},
      ],
    };
    final bad = <Object?>[
      null,
      'meals',
      {'id': 'm1'},
      [1],
      [meal(), meal()],
      [for (var i = 0; i < 9; i++) meal('m$i')],
      [
        {...meal(), 'id': 'M 1'},
      ],
      [
        {...meal(), 'id': 'a' * 17},
      ],
      [
        {...meal(), 'name': ''},
      ],
      [
        {...meal(), 'name': ' Lunch'},
      ],
      [
        {...meal(), 'name': 'Lun\nch'},
      ],
      [
        {...meal(), 'name': 'x' * 61},
      ],
      [
        {...meal(), 'name': 'a\u202Eb'},
      ],
      [
        {...meal(), 'options': <Object?>[]},
      ],
      [
        {
          ...meal(),
          'options': [option(), option()],
        },
      ],
      [
        {
          ...meal(),
          'options': [for (var i = 0; i < 7; i++) option('o$i')],
        },
      ],
      [
        withOption({'foods': 'x' * 301}),
      ],
      [
        withOption({'foods': 7}),
      ],
      [
        withOption({'protein_g': -1}),
      ],
      [
        withOption({'carbs_g': 1001}),
      ],
      [
        withOption({'fat_g': 2.5}),
      ],
      [
        withOption({'fat_g': '3'}),
      ],
      [
        {
          ...meal(),
          'options': [
            {'id': 'o1', 'name': 'Rice', 'protein_g': 3},
          ],
        },
      ],
      [meal(), 'x'],
    ];
    for (final meals in bad) {
      expect(parseMeals(meals), isEmpty, reason: '$meals');
    }
  });

  test('a body with broken meals keeps its targets', () {
    final parsed = parseBody({
      'targets': {'protein_g': 160, 'carbs_g': 210, 'fat_g': 69},
      'meals': [1],
    })!;
    expect(parsed.targets.protein, 160);
    expect(parsed.meals, isEmpty);
  });

  test('the answer from the ticks, as the server derives it', () {
    expect(answerFromTicks(0, 4), isNull);
    expect(answerFromTicks(1, 4), NutritionAnswer.partly);
    expect(answerFromTicks(3, 4), NutritionAnswer.partly);
    expect(answerFromTicks(4, 4), NutritionAnswer.followed);
    expect(answerFromTicks(1, 1), NutritionAnswer.followed);
    final meals = parseMeals([meal(), meal('m2')]);
    expect(ticksInPlan({'m2': 'o1', 'gone': 'o1'}, meals), {'m2': 'o1'});
    expect(ticksInPlan(null, meals), isEmpty);
  });

  test('ticks: both or neither, at most the total', () {
    expect(NutritionMealRules.areTicks(null, null), isTrue);
    expect(NutritionMealRules.areTicks({}, 4), isTrue);
    expect(NutritionMealRules.areTicks({'m1': 'o1'}, 1), isTrue);
    expect(NutritionMealRules.areTicks({}, null), isFalse);
    expect(NutritionMealRules.areTicks(null, 4), isFalse);
    expect(NutritionMealRules.areTicks({}, 0), isFalse);
    expect(NutritionMealRules.areTicks({}, 9), isFalse);
    expect(NutritionMealRules.areTicks({'m1': 'o1', 'm2': 'o1'}, 1), isFalse);
    expect(NutritionMealRules.areTicks({'M': 'o1'}, 2), isFalse);
    expect(NutritionMealRules.areTicks({'m1': "o1';--"}, 2), isFalse);
  });

  group("the check-in's counts", () {
    final due = DateTime(2026, 12, 18);
    NutritionDay day(String date, NutritionAnswer? answer, {int? water}) =>
        NutritionDay(
          membershipId: 'cm1',
          day: date,
          answer: answer,
          waterMl: water,
          updatedAt: DateTime.utc(2026, 12, 18),
        );
    final days = [
      // 8 days before, and the check-in day itself: outside.
      day('2026-12-10', NutritionAnswer.followed),
      day('2026-12-18', NutritionAnswer.followed),
      day('2026-12-11', NutritionAnswer.followed),
      day('2026-12-13', NutritionAnswer.followed),
      day('2026-12-14', NutritionAnswer.partly),
      day('2026-12-15', NutritionAnswer.notFollowed),
      day('2026-12-16', null, water: 500),
    ];

    test('the 7 days before the check-in day', () {
      expect(
        nutritionCheckinWeek(
          due: due,
          since: '2026-11-01',
          days: days,
          hasPlan: true,
        ),
        const NutritionWeekCounts(
          followed: 2,
          partly: 1,
          notFollowed: 1,
          notLogged: 3,
        ),
      );
    });

    test('from the day sharing started', () {
      expect(
        nutritionCheckinWeek(
          due: due,
          since: '2026-12-15',
          days: days,
          hasPlan: true,
        ),
        const NutritionWeekCounts(
          followed: 0,
          partly: 0,
          notFollowed: 1,
          notLogged: 2,
        ),
      );
      expect(
        nutritionCheckinWeek(
          due: due,
          since: '2026-12-18',
          days: days,
          hasPlan: true,
        ),
        isNull,
      );
    });

    test('nothing answered: counted with a plan, no card without one', () {
      final water = [day('2026-12-16', null, water: 500)];
      expect(
        nutritionCheckinWeek(
          due: due,
          since: '2026-11-01',
          days: water,
          hasPlan: true,
        )!.notLogged,
        7,
      );
      expect(
        nutritionCheckinWeek(
          due: due,
          since: '2026-11-01',
          days: water,
          hasPlan: false,
        ),
        isNull,
      );
    });
  });

  test("the server's stored counts are read defensively", () {
    Map<String, Object?> json([Map<String, Object?> change = const {}]) => {
      'v': 1,
      'from': '2026-12-11',
      'followed': 3,
      'partly': 2,
      'not_followed': 1,
      'not_logged': 1,
      ...change,
    };
    expect(
      NutritionWeekCounts.tryFromJson(json()),
      const NutritionWeekCounts(
        followed: 3,
        partly: 2,
        notFollowed: 1,
        notLogged: 1,
      ),
    );
    for (final bad in <Object?>[
      null,
      'x',
      <Object?>[],
      json({'v': 2}),
      json({'followed': null}),
      json({'followed': '3'}),
      json({'followed': -1}),
      json({'followed': 1.5}),
      json({'followed': 8}),
      json({'followed': 4}),
      json({'partly': double.infinity}),
    ]) {
      expect(NutritionWeekCounts.tryFromJson(bad), isNull, reason: '$bad');
    }
    final row = {
      'id': 'c1',
      'week_start': '2026-12-12',
      'submitted_at': '2026-12-18T09:00:00Z',
      'mood': 4,
    };
    expect(Checkin.tryFromJson(row)!.nutrition, isNull);
    expect(
      Checkin.tryFromJson({...row, 'nutrition': json()})!.nutrition!.followed,
      3,
    );
  });
}
