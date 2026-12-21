import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/router/app_route_name.dart';
import 'package:gym_tracker/core/router/route_access.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_theme.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/guide/presentation/guide_ask_link.dart';
import 'package:gym_tracker/features/guide/presentation/guide_providers.dart';
import 'package:gym_tracker/features/gym/presentation/gym_sync.dart';
import 'package:gym_tracker/l10n/l10n.dart';

import '../../../helpers/guide_ask.dart';
import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';

class _GuideFlagOff extends InAppGuideFlag {
  @override
  bool build() => false;
}

Future<void> _pump(
  WidgetTester tester, {
  required bool on,
  bool error = false,
}) async {
  tester.view
    ..physicalSize = const Size(1125, 2436)
    ..devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final router = GoRouter(
    routes: [
      GoRoute(
        path: '/',
        name: AppRouteName.home.id,
        builder: (context, state) => Scaffold(
          body: Center(
            child: GuideAskLink(query: 'How do I start?', error: error),
          ),
        ),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        inAppGuideEnabledProvider.overrideWith(
          on ? GuideFlagOn.new : _GuideFlagOff.new,
        ),
        routeAccessProvider.overrideWithValue(
          RouteAccess(isEnabled: (flag) async => true, isSignedIn: () => false),
        ),
        activeMembershipProvider.overrideWithValue(null),
      ],
      child: AppUi.testWrap(
        AppScreenScale(
          builder: (context) => MaterialApp.router(
            routerConfig: router,
            theme: AppTheme.light,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  group(GuideAskLink, () {
    testWidgets('flag off: nothing shows', (tester) async {
      await _pump(tester, on: false);
      expect(find.byKey(const Key('guide_ask_link')), findsNothing);
      expect(find.text(l10nEn.guideAskLink), findsNothing);
    });

    testWidgets('flag on: opens the help with the question and its results, '
        'without asking the AI', (tester) async {
      await _pump(tester, on: true);
      expect(find.text(l10nEn.guideAskLink), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const Key('guide_ask_link'))).height,
        greaterThanOrEqualTo(48),
      );
      await tester.tap(find.byKey(const Key('guide_ask_link')));
      await tester.pumpAndSettle();
      // The question is in the field and the search ran on it.
      expect(find.text('How do I start?'), findsOneWidget);
      expect(find.text(l10nEn.guideSuggested), findsNothing);
      // The AI answer area stays idle until Ask is pressed.
      expect(find.text(l10nEn.guideAiDisclaimer), findsNothing);
    });

    testWidgets('has a button label for screen readers', (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester, on: true);
      expect(
        tester.getSemantics(find.byKey(const Key('guide_ask_link'))),
        isSemantics(label: l10nEn.guideAskLink, isButton: true),
      );
      semantics.dispose();
    });
  });

  screensUiTests({
    'guide_ask_link': () => withGuideOn(
      const Scaffold(
        body: Center(child: GuideAskLink(query: 'How do I start?')),
      ),
    ),
  });
}
