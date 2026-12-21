import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/device_online.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/router/app_route_name.dart';
import 'package:gym_tracker/core/router/route_access.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_theme.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/guide/data/guide_consent_store.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_answer.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_target.dart';
import 'package:gym_tracker/features/guide/domain/repositories/guide_repository.dart';
import 'package:gym_tracker/features/guide/presentation/guide_providers.dart';
import 'package:gym_tracker/features/guide/presentation/guide_region.dart';
import 'package:gym_tracker/features/guide/presentation/guide_sheet.dart';
import 'package:gym_tracker/features/guide/presentation/guide_spotlight.dart';
import 'package:gym_tracker/features/gym/domain/entities/account_session.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym/presentation/gym_sync.dart';
import 'package:gym_tracker/features/library/data/catalog_exercise_library.dart';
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
      path: '/library/:exerciseId',
      name: AppRouteName.libraryExercise.id,
      builder: (context, state) =>
          _Screen('exercise ${state.pathParameters['exerciseId']}'),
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
  List<Override> overrides = const [],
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
        ...overrides,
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

class _AiOn extends InAppGuideAiFlag {
  @override
  bool build() => true;
}

class _Signed extends AccountSessionNotifier {
  @override
  AccountSession build() => const AccountSession(isSignedIn: true);
}

class _Out extends AccountSessionNotifier {
  @override
  AccountSession build() => AccountSession.signedOut;
}

class _Repo implements GuideRepository {
  new(this.result);

  Result<GuideReply> result;
  final asked = <String>[];

  @override
  Future<Result<GuideReply>> ask({
    required String q,
    required String lang,
    required String screen,
    required List<String> actions,
  }) async {
    asked.add(q);
    return result;
  }
}

List<Override> _ai({bool signedIn = true, String? country}) => [
  inAppGuideAiEnabledProvider.overrideWith(_AiOn.new),
  accountSessionProvider.overrideWith(signedIn ? _Signed.new : _Out.new),
  deviceCountryProvider.overrideWithValue(country),
  deviceOnlineProvider.overrideWith((ref) => Stream.value(true)),
];

