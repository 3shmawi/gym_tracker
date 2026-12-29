import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/router/app_router.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/features/body/presentation/body_consent_page.dart';
import 'package:gym_tracker/features/body/presentation/body_privacy_page.dart';
import 'package:gym_tracker/features/body/presentation/body_view.dart';
import 'package:gym_tracker/main.dart' as app;

import '../../test/helpers/gym_fakes.dart';
import '../../test/helpers/memory_body.dart';
import '../helpers/demo.dart';

/// Consent for measurements (docs/designs/body_consent.md): a gym member
/// turns sharing on in Body → the consent screen → "Keep my measurements",
/// the age box, Agree → the share is on → Settings → Measurements and photos
/// → withdraw → the server copy is deleted and the phone keeps its own.
/// The server is a fake. Starts on a fresh install with the `body_progress`
/// flag on.
Future<void> bodyConsentFlow(WidgetTester tester) async {
  await app.main();
  final body = MemoryBodyRemote();
  Dependencies.bodyRemote = body;
  final consent = MemoryBodyConsentRemote.unanswered();
  Dependencies.bodyConsentRemote = consent;
  final account = FakeAccountRepository();
  Dependencies.accountRepository = account;
  Dependencies.gymRepository = FakeGymRepository()
    ..membershipsResult = Success([member()]);
  await tester.pumpAndSettle();

  Future<void> tap(String key, [int pause = 900]) async {
    final finder = find.byKey(Key(key));
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
    await beat(tester, pause);
  }

  await tap('welcome_skip');
  account.emit(anonymousSession);
  await tester.pumpAndSettle();

  appRouter.go(AppRoutes.body);
  await tester.pumpAndSettle();
  expect(find.byType(BodyView), findsOneWidget);
  await beat(tester, 1200);

  // Sharing asks first, on its own screen.
  await tap('body_share_switch', 1500);
  expect(find.byType(BodyConsentPage), findsOneWidget);
  await tap('body_consent_body');
  await tap('body_consent_age');
  await tap('body_consent_agree', 1500);
  expect(find.byType(BodyConsentPage), findsNothing);
  expect(consent.given, hasLength(1));
  expect(body.shares, hasLength(1));

  // Taking it back is in Settings.
  appRouter.go(AppRoutes.settings);
  await tester.pumpAndSettle();
  await tap('settings_body_privacy', 1500);
  expect(find.byType(BodyPrivacyPage), findsOneWidget);
  await tap('body_privacy_withdraw_body', 1500);
  await tap('body_withdraw_confirm', 1500);
  expect(consent.withdrawn, hasLength(1));
  expect(find.byKey(const Key('body_privacy_agree_body')), findsOneWidget);
}
