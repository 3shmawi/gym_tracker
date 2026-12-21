import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/router/app_router.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_theme.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/settings/data/repositories/shared_prefs_settings_repository.dart';
import 'package:gym_tracker/features/settings/presentation/settings_controller.dart';
import 'package:gym_tracker/features/workout/data/repositories/local_workout_repository.dart';
import 'package:gym_tracker/features/workout/presentation/active_workout_view.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/features/workout/presentation/workout_pill_host.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The leg-day flow from integration_test/app_test.dart, on the real
/// router, controllers and on-phone storage, without a device.
void main() {
  late SharedPreferences prefs;
  var now = DateTime(2026, 11, 2, 18);

  Future<void> pumpApp(WidgetTester tester, {bool withPill = false}) async {
    tester.view
      ..physicalSize = const Size(1125, 2436)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          workoutRepositoryProvider.overrideWithValue(
            LocalWorkoutRepository(prefs),
          ),
          clockProvider.overrideWithValue(() => now),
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
              builder: withPill
                  ? (context, child) =>
                        WorkoutPillHost(child: child ?? const SizedBox.shrink())
                  : null,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime(2026, 11, 2, 18);
    appRouter.go(AppRoutes.home);
  });

  testWidgets('leg day: pick day 3, log, rest, finish, plan advances', (
    tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(find.byKey(const Key('use_template_button')));
    await tester.pumpAndSettle();
    // The ready plans; these flows use the 5-day split.
    await tester.ensureVisible(find.byKey(const Key('template_split_5')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('template_split_5')));
    await tester.pumpAndSettle();
    expect(find.text('Day 1 of 5'), findsOneWidget);

    await tester.tap(find.byKey(const Key('change_day_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('choose_day_2')));
    await tester.pumpAndSettle();
    expect(find.text('Day 3 of 5'), findsOneWidget);
    expect(find.text('Legs'), findsOneWidget);

    await tester.tap(find.text('Start workout'));
    await tester.pumpAndSettle();
    expect(find.byType(ActiveWorkoutView), findsOneWidget);
    expect(find.text('Barbell Back Squat'), findsOneWidget);
    expect(find.text('Set 1 of 3'), findsOneWidget);

    for (var i = 0; i < 4; i++) {
      await tester.tap(find.bySemanticsLabel('Add 5 kg'));
      await tester.pump();
    }
    await tester.tap(find.byKey(const Key('log_set_button')));
    await tester.pumpAndSettle();
    expect(find.text('2:00'), findsOneWidget, reason: 'squat rests 120 s');

    await tester.tap(find.byKey(const Key('rest_add_15')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('2:15'), findsOneWidget);
    await tester.tap(find.byKey(const Key('rest_skip')));
    await tester.pumpAndSettle();

    expect(find.text('Set 2 of 3'), findsOneWidget);
    expect(find.text('Log \u206620 × 12\u2069'), findsOneWidget);
    await tester.tap(find.byKey(const Key('log_set_button')));
    await tester.pumpAndSettle();

    // Leave and come back: the workout is still there.
    await tester.tap(find.byKey(const Key('workout_close')));
    await tester.pumpAndSettle();
    expect(find.text('Day 3 of 5'), findsOneWidget);
    // Home says what its button does now, and has no floating pill.
    expect(find.text('Start workout'), findsNothing);
    expect(find.byKey(const Key('workout_pill')), findsNothing);
    await tester.tap(find.text('Continue workout'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('set_chip_barbell_squat_2')), findsOneWidget);

    now = now.add(const Duration(minutes: 40));
    await tester.tap(find.byKey(const Key('workout_finish_menu')));
    await tester.pumpAndSettle();
    expect(find.text('22 sets left'), findsOneWidget);
    await tester.tap(find.byKey(const Key('finish_confirm')));
    await tester.pumpAndSettle();

    expect(find.byType(ActiveWorkoutView), findsNothing);
    expect(find.text('Day 4 of 5'), findsOneWidget);
    expect(find.textContaining('waiting since'), findsNothing);
  });

  testWidgets('the pill shows expanded on a new screen, then tucks to its '
      'edge; the tab brings it back', (tester) async {
    await pumpApp(tester, withPill: true);
    await tester.tap(find.byKey(const Key('use_template_button')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('template_split_5')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('template_split_5')));
    await tester.pumpAndSettle();
    final pill = find.byKey(const Key('workout_pill'));
    final tab = find.byKey(const Key('workout_pill_tab'));
    expect(pill, findsNothing, reason: 'home has its own button');

    unawaited(appRouter.push<void>(AppRoutes.library));
    await tester.pumpAndSettle();
    expect(pill, findsOneWidget);
    expect(tab, findsNothing);

    // Still expanded just before the tuck, tucked after it.
    await tester.pump(
      WorkoutPillHostState.tuckAfter - const Duration(milliseconds: 100),
    );
    expect(pill, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(pill, findsNothing);
    expect(tab, findsOneWidget);

    // The tab expands it, and it stays: the tuck is once per screen.
    await tester.tap(tab);
    await tester.pumpAndSettle();
    expect(pill, findsOneWidget);
    await tester.pump(WorkoutPillHostState.tuckAfter * 2);
    await tester.pumpAndSettle();
    expect(pill, findsOneWidget);

    // Another screen: expanded again, then tucked again.
    unawaited(appRouter.push<void>(AppRoutes.libraryExercise('flat_db_press')));
    await tester.pumpAndSettle();
    expect(pill, findsOneWidget);
    await tester.pump(WorkoutPillHostState.tuckAfter);
    await tester.pumpAndSettle();
    expect(tab, findsOneWidget);

    // Back home (no pill), then out again: starts expanded.
    appRouter.go(AppRoutes.home);
    await tester.pumpAndSettle();
    expect(pill, findsNothing);
    expect(tab, findsNothing);
    unawaited(appRouter.push<void>(AppRoutes.library));
    await tester.pumpAndSettle();
    expect(pill, findsOneWidget);
    await tester.pump(WorkoutPillHostState.tuckAfter);
    await tester.pumpAndSettle();
  });

  Future<void> startPlanAndOpenLibrary(WidgetTester tester) async {
    await pumpApp(tester, withPill: true);
    await tester.tap(find.byKey(const Key('use_template_button')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('template_split_5')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('template_split_5')));
    await tester.pumpAndSettle();
    unawaited(appRouter.push<void>(AppRoutes.library));
    await tester.pumpAndSettle();
  }

  BuildContext rootContext() => rootNavigatorKey.currentContext!;

  testWidgets('the pill steps aside for sheets and dialogs, back when the '
      'last one closes', (tester) async {
    await startPlanAndOpenLibrary(tester);
    final pill = find.byKey(const Key('workout_pill'));
    expect(pill, findsOneWidget);

    unawaited(
      showModalBottomSheet<void>(
        context: rootContext(),
        builder: (_) => const SizedBox(height: 100, child: Text('sheet one')),
      ),
    );
    await tester.pumpAndSettle();
    expect(pill, findsNothing);
    unawaited(
      showDialog<void>(
        context: rootContext(),
        builder: (_) => const AlertDialog(title: Text('dialog two')),
      ),
    );
    await tester.pumpAndSettle();
    expect(pill, findsNothing);

    // One closed, one still open: still aside.
    Navigator.of(rootContext()).pop();
    await tester.pumpAndSettle();
    expect(pill, findsNothing);
    Navigator.of(rootContext()).pop();
    await tester.pumpAndSettle();
    expect(pill, findsOneWidget);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('the pill is back on Settings opened from the home menu '
        '(${platform.name})', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      await pumpApp(tester, withPill: true);
      await tester.tap(find.byKey(const Key('use_template_button')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('template_split_5')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('template_split_5')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('home_menu_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('home_settings_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('workout_pill')), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('the pill steps aside while the keyboard is up', (tester) async {
    await startPlanAndOpenLibrary(tester);
    final pill = find.byKey(const Key('workout_pill'));
    expect(pill, findsOneWidget);
    tester.view.viewInsets = const FakeViewPadding(bottom: 800);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(pill, findsNothing);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(pill, findsOneWidget);
  });

  testWidgets('the pill hides scrolling down, returns scrolling up', (
    tester,
  ) async {
    await startPlanAndOpenLibrary(tester);
    final pill = find.byKey(const Key('workout_pill'));
    // The top page's own list (the home page's stays under it).
    // ignore: unnecessary_unawaited
    unawaited(
      Navigator.of(rootContext()).push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: ListView(
              children: [
                for (var i = 0; i < 60; i++) ListTile(title: Text('row $i')),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final list = find.byType(ListView).last;
    expect(pill, findsOneWidget);
    await tester.drag(list, const Offset(0, -150));
    await tester.pumpAndSettle();
    expect(pill, findsNothing);
    await tester.drag(list, const Offset(0, 100));
    await tester.pumpAndSettle();
    expect(pill, findsOneWidget);
  });

  Future<void> pushPage(WidgetTester tester, Widget body) async {
    // The push future completes when the page closes.
    // ignore: unnecessary_unawaited
    unawaited(
      Navigator.of(rootContext())
          .push(MaterialPageRoute<void>(builder: (_) => Scaffold(body: body))),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a horizontal scroll does not hide the pill', (tester) async {
    await startPlanAndOpenLibrary(tester);
    await pushPage(
      tester,
      ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (var i = 0; i < 40; i++) SizedBox(width: 120, child: Text('c$i')),
        ],
      ),
    );
    await tester.drag(find.byType(ListView).last, const Offset(-200, 0));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workout_pill')), findsOneWidget);
  });

  testWidgets('with a screen reader on, scrolling never hides the pill', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await startPlanAndOpenLibrary(tester);
    await pushPage(
      tester,
      ListView(
        children: [
          for (var i = 0; i < 60; i++) ListTile(title: Text('row $i')),
        ],
      ),
    );
    await tester.drag(find.byType(ListView).last, const Offset(0, -150));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workout_pill')), findsOneWidget);
  });

  testWidgets('next time, the squat suggestion comes from this workout', (
    tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(find.byKey(const Key('use_template_button')));
    await tester.pumpAndSettle();
    // The ready plans; these flows use the 5-day split.
    await tester.ensureVisible(find.byKey(const Key('template_split_5')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('template_split_5')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('change_day_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('choose_day_2')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start workout'));
    await tester.pumpAndSettle();

    // 60 kg × 12 for all 3 sets → next time 65 kg ↑.
    for (var i = 0; i < 12; i++) {
      await tester.tap(find.bySemanticsLabel('Add 5 kg'));
      await tester.pump();
    }
    for (var set = 0; set < 3; set++) {
      await tester.tap(find.byKey(const Key('log_set_button')));
      await tester.pumpAndSettle();
      if (set < 2) {
        await tester.tap(find.byKey(const Key('rest_skip')));
        await tester.pumpAndSettle();
      }
    }
    await tester.tap(find.byKey(const Key('workout_finish_menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('finish_confirm')));
    await tester.pumpAndSettle();

    // Pick legs again: the squat shows 65 kg ↑.
    await tester.tap(find.byKey(const Key('change_day_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('choose_day_2')));
    await tester.pumpAndSettle();
    expect(find.text('65 kg'), findsOneWidget);
    expect(find.text('↑ Increase'), findsOneWidget);
  });

  Future<void> restOnLibrary(WidgetTester tester) async {
    await pumpApp(tester, withPill: true);
    await tester.tap(find.byKey(const Key('use_template_button')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('template_split_5')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('template_split_5')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('change_day_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('choose_day_2')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start workout'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('log_set_button')));
    await tester.pumpAndSettle();
    // Out of the workout (its screen would end the rest by itself).
    await tester.tap(find.byKey(const Key('workout_close')));
    await tester.pumpAndSettle();
    unawaited(appRouter.push<void>(AppRoutes.library));
    await tester.pumpAndSettle();
  }

  testWidgets('a rest on a new screen: expanded, then tucked; the tab shows '
      'the rest; the end brings it out once', (tester) async {
    await restOnLibrary(tester);
    final pill = find.byKey(const Key('workout_pill'));
    final tab = find.byKey(const Key('workout_pill_tab'));
    expect(pill, findsOneWidget);
    expect(find.text('Rest'), findsOneWidget);

    await tester.pump(WorkoutPillHostState.tuckAfter);
    await tester.pumpAndSettle();
    expect(pill, findsNothing);
    expect(tab, findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'Rest: \d+ s left')), findsWidgets);
    final ring = tester.widget<CircularProgressIndicator>(
      find.descendant(
        of: tab,
        matching: find.byType(CircularProgressIndicator),
      ),
    );
    expect(ring.value, closeTo(1, 0.1), reason: 'the rest has just begun');

    // The rest runs out while tucked: out once, tucked again.
    now = now.add(const Duration(minutes: 3));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(pill, findsOneWidget);
    expect(find.text('Go!'), findsOneWidget);
    await tester.pump(WorkoutPillHostState.restOverShow);
    await tester.pumpAndSettle();
    expect(pill, findsNothing);
    expect(tab, findsOneWidget);
    expect(find.bySemanticsLabel('Rest over: tap to go back'), findsWidgets);
    await tester.pump(WorkoutPillHostState.restOverShow * 3);
    await tester.pumpAndSettle();
    expect(tab, findsOneWidget, reason: 'it came out only once');
  });

  testWidgets('rest over on a new screen tucks after tuckAfter', (
    tester,
  ) async {
    await restOnLibrary(tester);
    now = now.add(const Duration(minutes: 3));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(WorkoutPillHostState.restOverShow);
    await tester.pumpAndSettle();
    unawaited(appRouter.push<void>(AppRoutes.libraryExercise('flat_db_press')));
    await tester.pumpAndSettle();
    final pill = find.byKey(const Key('workout_pill'));
    expect(pill, findsOneWidget);
    expect(find.text('Go!'), findsOneWidget);
    await tester.pump(WorkoutPillHostState.tuckAfter);
    await tester.pumpAndSettle();
    expect(pill, findsNothing);
    expect(find.byKey(const Key('workout_pill_tab')), findsOneWidget);
  });

  testWidgets('the tab tapped while the pill still slides out: no clash', (
    tester,
  ) async {
    await restOnLibrary(tester);
    await tester.pump(WorkoutPillHostState.tuckAfter);
    // Mid-slide: the pill leaving, the tab coming in.
    await tester.pump(WorkoutPillHostState.tuckDuration ~/ 3);
    await tester.tap(
      find.byKey(const Key('workout_pill_tab')),
      warnIfMissed: false,
    );
    await tester.pump(WorkoutPillHostState.tuckDuration ~/ 3);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('workout_pill')), findsOneWidget);
  });

  testWidgets('the pill sits under the bar at the end edge by default', (
    tester,
  ) async {
    await restOnLibrary(tester);
    final box = tester.getRect(find.byKey(const Key('workout_pill')));
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(box.top, greaterThanOrEqualTo(kToolbarHeight));
    expect(box.right, greaterThan(size.width / 2));
    expect(box.top, lessThan(size.height / 3));
  });
}