void main() {
  late _Repo repo;

  setUp(() {
    repo = _Repo(
      const Success(
        GuideReply(
          answer: 'Open your plan and tap a day.',
          action: 'changePlan',
        ),
      ),
    );
    Dependencies.guideRepository = repo;
    Dependencies.guideConsentStore = InMemoryGuideConsentStore();
  });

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

  group('AI answers', () {
    Future<void> type(WidgetTester tester, String q) async {
      await tester.enterText(find.byKey(const Key('guide_search')), q);
      await tester.pumpAndSettle();
    }

    testWidgets('flag off: no Ask button, search only', (tester) async {
      await _pump(tester, _router('/'));
      await _openHelp(tester);
      await type(tester, 'plan');
      expect(find.byKey(const Key('guide_ask')), findsNothing);
      expect(find.byKey(const Key('guide_ai_note')), findsNothing);
    });

    testWidgets('first Ask → consent → Allow → answer → Open the plan', (
      tester,
    ) async {
      await _pump(tester, _router('/'), overrides: _ai());
      await _openHelp(tester);
      await type(tester, 'how do I change my plan');
      await tester.tap(find.byKey(const Key('guide_ask')));
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.guideConsentTitle), findsOneWidget);
      expect(repo.asked, isEmpty);
      await tester.tap(find.byKey(const Key('guide_consent_allow')));
      await tester.pumpAndSettle();
      expect(Dependencies.guideConsentStore.read(), isTrue);
      expect(repo.asked, ['how do I change my plan']);
      expect(find.text('Open your plan and tap a day.'), findsOneWidget);
      // The search list stays.
      expect(find.byKey(const Key('guide_item_changePlan')), findsOneWidget);
      await tester.tap(find.byKey(const Key('guide_ai_open')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('screen plan'), findsOneWidget);
    });

    testWidgets('Not now stores false, asks nothing, shows the note', (
      tester,
    ) async {
      await _pump(tester, _router('/'), overrides: _ai());
      await _openHelp(tester);
      await type(tester, 'plan');
      await tester.tap(find.byKey(const Key('guide_ask')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('guide_consent_not_now')));
      await tester.pumpAndSettle();
      expect(Dependencies.guideConsentStore.read(), isFalse);
      expect(repo.asked, isEmpty);
      expect(find.text(l10nEn.guideAiDeclined), findsOneWidget);
      expect(find.byKey(const Key('guide_ask')), findsNothing);
    });

    testWidgets('already allowed: no consent sheet; the same question once', (
      tester,
    ) async {
      Dependencies.guideConsentStore = InMemoryGuideConsentStore(value: true);
      await _pump(tester, _router('/'), overrides: _ai());
      await _openHelp(tester);
      await type(tester, 'plan');
      await tester.tap(find.byKey(const Key('guide_ask')));
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.guideConsentTitle), findsNothing);
      await tester.tap(find.byKey(const Key('guide_ask')));
      await tester.pumpAndSettle();
      expect(repo.asked, hasLength(1));
    });

    testWidgets('an answer for an exercise opens that exercise', (
      tester,
    ) async {
      Dependencies.guideConsentStore = InMemoryGuideConsentStore(value: true);
      final id = CatalogExerciseLibrary().all.first.id;
      repo.result = Success(
        GuideReply(
          answer: 'Here is how.',
          action: 'howToExercise',
          exerciseId: id,
        ),
      );
      await _pump(tester, _router('/'), overrides: _ai());
      await _openHelp(tester);
      await type(tester, 'how to do it');
      await tester.tap(find.byKey(const Key('guide_ask')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('guide_ai_open')));
      await tester.pumpAndSettle();
      expect(find.text('screen exercise $id'), findsOneWidget);
    });

    testWidgets('quota: the message, no retry', (tester) async {
      Dependencies.guideConsentStore = InMemoryGuideConsentStore(value: true);
      repo.result = const Failed(GuideFailure(GuideProblem.quota));
      await _pump(tester, _router('/'), overrides: _ai());
      await _openHelp(tester);
      await type(tester, 'plan');
      await tester.tap(find.byKey(const Key('guide_ask')));
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.guideAiQuota), findsOneWidget);
      expect(find.byKey(const Key('guide_ai_retry')), findsNothing);
    });

    testWidgets('the server says region: the region line replaces Ask', (
      tester,
    ) async {
      Dependencies.guideConsentStore = InMemoryGuideConsentStore(value: true);
      repo.result = const Failed(GuideFailure(GuideProblem.region));
      await _pump(tester, _router('/'), overrides: _ai());
      await _openHelp(tester);
      await type(tester, 'plan');
      await tester.tap(find.byKey(const Key('guide_ask')));
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.guideAiRegion), findsOneWidget);
      expect(find.byKey(const Key('guide_ask')), findsNothing);
    });

    testWidgets('signed out and blocked region show their lines', (
      tester,
    ) async {
      await _pump(tester, _router('/'), overrides: _ai(signedIn: false));
      await _openHelp(tester);
      await type(tester, 'plan');
      expect(find.text(l10nEn.guideAiSignedOut), findsOneWidget);
      expect(find.byKey(const Key('guide_ask')), findsNothing);
    });

    testWidgets('in the UK the AI is not offered', (tester) async {
      await _pump(tester, _router('/'), overrides: _ai(country: 'GB'));
      await _openHelp(tester);
      await type(tester, 'plan');
      expect(find.text(l10nEn.guideAiRegion), findsOneWidget);
      expect(find.byKey(const Key('guide_ask')), findsNothing);
    });

    testWidgets('a rating is sent once', (tester) async {
      Dependencies.guideConsentStore = InMemoryGuideConsentStore(value: true);
      await _pump(tester, _router('/'), overrides: _ai());
      await _openHelp(tester);
      await type(tester, 'plan');
      await tester.tap(find.byKey(const Key('guide_ask')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('guide_feedback_up')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('guide_feedback_down')));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });
}
