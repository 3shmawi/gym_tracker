import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_targets.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_targets_controller.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_targets_view.dart';

import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';
import 'samples.dart';

NutritionTargetsView view({
  NutritionTargetsData data = const NutritionTargetsData(),
  AsyncValue<NutritionTargetsData>? state,
  Future<AppFailure?> Function(NutritionTargets)? onSave,
  VoidCallback? onRetry,
}) => NutritionTargetsView(
  state: state ?? AsyncData(data),
  onRetry: onRetry ?? () {},
  onSave: onSave ?? (_) async => null,
);

void main() {
  Future<void> type(WidgetTester tester, String field, String text) async {
    final finder = find.byKey(Key('nutrition_field_$field'));
    await tester.scrollUntilVisible(
      finder,
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(finder, text);
    await tester.pump();
  }

  Future<void> tapKey(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) =>
      tapKey(tester, find.byKey(const Key('nutrition_save')));

  testWidgets('typed numbers add up and save; Arabic digits too', (
    tester,
  ) async {
    NutritionTargets? saved;
    await tester.pumpApp(
      view(
        onSave: (t) async {
          saved = t;
          return null;
        },
      ),
    );
    await type(tester, 'protein', '١٦٠');
    await type(tester, 'carbs', '220');
    await type(tester, 'fat', '65');
    await type(tester, 'water', '2٫5');
    expect(find.textContaining('2,110'), findsOneWidget);
    await save(tester);
    expect(find.text(l10nEn.nutritionErrAdult), findsOneWidget);
    expect(saved, isNull);
    await tapKey(tester, find.text(l10nEn.nutritionAdult));
    await save(tester);
    expect(
      saved,
      const NutritionTargets(protein: 160, carbs: 220, fat: 65, waterMl: 2500),
    );
  });

  testWidgets('the keys step each field and water empties at zero', (
    tester,
  ) async {
    NutritionTargets? saved;
    await tester.pumpApp(
      view(
        data: const NutritionTargetsData(targets: sampleTargets, adult: true),
        onSave: (t) async {
          saved = t;
          return null;
        },
      ),
    );
    Future<void> key(String label) =>
        tapKey(tester, find.bySemanticsLabel(label).first);
    final semantics = tester.ensureSemantics();
    await key(l10nEn.nutritionMore(l10nEn.nutritionProtein));
    await key(l10nEn.nutritionLess(l10nEn.nutritionCarbs));
    await key(l10nEn.nutritionMore(l10nEn.nutritionFat));
    for (var i = 0; i < 12; i++) {
      await key(l10nEn.nutritionLess(l10nEn.nutritionWater));
    }
    await save(tester);
    expect(saved, const NutritionTargets(protein: 165, carbs: 215, fat: 66));
    semantics.dispose();
  });

  for (final (name, fields, message) in [
    ('letters', {'protein': 'abc'}, l10nEn.nutritionErrProtein),
    ('a fraction of a gram', {'carbs': '1.5'}, l10nEn.nutritionErrCarbs),
    ('a huge number', {'fat': '999999999'}, l10nEn.nutritionErrFat),
    ('negative', {'protein': '-5'}, l10nEn.nutritionErrProtein),
    ('huge water', {'water': '1e999'}, l10nEn.nutritionErrWater),
    ('injection', {'water': "1';--"}, l10nEn.nutritionErrWater),
    (
      'too little',
      {'protein': '10', 'carbs': '0', 'fat': '0'},
      l10nEn.nutritionErrLow,
    ),
    (
      'too much',
      {'protein': '1000', 'carbs': '1000', 'fat': '400'},
      l10nEn.nutritionErrHigh,
    ),
  ]) {
    testWidgets('$name is refused', (tester) async {
      var saves = 0;
      await tester.pumpApp(
        view(
          data: const NutritionTargetsData(targets: sampleTargets, adult: true),
          onSave: (_) async {
            saves++;
            return null;
          },
        ),
      );
      for (final MapEntry(:key, :value) in fields.entries) {
        await type(tester, key, value);
      }
      await save(tester);
      await tester.scrollUntilVisible(
        find.text(message),
        message == l10nEn.nutritionErrLow || message == l10nEn.nutritionErrHigh
            ? 100
            : -100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(message), findsOneWidget);
      expect(saves, 0);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a save that fails says why', (tester) async {
    await tester.pumpApp(
      view(
        data: const NutritionTargetsData(targets: sampleTargets, adult: true),
        onSave: (_) async => const NetworkFailure(),
      ),
    );
    await save(tester);
    expect(find.text(l10nEn.errorNetwork), findsOneWidget);
  });

  testWidgets('an error can be retried', (tester) async {
    var retries = 0;
    await tester.pumpApp(
      view(
        state: const AsyncError(
          NutritionUnavailableFailure(),
          StackTrace.empty,
        ),
        onRetry: () => retries++,
      ),
    );
    await tester.tap(find.text(l10nEn.retry));
    expect(retries, 1);
  });

  screensUiTests({
    'nutrition_targets': () => view(
      data: const NutritionTargetsData(targets: sampleTargets, adult: true),
    ),
    'nutrition_targets_empty': view,
    'nutrition_targets_error': () => view(
      state: const AsyncError(NutritionUnavailableFailure(), StackTrace.empty),
    ),
  });
}
