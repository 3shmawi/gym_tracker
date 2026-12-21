import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/router/app_route_name.dart';
import 'package:gym_tracker/core/router/route_access.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_theme.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_target.dart';
import 'package:gym_tracker/features/guide/presentation/guide_sheet.dart';
import 'package:gym_tracker/features/guide/presentation/guide_spotlight.dart';
import 'package:gym_tracker/features/gym/presentation/gym_sync.dart';
import 'package:gym_tracker/l10n/l10n.dart';

import '../../../helpers/pump_app.dart';

/// A screen that points at a control when the guide opened it.
class _Screen extends StatelessWidget {
  const new(this.name, {this.target});

  final String name;
  final GuideTarget? target;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: GuideSpotlightScope(
      extra: guideExtraOf(context),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('screen $name'),
            if (target != null)
              GuideTargetMarker(
                target: target!,
                child: const SizedBox(
                  key: Key('marked'),
                  width: 120,
                  height: 48,
                  child: ColoredBox(color: Colors.green),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

GoRouter _router(String initial) => GoRouter(
  initialLocation: initial,
  routes: [
    GoRoute(
      path: '/',
      name: AppRouteName.home.id,
      builder: (context, state) => Scaffold(
        body: Center(
          child: TextButton(
            key: const Key('open_help'),
            onPressed: () => showGuideSheet(context),
            child: const Text('help'),
          ),
        ),
      ),
    ),
    GoRoute(
      path: '/plan',
      name: AppRouteName.plan.id,
      builder: (context, state) =>
          const _Screen('plan', target: GuideTarget.planDays),
    ),
    GoRoute(
      path: '/library',
      name: AppRouteName.exerciseLibrary.id,
      builder: (context, state) => const _Screen('library'),
    ),
    GoRoute(
      path: '/settings',
      name: AppRouteName.settings.id,
      builder: (context, state) => const _Screen('settings'),
    ),
  ],
);

Future<void> _pump(
  WidgetTester tester,
  GoRouter router, {
  Set<String> flags = const {},
  Locale locale = const Locale('en'),
}) async {
  tester.view
    ..physicalSize = const Size(1125, 2436)
    ..devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        routeAccessProvider.overrideWithValue(
          RouteAccess(
            isEnabled: (flag) async => flags.contains(flag),
            isSignedIn: () => false,
          ),
        ),
        activeMembershipProvider.overrideWithValue(null),
      ],
      child: AppUi.testWrap(
        AppScreenScale(
          builder: (context) => MaterialApp.router(
            routerConfig: router,
            locale: locale,
            theme: AppTheme.light,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openHelp(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('open_help')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('opens with the suggestions for the common screens', (
    tester,
  ) async {
    await _pump(tester, _router('/'));
    await _openHelp(tester);
    expect(find.text(l10nEn.guideSuggested), findsOneWidget);
    expect(find.byKey(const Key('guide_open_changePlan')), findsOneWidget);
    expect(find.byKey(const Key('guide_open_startWorkout')), findsOneWidget);
  });

  testWidgets('"plan" → Open → the plan screen with the spotlight', (
    tester,
  ) async {
    await _pump(tester, _router('/'));
    await _openHelp(tester);
    await tester.enterText(find.byKey(const Key('guide_search')), 'plan');
    await tester.pumpAndSettle();
    expect(find.text(l10nEn.guideSuggested), findsNothing);
    await tester.tap(find.byKey(const Key('guide_open_changePlan')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('screen plan'), findsOneWidget);
    expect(find.byKey(const Key('app_spotlight')), findsOneWidget);
    expect(find.text(l10nEn.guideSpotPlanDays), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    expect(find.byKey(const Key('app_spotlight')), findsNothing);
  });

  testWidgets('Arabic «جدول» finds the plan in an English app', (tester) async {
    await _pump(tester, _router('/'));
    await _openHelp(tester);
    await tester.enterText(find.byKey(const Key('guide_search')), 'جدول');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guide_open_changePlan')), findsOneWidget);
  });

  testWidgets('nothing found: the empty message', (tester) async {
    await _pump(tester, _router('/'));
    await _openHelp(tester);
    await tester.enterText(find.byKey(const Key('guide_search')), 'zzzqqq');
    await tester.pumpAndSettle();
    expect(find.text(l10nEn.guideNoResults), findsOneWidget);
  });

  testWidgets('an action behind a flag that is off is not offered', (
    tester,
  ) async {
    await _pump(tester, _router('/'));
    await _openHelp(tester);
    await tester.enterText(find.byKey(const Key('guide_search')), 'notes');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guide_open_writeNote')), findsNothing);
  });

  testWidgets('with the flag on it is offered', (tester) async {
    await _pump(tester, _router('/'), flags: {Flags.notes});
    await _openHelp(tester);
    await tester.enterText(find.byKey(const Key('guide_search')), 'notes');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guide_open_writeNote')), findsOneWidget);
  });

  testWidgets('"how to do an exercise" without an id opens the library', (
    tester,
  ) async {
    await _pump(tester, _router('/'));
    await _openHelp(tester);
    await tester.enterText(find.byKey(const Key('guide_search')), 'video');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('guide_open_howToExercise')));
    await tester.pumpAndSettle();
    expect(find.text('screen library'), findsOneWidget);
    expect(find.byKey(const Key('app_spotlight')), findsNothing);
  });

  testWidgets('a hostile query is only text', (tester) async {
    await _pump(tester, _router('/'));
    await _openHelp(tester);
    for (final q in [
      "'; DROP TABLE x;--",
      '<script>',
      '\u202Eabc',
      '😀' * 400,
    ]) {
      await tester.enterText(find.byKey(const Key('guide_search')), q);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('opening a screen without the guide shows no spotlight', (
    tester,
  ) async {
    await _pump(tester, _router('/plan'));
    expect(find.text('screen plan'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const Key('app_spotlight')), findsNothing);
  });

  testWidgets('a missing control means no spotlight and no error', (
    tester,
  ) async {
    final router = _router('/');
    await _pump(tester, router);
    unawaited(
      router.pushNamed<void>(
        AppRouteName.settings.id,
        extra: const GuideSpotlight(GuideTarget.settingsTheme),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('screen settings'), findsOneWidget);
    expect(find.byKey(const Key('app_spotlight')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the sheet works in Arabic', (tester) async {
    await _pump(tester, _router('/'), locale: const Locale('ar'));
    await _openHelp(tester);
    expect(find.text('مقترح'), findsOneWidget);
    expect(find.text('غيّر جدولي'), findsOneWidget);
  });
}
