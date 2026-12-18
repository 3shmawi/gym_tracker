import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/router/app_router.dart';
import 'package:gym_tracker/features/gym/domain/entities/account_session.dart';
import 'package:gym_tracker/features/gym/domain/entities/workspace.dart';
import 'package:gym_tracker/features/gym/presentation/profile_view.dart';
import 'package:gym_tracker/features/gym_card/data/prefs_gym_card_cache.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/checkin_result.dart';
import 'package:gym_tracker/features/gym_card/presentation/card_view.dart';
import 'package:gym_tracker/features/gym_card/presentation/checkin_view.dart';
import 'package:gym_tracker/features/gym_card/presentation/gym_card_providers.dart';
import 'package:gym_tracker/features/gym_card/presentation/link_view.dart';

import '../../../helpers/gym_app.dart';
import '../../../helpers/gym_fakes.dart';
import '../../../helpers/pump_app.dart';
import '../fakes.dart';

const _signedIn = AccountSession(isSignedIn: true, email: 'a@b.co');

/// The member's journey through the gym card, with fake servers.
void main() {
  late FakeGymCardRepository server;
  late FakeBrightness brightness;
  late FakeReminders reminders;
  late InMemoryGymCardCache cache;

  setUp(() {
    server = FakeGymCardRepository();
    brightness = FakeBrightness();
    reminders = FakeReminders();
    cache = InMemoryGymCardCache();
  });

  Future<GymApp> open(
    WidgetTester tester, {
    String at = '/profile',
    AccountSession session = _signedIn,
    bool flag = true,
    bool member_ = true,
  }) async {
    final app = GymApp(session: session);
    if (member_) {
      app.gyms.membershipsResult = Success([member()]);
      app.local.workspace = const GymWorkspace('m1');
    }
    FeatureFlags.overrides[Flags.gymCard] = flag;
    await app.pump(
      tester,
      at: at,
      overrides: [
        gymCardRepositoryProvider.overrideWithValue(server),
        gymCardCacheProvider.overrideWithValue(cache),
        gymCardRemindersProvider.overrideWithValue(reminders),
        screenBrightnessProvider.overrideWithValue(brightness),
      ],
    );
    // The flag is set after pump built the router: go again so it applies.
    return app;
  }

  Finder codeField() => find.descendant(
    of: find.byKey(const Key('link_code')),
    matching: find.byType(TextField),
  );

  group('the Profile row', () {
    testWidgets('asks to link when the server has no card', (tester) async {
      server.fetchResult = const Success(null);
      await open(tester);
      expect(find.byKey(const Key('profile_gym_card')), findsOneWidget);
      expect(find.text(l10nEn.cardProfileLink), findsOneWidget);
    });

    testWidgets('says "My gym card" when the phone holds one', (tester) async {
      await cache.write(
        'g-m1',
        sampleCard(),
        savedAt: DateTime.utc(2026, 12, 14),
      );
      await open(tester);
      expect(find.text(l10nEn.cardProfileOpen), findsOneWidget);
    });

    testWidgets('a new phone with no copy asks the server and opens the card', (
      tester,
    ) async {
      await open(tester);
      expect(server.fetched, ['g-m1']);
      expect(find.text(l10nEn.cardProfileOpen), findsOneWidget);
      expect(await cache.read('g-m1'), isNotNull);
      await tester.tap(find.byKey(const Key('profile_gym_card')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('card_name')), findsOneWidget);
    });

    testWidgets('a new phone offline: still offers to link', (tester) async {
      server.fetchResult = const Failed(NetworkFailure());
      await open(tester);
      expect(find.text(l10nEn.cardProfileLink), findsOneWidget);
    });

    testWidgets('is not there while the flag is off', (tester) async {
      await open(tester, flag: false);
      expect(find.byType(ProfileView), findsOneWidget);
      expect(find.byKey(const Key('profile_gym_card')), findsNothing);
    });

    testWidgets('is not there without a gym', (tester) async {
      await open(tester, member_: false);
      expect(find.byKey(const Key('profile_gym_card')), findsNothing);
    });
  });

  group('linking', () {
    testWidgets('type the code, then the card shows', (tester) async {
      server.fetchResult = const Success(null);
      await open(tester, at: '/');
      // Home, then the profile on top of it, as the member gets there.
      unawaited(appRouter.push<void>('/profile'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('profile_gym_card')));
      await tester.pumpAndSettle();
      expect(find.byType(LinkView), findsOneWidget);

      await tester.enterText(codeField(), 'k7m2qx');
      await tester.pump();
      server
        ..fetchResult = Success(sampleCard())
        ..fetched.clear();
      await tester.tap(find.byKey(const Key('link_submit')));
      await tester.pumpAndSettle();

      expect(server.linked, [testLinkCode]);
      expect(find.byType(GymCardView), findsOneWidget);
      expect(find.text('Ahmed Samir'), findsOneWidget);
      expect(server.fetched, ['g-m1']);

      // Back leads to the profile it came from (the link page was replaced,
      // not the whole stack).
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(GymCardView), findsNothing);
      expect(find.byType(ProfileView), findsOneWidget);
      // ...and the profile still has the page under it.
      expect(appRouter.canPop(), isTrue);
    });

    testWidgets('a refused code is told in words and can be retyped', (
      tester,
    ) async {
      server.linkResult = const Failed(GymCardFailure(GymCardProblem.expired));
      await open(tester, at: '/profile/card/link');
      await tester.enterText(codeField(), 'K7M2QX');
      await tester.pump();
      await tester.tap(find.byKey(const Key('link_submit')));
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.cardErrExpired), findsOneWidget);
      expect(find.byType(GymCardView), findsNothing);

      server.linkResult = null;
      await tester.enterText(codeField(), 'K7M2QY');
      await tester.pump();
      expect(find.text(l10nEn.cardErrExpired), findsNothing);
    });

    testWidgets('a scanned code links too', (tester) async {
      final app = await open(tester, at: '/profile/card/link');
      await tester.tap(find.byKey(const Key('link_scan')));
      await tester.pumpAndSettle();
      app.camera.scan('K7M2QX');
      await tester.pumpAndSettle();
      expect(server.linked, [testLinkCode]);
      expect(find.byType(GymCardView), findsOneWidget);
    });

    testWidgets('a scanned wrong thing is never sent', (tester) async {
      final app = await open(tester, at: '/profile/card/link');
      await tester.tap(find.byKey(const Key('link_scan')));
      await tester.pumpAndSettle();
      app.camera.scan('https://evil.example/?x=K7M2QX');
      await tester.pumpAndSettle();
      expect(server.linked, isEmpty);
      expect(find.text(l10nEn.cardErrInvalidCode), findsOneWidget);
    });

    testWidgets('an account with no email is sent to add one', (tester) async {
      await open(
        tester,
        at: '/profile/card/link',
        session: const AccountSession(isSignedIn: true, isAnonymous: true),
      );
      expect(find.byKey(const Key('link_needs_email')), findsOneWidget);
      expect(server.linked, isEmpty);
    });
  });

  group('the card', () {
    testWidgets('shows the card and raises the brightness', (tester) async {
      await open(tester, at: '/profile/card');
      expect(find.byType(GymCardView), findsOneWidget);
      expect(find.byKey(const Key('card_code128')), findsOneWidget);
      expect(find.byKey(const Key('card_qr')), findsOneWidget);
      expect(brightness.calls, ['raise']);
    });

    testWidgets('the brightness comes back when the app is left', (
      tester,
    ) async {
      await open(tester, at: '/profile/card');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(brightness.calls, ['raise', 'restore']);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(brightness.calls, ['raise', 'restore', 'raise']);
    });

    testWidgets('the brightness comes back when the page closes', (
      tester,
    ) async {
      await open(tester, at: '/profile/card');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(brightness.calls.last, 'restore');
    });

    testWidgets("no internet: the phone's copy, told as old", (tester) async {
      await cache.write(
        'g-m1',
        sampleCard(),
        savedAt: DateTime.utc(2026, 12, 14),
      );
      server.fetchResult = const Failed(NetworkFailure());
      await open(tester, at: '/profile/card');
      expect(find.text('Ahmed Samir'), findsOneWidget);
      expect(find.byKey(const Key('card_offline')), findsOneWidget);
    });

    testWidgets('no internet and no copy: an error with retry', (tester) async {
      server.fetchResult = const Failed(NetworkFailure());
      await open(tester, at: '/profile/card');
      expect(find.byKey(const Key('card_offline')), findsNothing);
      expect(find.text(l10nEn.errorNetwork), findsOneWidget);
    });

    testWidgets('not linked: offers to link, and keeps no copy', (
      tester,
    ) async {
      await cache.write(
        'g-m1',
        sampleCard(),
        savedAt: DateTime.utc(2026, 12, 14),
      );
      server.fetchResult = const Success(null);
      await open(tester, at: '/profile/card');
      expect(find.byKey(const Key('card_empty')), findsOneWidget);
      expect(await cache.read('g-m1'), isNull);
      await tester.tap(find.byKey(const Key('card_link')));
      await tester.pumpAndSettle();
      expect(find.byType(LinkView), findsOneWidget);
    });

    testWidgets('the reminders follow a fresh card, not an old copy', (
      tester,
    ) async {
      server.fetchResult = Success(
        sampleCard(endDate: DateTime.now().add(const Duration(days: 30))),
      );
      await open(tester, at: '/profile/card');
      expect(reminders.calls, contains('replace'));
    });

    testWidgets('unlink asks first, then forgets everything', (tester) async {
      await cache.write(
        'g-m1',
        sampleCard(),
        savedAt: DateTime.utc(2026, 12, 14),
      );
      await open(tester, at: '/profile/card');
      await tester.tap(find.byKey(const Key('card_unlink')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('unlink_cancel')));
      await tester.pumpAndSettle();
      expect(server.unlinked, isEmpty);

      await tester.tap(find.byKey(const Key('card_unlink')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('unlink_confirm')));
      await tester.pumpAndSettle();
      expect(server.unlinked, ['g-m1']);
      expect(await cache.read('g-m1'), isNull);
      expect(reminders.calls, contains('cancelAll'));
      expect(find.byKey(const Key('card_empty')), findsOneWidget);
    });

    testWidgets('with no gym there is nothing to ask the server', (
      tester,
    ) async {
      await open(tester, at: '/profile/card', member_: false);
      expect(server.fetched, isEmpty);
      expect(find.byKey(const Key('card_code128')), findsNothing);
    });

    testWidgets('flag off: the card page sends the member home', (
      tester,
    ) async {
      await open(tester, at: '/profile/card', flag: false);
      expect(find.byType(GymCardView), findsNothing);
    });
  });

  group('checking in', () {
    Future<GymApp> atScanner(WidgetTester tester) async {
      final app = await open(tester, at: '/profile/card');
      await tester.tap(find.byKey(const Key('card_check_in')));
      await tester.pumpAndSettle();
      return app;
    }

    testWidgets('scan the door code: "You\'re in"', (tester) async {
      final app = await atScanner(tester);
      expect(find.text(l10nEn.checkinScanTitle), findsOneWidget);
      app.camera.scan(testCheckinText);
      await tester.pumpAndSettle();
      expect(server.checkedIn, [testCheckinCode]);
      expect(find.byType(CheckinResultView), findsOneWidget);
      expect(find.text(l10nEn.checkinInTitle), findsOneWidget);
    });

    testWidgets('the screen is normal while scanning', (tester) async {
      await atScanner(tester);
      expect(brightness.calls, ['raise', 'restore']);
      await tester.tap(find.byKey(const Key('scanner_close')));
      await tester.pumpAndSettle();
      expect(brightness.calls, ['raise', 'restore', 'raise']);
    });

    testWidgets('an ended subscription is told so', (tester) async {
      server.checkInResult = const Success(CheckinResult(alreadyIn: false));
      final app = await atScanner(tester);
      app.camera.scan(testCheckinText);
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.checkinEndedTitle), findsOneWidget);
    });

    testWidgets("a code that is not the door's is never sent", (tester) async {
      final app = await atScanner(tester);
      app.camera.scan('K7M2QX');
      await tester.pumpAndSettle();
      expect(server.checkedIn, isEmpty);
      expect(find.text(l10nEn.checkinWrongTitle), findsOneWidget);
    });

    testWidgets('scan again after a wrong code', (tester) async {
      final app = await atScanner(tester);
      app.camera.scan('hello');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('checkin_primary')));
      await tester.pumpAndSettle();
      app.camera.scan(testCheckinText);
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.checkinInTitle), findsOneWidget);
    });

    testWidgets('no internet: told, and the card is one tap away', (
      tester,
    ) async {
      server.checkInResult = const Failed(NetworkFailure());
      final app = await atScanner(tester);
      app.camera.scan(testCheckinText);
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.checkinOfflineTitle), findsOneWidget);
      await tester.tap(find.byKey(const Key('checkin_primary')));
      await tester.pumpAndSettle();
      expect(find.byType(GymCardView), findsOneWidget);
    });

    testWidgets('OK closes the result', (tester) async {
      final app = await atScanner(tester);
      app.camera.scan(testCheckinText);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('checkin_primary')));
      await tester.pumpAndSettle();
      expect(find.byType(GymCardView), findsOneWidget);
    });
  });
}
