import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/main.dart' as app;
import 'package:integration_test/integration_test.dart';

import 'app_test.dart' show freshInstall, useFakeRestAlarm;
import 'helpers/demo.dart';

/// The in-app guide (docs/designs/in_app_guide.md, docs/features/
/// in_app_guide.md), shown as a demo: home → the help button → type "plan" →
/// Open → the plan screen, with the spotlight pointing at the days.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Help: type "plan", tap Open, the plan screen points at a day', (
    tester,
  ) async {
    FeatureFlags.overrides[Flags.inAppGuide] = true;
    addTearDown(FeatureFlags.overrides.clear);
    await freshInstall(tester);
    await app.main();
    useFakeRestAlarm();
    await tester.pumpAndSettle();
    await beat(tester);

    // A plan to point at.
    await tester.tap(find.byKey(const Key('use_template_button')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('template_split_5')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('template_split_5')));
    await tester.pumpAndSettle();
    await beat(tester, 1200);

    // The help button on home opens the sheet, with suggestions.
    await tester.tap(find.byKey(const Key('home_help_button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guide_search')), findsOneWidget);
    await beat(tester, 1200);

    // "plan" finds "Change my plan".
    await tester.enterText(find.byKey(const Key('guide_search')), 'plan');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guide_open_changePlan')), findsOneWidget);
    await beat(tester, 1500);

    // Open: the plan screen, and the spotlight points at the days.
    await tester.tap(find.byKey(const Key('guide_open_changePlan')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const Key('app_spotlight')), findsOneWidget);
    await beat(tester, 2500);
  });
}
