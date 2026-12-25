import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/router/app_router.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/core/router/route_up.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_theme.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/settings/data/repositories/shared_prefs_settings_repository.dart';
import 'package:gym_tracker/features/settings/presentation/settings_controller.dart';
import 'package:gym_tracker/features/workout/data/datasources/plan_templates.dart';
import 'package:gym_tracker/features/workout/data/repositories/local_workout_repository.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/pump_app.dart' show l10nEn;

/// No screen leaves the user stuck: a page opened with nothing behind it
/// (a link, a notification, `go`) shows a back button, and Android's back,
/// that leads to its parent, never out of the app.
void main() {
  late String firstDay;
  late String firstExercise;

  Future<void> pumpRouter(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(1125, 2436)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    const plan = PlanTemplates.fiveDaySplit;
    firstDay = plan.days.first.id;
    firstExercise = plan.days.first.exercises.first.id;
    SharedPreferences.setMockInitialValues({
      LocalWorkoutRepository.planKey: jsonEncode(plan.toJson()),
    });
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          workoutRepositoryProvider.overrideWithValue(
            LocalWorkoutRepository(prefs),
          ),
          settingsRepositoryProvider.overrideWithValue(
            SharedPrefsSettingsRepository(prefs),
          ),
        ],
        child: AppUi.testWrap(
          AppScreenScale(
            builder: (context) => MaterialApp.router(
              routerConfig: appRouter,
              theme: AppTheme.light,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
            ),
          ),
        ),
      ),
    );
    appRouter.go(AppRoutes.home);
    await tester.pumpAndSettle();
  }

  final back = find.byTooltip(
    const DefaultMaterialLocalizations().backButtonTooltip,
  );

  String path() => appRouter
      .routerDelegate
      .currentConfiguration
      .matches
      .last
      .matchedLocation;

  Future<void> open(WidgetTester tester, String location) async {
    appRouter.go(location);
    await tester.pumpAndSettle();
  }

  testWidgets('home has no back button', (tester) async {
    await pumpRouter(tester);
    expect(path(), '/');
    expect(back, findsNothing);
  });

  // Pages that open for everyone in a plain test (no flags, no account).
  final pages = <String>[
    AppRoutes.plan,
    AppRoutes.progress,
    AppRoutes.settings,
    AppRoutes.libraryFor('x'),
  ];

  for (final location in pages) {
    testWidgets('$location (nothing behind it): back button goes up', (
      tester,
    ) async {
      await pumpRouter(tester);
      await open(tester, location);
      final here = path();
      expect(here, Uri.parse(location).path, reason: 'not redirected');
      expect(back, findsOneWidget);
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(path(), upOf(here));
    });

    testWidgets('$location (nothing behind it): Android back goes up', (
      tester,
    ) async {
      await pumpRouter(tester);
      await open(tester, location);
      final here = path();
      expect(here, Uri.parse(location).path);
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(path(), upOf(here));
    });
  }

  testWidgets('/workout: its close button goes home', (tester) async {
    await pumpRouter(tester);
    await open(tester, AppRoutes.workout);
    expect(path(), AppRoutes.workout);
    await tester.tap(find.byKey(const Key('workout_close')));
    await tester.pumpAndSettle();
    expect(path(), AppRoutes.home);
  });

  testWidgets('/workout (nothing behind it): Android back goes home', (
    tester,
  ) async {
    await pumpRouter(tester);
    await open(tester, AppRoutes.workout);
    expect(path(), AppRoutes.workout);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(path(), AppRoutes.home);
  });

  testWidgets('nested pages: /plan/<day> and /plan/<day>/<exercise>', (
    tester,
  ) async {
    await pumpRouter(tester);
    await open(tester, AppRoutes.planExercise(firstDay, firstExercise));
    expect(path(), AppRoutes.planExercise(firstDay, firstExercise));
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(path(), AppRoutes.planDay(firstDay));
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(path(), AppRoutes.plan);
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(path(), AppRoutes.home);
    expect(back, findsNothing);
  });

  testWidgets('library not-found: "Back to your plan" keeps the stack', (
    tester,
  ) async {
    await pumpRouter(tester);
    unawaited(appRouter.push<void>(AppRoutes.plan));
    await tester.pumpAndSettle();
    unawaited(appRouter.push<void>(AppRoutes.planDay(firstDay)));
    await tester.pumpAndSettle();
    unawaited(appRouter.push<void>(AppRoutes.libraryFor('nope')));
    await tester.pumpAndSettle();
    expect(find.text(l10nEn.planDayNotFound), findsOneWidget);

    await tester.tap(find.text(l10nEn.planBackToPlan));
    await tester.pumpAndSettle();
    expect(path(), AppRoutes.plan);
    // The plan is the page that was below: it can go back to home.
    expect(back, findsOneWidget);
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(path(), AppRoutes.home);
  });

  testWidgets('library not-found opened first: plan still has a way back', (
    tester,
  ) async {
    await pumpRouter(tester);
    await open(tester, AppRoutes.libraryFor('nope'));
    await tester.tap(find.text(l10nEn.planBackToPlan));
    await tester.pumpAndSettle();
    expect(path(), AppRoutes.plan);
    expect(back, findsOneWidget);
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(path(), AppRoutes.home);
  });

  testWidgets('/profile, /profile/card, /notes, /body: never a dead end', (
    tester,
  ) async {
    await pumpRouter(tester);
    for (final location in [
      AppRoutes.profile,
      AppRoutes.gymCard,
      AppRoutes.notes,
      AppRoutes.body,
      AppRoutes.nutrition,
      AppRoutes.nutritionTargets,
    ]) {
      await open(tester, location);
      // Gated pages redirect (to home or profile): whatever shows, the user
      // is on home or has a way back.
      if (path() != AppRoutes.home) {
        expect(back, findsWidgets, reason: location);
      }
      await open(tester, AppRoutes.home);
    }
  });
}
