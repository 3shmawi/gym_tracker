import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_meal.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_plan.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_controller.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_view.dart';
import 'package:gym_tracker/features/nutrition/presentation/widgets/nutrition_meals.dart';

import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';
import '../../workout/presentation/plan_samples.dart' show SheetHost;
import 'samples.dart';

NutritionView view(
  NutritionData data, {
  ValueChanged<String>? onTick,
  ValueChanged<String>? onOptions,
  VoidCallback? onNotFollowed,
}) => NutritionView(
  state: AsyncData(data),
  onRetry: () {},
  onSelectDay: (_) {},
  onAnswer: (_) {},
  onWater: (_) {},
  onGotIt: () {},
  onSetTargets: () {},
  onOptions: () {},
  onTickMeal: onTick ?? (_) {},
  onMealOptions: onOptions ?? (_) {},
  onNotFollowed: onNotFollowed ?? () {},
);

NutritionData meals({
  String selected = '2026-12-20',
  bool hide = false,
  Map<String, NutritionDay>? byDay,
  NutritionPlan plan = mealPlanSample,
}) => nutritionData(
  plan: plan,
  selected: selected,
  hide: hide,
  byDay: byDay ?? {...sampleWeek, '2026-12-20': mealDay()},
);

const longName = 'A very long meal name that goes on and on, twice over';
final String hostileFoods =
    '<a href="https://evil.example">x</a> javascript:alert(1) '
            "'; DROP TABLE x;-- "
        .padRight(300, 'ا');

/// 8 meals, the second with 6 options.
final fullPlan = NutritionPlan(
  membershipId: 'cm1',
  targets: sampleTargets,
  version: 2,
  seenVersion: 2,
  meals: [
    for (var m = 0; m < 8; m++)
      NutritionMeal(
        id: 'm$m',
        name: m.isEven ? longName : 'وجبة Lunch 2 بعد التمرين',
        options: [
          for (var o = 0; o < (m == 1 ? 6 : 1); o++)
            NutritionOption(
              id: 'o$o',
              name: '$longName $o',
              foods: hostileFoods,
              macros: sampleMacros,
            ),
        ],
      ),
  ],
);

Widget sheet({
  NutritionMeal? meal,
  String selected = 'o1',
  bool hide = false,
  ValueChanged<String?>? onPicked,
}) => SheetHost(
  background: const Scaffold(),
  open: (context) => unawaited(
    showAppSheet<String>(
      context: context,
      builder: (_) => NutritionOptionSheet(
        meal: meal ?? sampleMeals[1],
        selected: selected,
        coach: 'Coach Omar',
        hideCalories: hide,
      ),
    ).then((v) => onPicked?.call(v)),
  ),
);

/// Every number of a target, a meal or an option.
void expectNoNumbers(WidgetTester tester) {
  for (final text in tester.widgetList<Text>(find.byType(Text))) {
    final value = text.data ?? text.textSpan?.toPlainText() ?? '';
    for (final number in [
      'kcal',
      '2,110',
      '160',
      '220',
      '65',
      '720',
      '480',
      '55 g',
      '72 g',
      '23 g',
    ]) {
      expect(value, isNot(contains(number)), reason: value);
    }
  }
}

void main() {
  testWidgets('meals instead of the question: tick, options, not followed', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final ticks = <String>[];
    final options = <String>[];
    var not = 0;
    await tester.pumpApp(
      view(
        meals(),
        onTick: ticks.add,
        onOptions: options.add,
        onNotFollowed: () => not++,
      ),
    );
    expect(find.text(l10nEn.nutritionHowToday), findsNothing);
    Future<void> reach(Finder finder) async {
      await tester.scrollUntilVisible(
        finder,
        100,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
    }

    final list = find.byType(ListView);
    await tester.drag(list, const Offset(0, -250));
    await tester.pumpAndSettle();
    expect(find.text(l10nEn.nutritionMealsToday(2, 4)), findsOneWidget);
    expect(
      find.bySemanticsLabel(l10nEn.nutritionMealTicked('\u2068Lunch\u2069')),
      findsOneWidget,
    );
    await tester.ensureVisible(
      find.byKey(const Key('nutrition_meal_options_m2')),
    );
    await tester.pumpAndSettle();
    expect(find.text(l10nEn.nutritionOtherOptions(2)), findsOneWidget);
    await tester.tap(find.byKey(const Key('nutrition_meal_options_m2')));
    await tester.ensureVisible(find.byKey(const Key('nutrition_meal_tick_m2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('nutrition_meal_tick_m2')));
    await tester.drag(list, const Offset(0, -500));
    await tester.pumpAndSettle();
    await reach(find.byKey(const Key('nutrition_not_followed')));
    expect(find.text(l10nEn.nutritionNotFollowedToday), findsOneWidget);
    await tester.tap(find.byKey(const Key('nutrition_not_followed')));
    expect(ticks, ['m2']);
    expect(options, ['m2']);
    expect(not, 1);
    semantics.dispose();
  });

  testWidgets('another day names it', (tester) async {
    await tester.pumpApp(view(meals(selected: '2026-12-17')));
    await tester.scrollUntilVisible(
      find.text(l10nEn.nutritionMealsDay('Thursday', 0, 4)),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.scrollUntilVisible(
      find.text(l10nEn.nutritionNotFollowedDay),
      100,
      scrollable: find.byType(Scrollable).first,
    );
  });

  testWidgets('hide calories: foods stay, no number of a meal', (tester) async {
    await tester.pumpApp(view(meals(hide: true)));
    expectNoNumbers(tester);
    await tester.drag(find.byType(ListView), const Offset(0, -350));
    await tester.pumpAndSettle();
    expect(
      find.text('Grilled chicken 180 g, rice 200 g, salad'),
      findsOneWidget,
    );
    expectNoNumbers(tester);
    await tester.pumpApp(const SizedBox());
    await tester.pumpApp(sheet(hide: true));
    await tester.pumpAndSettle();
    expectNoNumbers(tester);
    expect(find.text('Koshary 350 g, 2 boiled eggs, salad'), findsOneWidget);
  });

  testWidgets('8 long meals and hostile text stay plain text', (tester) async {
    tester.view
      ..physicalSize = const Size(960, 1704)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpApp(view(meals(plan: fullPlan, byDay: {})));
    for (var i = 0; i < 12; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('the sheet: pick one of 6, then tick', (tester) async {
    String? picked;
    await tester.pumpApp(
      sheet(
        meal: fullPlan.meals[1],
        selected: 'o0',
        onPicked: (v) => picked = v,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byKey(const Key('nutrition_option_o5')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('nutrition_option_o5')));
    await tester.ensureVisible(find.byKey(const Key('nutrition_option_tick')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('nutrition_option_tick')));
    await tester.pumpAndSettle();
    expect(picked, 'o5');
  });

  screensUiTests({
    'nutrition_meals': () => view(meals()),
    'nutrition_meals_hide_calories': () => view(meals(hide: true)),
    'nutrition_meals_full': () => view(meals(plan: fullPlan, byDay: {})),
    'nutrition_option_sheet': sheet,
    'nutrition_option_sheet_full': () =>
        sheet(meal: fullPlan.meals[1], selected: 'o0'),
  });
}
