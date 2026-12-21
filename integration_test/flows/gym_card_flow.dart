import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/presentation/scanner_camera.dart';
import 'package:gym_tracker/features/gym_card/data/prefs_gym_card_cache.dart';
import 'package:gym_tracker/features/gym_card/presentation/card_view.dart';
import 'package:gym_tracker/features/gym_card/presentation/checkin_view.dart';
import 'package:gym_tracker/features/gym_card/presentation/link_view.dart';
import 'package:gym_tracker/main.dart' as app;

import '../../test/features/gym_card/fakes.dart';
import '../../test/helpers/gym_app.dart' show FakeCamera;
import '../../test/helpers/gym_fakes.dart';
import '../helpers/demo.dart';

/// The gym card: from Profile, link it with the code the desk gave, see the
/// card (barcode and QR, full brightness), then scan the door's code to
/// check in. The server, the camera and the screen are fakes; the screens,
/// router and controllers are the real ones.
///
/// [freshInstall] and [openHomeMenu] come from `app_test.dart`: they are
/// passed in so this file stays free of that one.
Future<void> gymCardFlow(
  WidgetTester tester, {
  required Future<void> Function(WidgetTester) freshInstall,
  required Future<void> Function(WidgetTester) openHomeMenu,
}) async {
  FeatureFlags.overrides[Flags.gymJoin] = true;
  FeatureFlags.overrides[Flags.gymCard] = true;
  addTearDown(FeatureFlags.overrides.clear);
  await freshInstall(tester);
  await app.main();

  final camera = FakeCamera();
  scannerCameraOverride = camera.builder;
  addTearDown(() => scannerCameraOverride = null);
  final account = FakeAccountRepository();
  Dependencies.accountRepository = account;
  Dependencies.gymRepository = FakeGymRepository(
    redeemResult: Success(joinedGym()),
    memberships: Success([member()]),
  );
  // Not linked yet: the profile asks the server and gets no card.
  final server = FakeGymCardRepository(fetchResult: const Success(null));
  Dependencies.gymCardRepository = server;
  Dependencies.gymCardCache = InMemoryGymCardCache();
  Dependencies.gymCardReminders = FakeReminders();
  final brightness = FakeBrightness();
  Dependencies.screenBrightness = brightness;
  await tester.pumpAndSettle();

  // Joined through the gym's QR, with an email on the account.
  await tester.tap(find.byKey(const Key('welcome_skip')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('welcome_join')));
  await tester.pumpAndSettle();
  camera.scan('https://azmm.pages.dev/join/K7M2QX');
  await tester.pumpAndSettle();
  account.emit(emailSession);
  await tester.pumpAndSettle();
  await beat(tester, 1500);
  await tester.tap(find.byKey(const Key('joined_start')));
  await tester.pumpAndSettle();

  // Profile: "Link my gym card".
  await openHomeMenu(tester);
  await tester.tap(find.byKey(const Key('home_account_button')));
  await tester.pumpAndSettle();
  await beat(tester);
  await tester.ensureVisible(find.byKey(const Key('profile_gym_card')));
  await tester.pumpAndSettle();
  expect(find.text('Link my gym card'), findsOneWidget);
  await tester.tap(find.byKey(const Key('profile_gym_card')));
  await tester.pumpAndSettle();
  expect(find.byType(LinkView), findsOneWidget);
  await beat(tester, 1500);

  // Type the code the desk gave.
  await tester.enterText(
    find.descendant(
      of: find.byKey(const Key('link_code')),
      matching: find.byType(TextField),
    ),
    'K7M2QX',
  );
  await tester.pump();
  await beat(tester, 1200);
  server.fetchResult = Success(sampleCard());
  await tester.tap(find.byKey(const Key('link_submit')));
  await tester.pumpAndSettle();

  // The card: the name, the barcode and the QR, at full brightness.
  expect(server.linked, [testLinkCode]);
  expect(find.byType(GymCardView), findsOneWidget);
  expect(find.text('Ahmed Samir'), findsOneWidget);
  expect(find.byKey(const Key('card_code128')), findsOneWidget);
  expect(find.byKey(const Key('card_qr')), findsOneWidget);
  expect(brightness.calls.last, 'raise');
  await beat(tester, 3000);

  // Check in: scan the door's code.
  await tester.tap(find.byKey(const Key('card_check_in')));
  await tester.pumpAndSettle();
  await beat(tester, 1500);
  camera.scan(testCheckinText);
  await tester.pumpAndSettle();
  expect(server.checkedIn, [testCheckinCode]);
  expect(find.byType(CheckinResultView), findsOneWidget);
  expect(find.text("You're in"), findsOneWidget);
  await beat(tester, 2500);

  // Back to the card, and the screen went back to normal while scanning.
  await tester.tap(find.byKey(const Key('checkin_primary')));
  await tester.pumpAndSettle();
  expect(find.byType(GymCardView), findsOneWidget);
  expect(brightness.calls, contains('restore'));
  await beat(tester, 1500);

  // The desk renews the card meanwhile: pull down and the new card shows,
  // with no spinner in between.
  server.fetchResult = Success(sampleCard(name: 'Ahmed Samir Renewed'));
  await tester.fling(find.byType(Scrollable).first, const Offset(0, 400), 1000);
  await tester.pump();
  await beat(tester);
  await tester.pumpAndSettle();
  expect(find.text('Ahmed Samir Renewed'), findsOneWidget);
  await beat(tester, 2000);
}
