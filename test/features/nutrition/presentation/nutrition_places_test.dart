import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/gym/domain/entities/coaching.dart';
import 'package:gym_tracker/features/gym/presentation/widgets/coach_profile_cards.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_home.dart';
import 'package:gym_tracker/features/nutrition/presentation/widgets/nutrition_home_card.dart';
import 'package:gym_tracker/features/nutrition/presentation/widgets/nutrition_share_row.dart';
import 'package:gym_tracker/features/nutrition/presentation/widgets/nutrition_sheets.dart';
import 'package:gym_tracker/features/workout/data/datasources/plan_templates.dart';
import 'package:gym_tracker/features/workout/domain/usecases/get_next_workout.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_view.dart';

import '../../../helpers/gym_fakes.dart';
import '../../../helpers/memory_nutrition.dart';
import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';
import '../../workout/presentation/plan_samples.dart' show SheetHost;

/// The sheets, the home card and the switch on the coach's card.
void main() {
  Widget shareSheet({
    Future<AppFailure?> Function()? onYes,
    VoidCallback? onKeep,
    String coach = 'Coach Omar',
  }) => SheetHost(
    background: const Scaffold(),
    open: (context) => unawaited(
      showAppSheet<void>(
        context: context,
        builder: (_) => NutritionShareSheet(
          coach: coach,
          onYes: onYes ?? () async => null,
          onKeep: onKeep ?? () {},
        ),
      ),
    ),
  );

  Widget optionsSheet({
    bool hide = false,
    bool canChange = true,
    Future<bool> Function({required bool value})? onHide,
  }) => SheetHost(
    background: const Scaffold(),
    open: (context) => unawaited(
      showAppSheet<void>(
        context: context,
        builder: (_) => NutritionOptionsSheet(
          hideCalories: hide,
          canChangeTargets: canChange,
          onHideCalories: onHide ?? ({required value}) async => true,
        ),
      ),
    ),
  );

  Widget home(NutritionHome? nutrition) => NextWorkoutView(
    state: AsyncData(
      const GetNextWorkout()(
        PlanTemplates.fiveDaySplit,
        const [],
        now: DateTime(2026, 12, 20, 9),
        workspace: null,
      ),
    ),
    onRetry: () {},
    onUseTemplate: () {},
    onOpenSettings: () {},
    onChooseDay: (_) {},
    onStart: () {},
    now: () => DateTime(2026, 12, 20, 9),
    onOpenPlan: () {},
    onBuildPlan: () {},
    onEditDay: (_) {},
    onOpenAccount: () {},
    nutritionCard: nutrition == null
        ? null
        : NutritionHomeCard(home: nutrition, onTap: () {}),
  );

  /// The card alone, as it looks on the home screen.
  Widget card(NutritionHome nutrition) => Scaffold(
    body: ListView(
      padding: const EdgeInsetsDirectional.all(16),
      children: [NutritionHomeCard(home: nutrition, onTap: () {})],
    ),
  );

  Widget coachCard() => ProviderScope(
    overrides: NutritionFakes().overrides(),
    child: Scaffold(
      body: ListView(
        padding: const EdgeInsetsDirectional.all(16),
        children: [
          CoachCard(
            coach: coachMember(),
            coaching: const AsyncData(CoachingInfo()),
            onSharing: (_) {},
            onLeave: () {},
            onRetry: () {},
            nutritionShare: const NutritionShareRow(membershipId: 'cm1'),
          ),
        ],
      ),
    ),
  );

  const logged = NutritionHome(
    hasTargets: true,
    answer: NutritionAnswer.followed,
    waterMl: 1500,
  );

  testWidgets('the share question: yes, keep, and a failure stays', (
    tester,
  ) async {
    AppFailure? failure = const NetworkFailure();
    var kept = 0;
    await tester.pumpApp(
      shareSheet(onYes: () async => failure, onKeep: () => kept++),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('nutrition_share_yes')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('nutrition_share_error')), findsOneWidget);
    failure = null;
    await tester.tap(find.byKey(const Key('nutrition_share_yes')));
    await tester.pumpAndSettle();
    expect(find.byType(NutritionShareSheet), findsNothing);
    expect(kept, 0);

    await tester.pumpApp(const SizedBox());
    await tester.pumpApp(shareSheet(onKeep: () => kept++));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('nutrition_share_keep')));
    await tester.pumpAndSettle();
    expect(kept, 1);
  });

  testWidgets('a very long coach name fits the share question', (tester) async {
    await tester.pumpApp(shareSheet(coach: 'Coach ${'Abdelrahman ' * 20}'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('options: a switch that goes back when not saved', (
    tester,
  ) async {
    await tester.pumpApp(
      optionsSheet(onHide: ({required value}) async => false, canChange: false),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('nutrition_change_targets')), findsNothing);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    await tester.tap(find.byKey(const Key('nutrition_options_done')));
    await tester.pumpAndSettle();
    expect(find.byType(NutritionOptionsSheet), findsNothing);
  });

  testWidgets('the home card says today, never a target', (tester) async {
    for (final (nutrition, line) in [
      (logged, '1.5'),
      (const NutritionHome(hasTargets: true), l10nEn.nutritionHowToday),
      (const NutritionHome(hasTargets: true, waterMl: 250), '0.25'),
      (
        const NutritionHome(hasTargets: true, answer: NutritionAnswer.partly),
        l10nEn.nutritionPartly,
      ),
      (const NutritionHome(hasTargets: false), l10nEn.nutritionSetTitle),
    ]) {
      await tester.pumpApp(card(nutrition));
      expect(find.textContaining(line), findsOneWidget, reason: line);
      for (final number in ['2,110', 'kcal', '160']) {
        expect(find.textContaining(number), findsNothing);
      }
    }
  });

  screensUiTests({
    'nutrition_share_sheet': shareSheet,
    'nutrition_options_sheet': optionsSheet,
    'nutrition_home': () => home(logged),
    'nutrition_home_card': () => card(logged),
    'nutrition_home_meals': () => card(
      const NutritionHome(
        hasTargets: true,
        waterMl: 1500,
        mealsDone: 2,
        mealsTotal: 4,
      ),
    ),
    'nutrition_coach_card': coachCard,
  });
}
