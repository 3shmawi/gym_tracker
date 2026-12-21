import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/announcements/data/prefs_announcements_seen.dart';
import 'package:gym_tracker/features/announcements/presentation/announcements_view.dart';
import 'package:gym_tracker/features/gym/presentation/scanner_camera.dart';
import 'package:gym_tracker/features/gym_card/data/prefs_gym_card_cache.dart';
import 'package:gym_tracker/main.dart' as app;

import '../../test/features/announcements/fakes.dart';
import '../../test/features/gym_card/fakes.dart'
    show FakeGymCardRepository, FakeReminders;
import '../../test/helpers/gym_app.dart' show FakeCamera;
import '../../test/helpers/gym_fakes.dart';
import '../../test/helpers/push_fakes.dart';
import '../helpers/demo.dart';

/// Gym news: a member joins a gym, Profile shows "Gym news" with a dot, the
/// list shows what the gym sent (with the offer to get it as notifications),
/// and the dot is gone afterwards. The server is a fake; the screens, router
/// and controllers are the real ones.
///
/// [freshInstall] and [openHomeMenu] come from `app_test.dart`.
Future<void> announcementsFlow(
  WidgetTester tester, {
  required Future<void> Function(WidgetTester) freshInstall,
  required Future<void> Function(WidgetTester) openHomeMenu,
}) async {
  FeatureFlags.overrides[Flags.gymJoin] = true;
  FeatureFlags.overrides[Flags.gymPush] = true;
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
  Dependencies.gymCardRepository = FakeGymCardRepository();
  Dependencies.gymCardCache = InMemoryGymCardCache();
  Dependencies.gymCardReminders = FakeReminders();
  Dependencies.announcementsSeen = InMemoryAnnouncementsSeen();
  Dependencies.announcementsRepository = FakeAnnouncementsRepository(
    result: Success([news('a', at: DateTime.now())]),
  );
  // Push is a fake here (the real one needs a Firebase project): the offer,
  // the "on" line and turning it off are the real screens.
  final push = FakePushService();
  Dependencies.pushService = push;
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

  // Profile: "Gym news" with a dot.
  await openHomeMenu(tester);
  await tester.tap(find.byKey(const Key('home_account_button')));
  await tester.pumpAndSettle();
  await beat(tester);
  await tester.ensureVisible(find.byKey(const Key('profile_gym_news')));
  await tester.pumpAndSettle();
  expect(find.text('Gym news'), findsOneWidget);
  expect(find.byKey(const Key('profile_gym_news_dot')), findsOneWidget);
  await beat(tester, 1500);

  // Open it: the news, in plain text.
  await tester.tap(find.byKey(const Key('profile_gym_news')));
  await tester.pumpAndSettle();
  expect(find.byType(AnnouncementsView), findsOneWidget);
  expect(find.text('Closed on Friday'), findsOneWidget);
  expect(find.text('Today'), findsOneWidget);
  await beat(tester, 3000);

  // "Get gym news as notifications": on, then off again.
  expect(find.byKey(const Key('news_push_offer')), findsOneWidget);
  await tester.tap(find.byKey(const Key('news_push_enable')));
  await tester.pumpAndSettle();
  // The app start already asked to refresh a token that was never turned on
  // (a no-op for this person); the tap is the one enable.
  expect(push.calls.where((c) => !c.startsWith('refresh:')), ['enable:en']);
  expect(find.byKey(const Key('news_push_on')), findsOneWidget);
  expect(find.byKey(const Key('news_push_offer')), findsNothing);
  await beat(tester, 1500);
  await tester.tap(find.byKey(const Key('news_push_off')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('news_push_offer')), findsOneWidget);
  await beat(tester, 1500);

  // Back: the dot is gone.
  await tester.pageBack();
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('profile_gym_news')), findsOneWidget);
  expect(find.byKey(const Key('profile_gym_news_dot')), findsNothing);
  await beat(tester, 1500);
}
