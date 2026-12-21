import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_answer.dart';
import 'package:gym_tracker/features/guide/domain/repositories/guide_repository.dart';
import 'package:gym_tracker/main.dart' as app;
import 'package:integration_test/integration_test.dart';

import '../test/helpers/gym_fakes.dart'
    show FakeAccountRepository, emailSession;
import 'app_test.dart' show freshInstall, useFakeRestAlarm, waitFor;
import 'helpers/demo.dart';

/// The in-app guide (docs/designs/in_app_guide.md, docs/features/
/// in_app_guide.md), shown as a demo: home → the help button → type "plan" →
/// Open → the plan screen, with the spotlight pointing at the days. And the
/// AI guide: type a question, Ask, Allow, the answer, Open → the plan.
/// Answers every question with a fixed reply (no network).
class _FakeGuide implements GuideRepository {
  final asked = <String>[];

  @override
  Future<Result<GuideReply>> ask({
    required String q,
    required String lang,
    required String screen,
    required List<String> actions,
  }) async {
    asked.add(q);
    return const Success(
      GuideReply(answer: 'Open your plan and tap a day.', action: 'changePlan'),
    );
  }
}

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
    // The spotlight comes once the screen has slid in and built the days;
    // it closes by itself after 4 s, so wait for it rather than settle.
    await waitFor(tester, find.byKey(const Key('app_spotlight')));
    await beat(tester, 2500);
  });

  testWidgets('Ask the AI guide: question, Allow, answer, Open the plan', (
    tester,
  ) async {
    FeatureFlags.overrides[Flags.inAppGuide] = true;
    FeatureFlags.overrides[Flags.inAppGuideAi] = true;
    addTearDown(FeatureFlags.overrides.clear);
    await freshInstall(tester);
    await app.main();
    useFakeRestAlarm();
    final guide = _FakeGuide();
    Dependencies.guideRepository = guide;
    final account = FakeAccountRepository();
    Dependencies.accountRepository = account;
    await tester.pumpAndSettle();
    account.emit(emailSession);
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

    await tester.tap(find.byKey(const Key('home_help_button')));
    await tester.pumpAndSettle();
    await beat(tester, 1200);

    // A question in the person's own words, then Ask.
    await tester.enterText(
      find.byKey(const Key('guide_search')),
      'how do I change what I train on Monday',
    );
    await tester.pumpAndSettle();
    await beat(tester, 1500);
    await tester.tap(find.byKey(const Key('guide_ask')));
    await tester.pumpAndSettle();

    // The first question asks permission.
    expect(find.byKey(const Key('guide_consent_allow')), findsOneWidget);
    await beat(tester, 2000);
    await tester.tap(find.byKey(const Key('guide_consent_allow')));
    await tester.pumpAndSettle();
    expect(guide.asked, ['how do I change what I train on Monday']);
    expect(find.byKey(const Key('guide_ai_answer')), findsOneWidget);
    expect(find.text('Open your plan and tap a day.'), findsOneWidget);
    await beat(tester, 2000);

    // Open: the plan screen.
    await tester.tap(find.byKey(const Key('guide_ai_open')));
    // The spotlight comes once the screen has slid in and built the days;
    // it closes by itself after 4 s, so wait for it rather than settle.
    await waitFor(tester, find.byKey(const Key('app_spotlight')));
    await beat(tester, 2500);
  });
}
