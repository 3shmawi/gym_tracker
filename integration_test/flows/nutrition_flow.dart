import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_page.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_targets_page.dart';

import '../helpers/demo.dart';

/// Training alone: the home card, own targets, "Followed it" and a glass of
/// water. The caller turns the `nutrition` flag on and picked a plan.
Future<void> nutritionFlow(WidgetTester tester) async {
  Future<void> tap(Key key) async {
    await tester.ensureVisible(find.byKey(key));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(key));
    await tester.pumpAndSettle();
    await beat(tester);
  }

  const card = Key('home_nutrition_card');
  await tester.scrollUntilVisible(
    find.byKey(card),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await beat(tester, 800);
  await tap(card);
  expect(find.byType(NutritionPage), findsOneWidget);
  await tap(const Key('nutrition_set_targets'));
  expect(find.byType(NutritionTargetsPage), findsOneWidget);
  for (final (field, text) in [
    ('protein', '160'),
    ('carbs', '220'),
    ('fat', '65'),
    ('water', '3'),
  ]) {
    final finder = find.byKey(Key('nutrition_field_$field'));
    await tester.ensureVisible(finder);
    await tester.enterText(finder, text);
    await tester.pumpAndSettle();
    await beat(tester);
  }
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  await tap(const Key('nutrition_adult'));
  await tap(const Key('nutrition_save'));
  expect(find.byType(NutritionPage), findsOneWidget);
  await tap(const Key('nutrition_answer_followed'));
  await tap(const Key('nutrition_water_add'));
  await tap(const Key('nutrition_water_add'));
  expect(find.textContaining('0.5'), findsOneWidget);
  await beat(tester, 1500);
}
