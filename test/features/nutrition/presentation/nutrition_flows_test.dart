import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/router/app_router.dart';
import 'package:gym_tracker/core/ui/app_toast.dart';
import 'package:gym_tracker/features/backup/domain/entities/backup_status.dart';
import 'package:gym_tracker/features/backup/presentation/backup_sync.dart';
import 'package:gym_tracker/features/gym/domain/entities/coaching.dart';
import 'package:gym_tracker/features/gym/domain/entities/workspace.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_plan.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_page.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_targets_page.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_page.dart';

import '../../../helpers/gym_app.dart';
import '../../../helpers/gym_fakes.dart';
import '../../../helpers/memory_nutrition.dart';
import '../../../helpers/pump_app.dart';
import 'samples.dart';

class _BackedUp extends BackupStatusController {
  @override
  BackupStatus build() => const BackupStatus(state: BackupState.upToDate);
}

/// Nutrition in the whole app: the flag, the home card, the routes, sharing
/// and signing out.
void main() {
  late NutritionFakes fakes;

  setUp(() {
    fakes = NutritionFakes();
    Dependencies.flagCache = InMemoryFlagCache();
    FakeNutritionSync.nudges = 0;
  });
  tearDown(FeatureFlags.overrides.clear);

  const card = Key('home_nutrition_card');

  Future<void> tap(WidgetTester tester, Key key) async {
    await tester.ensureVisible(find.byKey(key));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(key));
    await tester.pumpAndSettle();
  }

  Future<void> toHomeCard(WidgetTester tester) => tester.scrollUntilVisible(
    find.byKey(card),
    200,
    scrollable: find.byType(Scrollable).first,
  );

  GymApp coachApp() {
    final app = GymApp(session: emailSession);
    app.local
      ..memberships = [coachMember()]
      ..workspace = const GymWorkspace('cm1');
    app.gyms
      ..membershipsResult = Success([coachMember()])
      ..coachingResult = const Success(CoachingInfo());
    return app;
  }

  testWidgets('flag off (the default): no card, no switch, links go home', (
    tester,
  ) async {
    FeatureFlags.overrides[Flags.onlineCoaching] = true;
    fakes.repo.plans['cm1'] = coachPlanSample;
    final app = coachApp();
    await app.pump(tester, overrides: fakes.overrides());
    await tester.drag(find.byType(ListView).first, const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(find.byKey(card), findsNothing);
    for (final path in ['/nutrition', '/nutrition/targets']) {
      appRouter.go(path);
      await tester.pumpAndSettle();
      expect(find.byType(NextWorkoutPage), findsOneWidget, reason: path);
    }
    appRouter.go('/profile');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('coach_nutrition_share_switch')), findsNothing);
  });

  testWidgets('alone: set targets from the home card, then log', (
    tester,
  ) async {
    FeatureFlags.overrides[Flags.nutrition] = true;
    final app = GymApp();
    await app.pump(tester, overrides: fakes.overrides());
    await toHomeCard(tester);
    expect(find.text(l10nEn.nutritionSetTitle), findsOneWidget);
    await tap(tester, card);
    expect(find.byType(NutritionPage), findsOneWidget);
    await tap(tester, const Key('nutrition_set_targets'));
    expect(find.byType(NutritionTargetsPage), findsOneWidget);
    for (final (field, text) in [
      ('protein', '160'),
      ('carbs', '220'),
      ('fat', '65'),
    ]) {
      final finder = find.byKey(Key('nutrition_field_$field'));
      await tester.ensureVisible(finder);
      await tester.enterText(finder, text);
    }
    await tester.ensureVisible(find.text(l10nEn.nutritionAdult));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10nEn.nutritionAdult));
    await tap(tester, const Key('nutrition_save'));
    expect(find.byType(NutritionPage), findsOneWidget);
    expect(find.text(l10nEn.nutritionSaved), findsOneWidget);
    AppToast.dismiss();
    expect(fakes.repo.adult, isTrue);
    expect(fakes.repo.plans['']!.targets.protein, 160);
    await tap(tester, const Key('nutrition_answer_followed'));
    await tap(tester, const Key('nutrition_water_add'));
    // Nobody to share with alone.
    expect(find.byKey(const Key('nutrition_share_yes')), findsNothing);
    final day = fakes.repo.stored.values.single;
    expect((day.answer, day.waterMl), (NutritionAnswer.followed, 250));
    await tap(tester, const Key('nutrition_options'));
    await tap(tester, const Key('nutrition_change_targets'));
    expect(find.byType(NutritionTargetsPage), findsOneWidget);
    appRouter.go('/');
    await tester.pumpAndSettle();
    await toHomeCard(tester);
    expect(
      find.text(
        l10nEn.nutritionHomeWater(l10nEn.nutritionFollowed, '\u20660.25\u2069'),
      ),
      findsOneWidget,
    );
  });

  testWidgets("coach's client: asked once, yes shares; targets are the "
      "coach's", (tester) async {
    FeatureFlags.overrides[Flags.nutrition] = true;
    fakes.repo.plans['cm1'] = coachPlanSample;
    final app = coachApp();
    await app.pump(tester, overrides: fakes.overrides());
    await toHomeCard(tester);
    await tap(tester, card);
    await tap(tester, const Key('nutrition_answer_partly'));
    expect(find.byKey(const Key('nutrition_share_yes')), findsOneWidget);
    await tap(tester, const Key('nutrition_share_yes'));
    expect(fakes.remote.shareCalls.single.$2, isTrue);
    expect(fakes.repo.asked, {'cm1'});
    // The answer, then the share.
    expect(FakeNutritionSync.nudges, 2);
    await tap(tester, const Key('nutrition_options'));
    expect(find.byKey(const Key('nutrition_change_targets')), findsNothing);
    await tap(tester, const Key('nutrition_options_done'));
    appRouter.go('/nutrition/targets');
    await tester.pumpAndSettle();
    expect(find.byType(NutritionPage), findsOneWidget);
    expect(find.byType(NutritionTargetsPage), findsNothing);
  });

  testWidgets('swiped away, it is not asked again in this run', (tester) async {
    FeatureFlags.overrides[Flags.nutrition] = true;
    fakes.repo.plans['cm1'] = coachPlanSample;
    final app = coachApp();
    await app.pump(tester, overrides: fakes.overrides(), at: '/nutrition');
    await tap(tester, const Key('nutrition_water_add'));
    expect(find.byKey(const Key('nutrition_share_yes')), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tap(tester, const Key('nutrition_water_add'));
    expect(find.byKey(const Key('nutrition_share_yes')), findsNothing);
    expect(fakes.repo.asked, isEmpty);
    expect(fakes.remote.shareCalls, isEmpty);
  });

  testWidgets('the card forgets yesterday when the app comes back', (
    tester,
  ) async {
    FeatureFlags.overrides[Flags.nutrition] = true;
    var now = DateTime(2026, 12, 20, 22);
    fakes.repo.plans[''] = const NutritionPlan(
      targets: sampleTargets,
      version: 0,
    );
    await fakes.repo.saveDay(
      NutritionDay(
        day: '2026-12-20',
        answer: NutritionAnswer.followed,
        updatedAt: now.toUtc(),
      ),
    );
    final app = GymApp();
    await app.pump(
      tester,
      overrides: [
        ...fakes.overrides(),
        clockProvider.overrideWithValue(() => now),
      ],
    );
    await toHomeCard(tester);
    expect(find.text(l10nEn.nutritionFollowed), findsOneWidget);
    now = DateTime(2026, 12, 21, 7);
    [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);
    await tester.pumpAndSettle();
    await toHomeCard(tester);
    expect(find.text(l10nEn.nutritionHowToday), findsOneWidget);
  });

  testWidgets("a coach's client without a plan has no card", (tester) async {
    FeatureFlags.overrides[Flags.nutrition] = true;
    final app = coachApp();
    await app.pump(tester, overrides: fakes.overrides());
    await tester.drag(find.byType(ListView).first, const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(find.byKey(card), findsNothing);
  });

  testWidgets("a gym's space has no card", (tester) async {
    FeatureFlags.overrides[Flags.nutrition] = true;
    fakes.repo.plans[''] = const NutritionPlan(
      targets: sampleTargets,
      version: 0,
    );
    final app = GymApp(session: emailSession);
    app.local
      ..memberships = [member()]
      ..workspace = const GymWorkspace('m1');
    app.gyms.membershipsResult = Success([member()]);
    await app.pump(tester, overrides: fakes.overrides());
    await tester.drag(find.byType(ListView).first, const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(find.byKey(card), findsNothing);
  });

  testWidgets('the Profile switch shares and stops; a failure says why', (
    tester,
  ) async {
    FeatureFlags.overrides[Flags.nutrition] = true;
    FeatureFlags.overrides[Flags.onlineCoaching] = true;
    final app = coachApp();
    await app.pump(tester, overrides: fakes.overrides(), at: '/profile');
    const row = Key('coach_nutrition_share_switch');
    final toggle = find.descendant(
      of: find.byKey(row),
      matching: find.byType(Switch),
    );
    await tap(tester, row);
    expect(tester.widget<Switch>(toggle).value, isTrue);
    await tap(tester, row);
    expect(tester.widget<Switch>(toggle).value, isFalse);
    expect(fakes.remote.shareCalls.map((c) => c.$2), [true, false]);
    fakes.remote.failWith = const NetworkFailure();
    await tap(tester, row);
    expect(find.text(l10nEn.errorNetwork), findsOneWidget);
    expect(tester.widget<Switch>(toggle).value, isFalse);
    AppToast.dismiss();
  });

  for (final unsent in [false, true]) {
    testWidgets('sign out offers "remove" unless nutrition waits: $unsent', (
      tester,
    ) async {
      fakes.queue.unsent = unsent;
      final app = GymApp(session: emailSession);
      await app.pump(
        tester,
        overrides: [
          ...fakes.overrides(),
          backupStatusProvider.overrideWith(_BackedUp.new),
        ],
        at: '/profile',
      );
      await tap(tester, const Key('profile_sign_out'));
      expect(find.byKey(const Key('sign_out_stay')), findsOneWidget);
      expect(
        find.byKey(const Key('sign_out_remove')),
        unsent ? findsNothing : findsOneWidget,
      );
    });
  }
}
