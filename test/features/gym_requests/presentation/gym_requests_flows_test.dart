import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/push/push_service.dart';
import 'package:gym_tracker/core/router/app_router.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/core/ui/app_toast.dart';
import 'package:gym_tracker/features/announcements/presentation/news_push_host.dart';
import 'package:gym_tracker/features/gym/domain/entities/account_session.dart';
import 'package:gym_tracker/features/gym/domain/entities/workspace.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym_card/data/prefs_gym_card_cache.dart';
import 'package:gym_tracker/features/gym_card/presentation/card_view.dart';
import 'package:gym_tracker/features/gym_card/presentation/gym_card_providers.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/member_request.dart';
import 'package:gym_tracker/features/gym_requests/presentation/freeze_view.dart';
import 'package:gym_tracker/features/gym_requests/presentation/gym_requests_providers.dart';
import 'package:gym_tracker/features/gym_requests/presentation/renew_view.dart';
import 'package:gym_tracker/features/gym_requests/presentation/requests_view.dart';

import '../../../helpers/gym_app.dart';
import '../../../helpers/gym_fakes.dart';
import '../../../helpers/pump_app.dart';
import '../../../helpers/push_fakes.dart';
import '../../gym_card/fakes.dart' as card;
import '../fakes.dart';

const _signedIn = AccountSession(isSignedIn: true, email: 'a@b.co');

/// The member's journey through renew, freeze and My requests, with fake
/// servers and the real screens, router and controllers.
void main() {
  late FakeGymRequestsRepository server;
  late card.FakeGymCardRepository cardServer;
  late List<Uri> opened;
  late FakePushService push;

  setUp(() {
    server = FakeGymRequestsRepository();
    cardServer = card.FakeGymCardRepository();
    opened = [];
    push = FakePushService();
  });

  Future<GymApp> open(
    WidgetTester tester, {
    String at = '/profile/card',
    bool flag = true,
    bool cardFlag = true,
    bool second = false,
  }) async {
    // The router is global: start each test away from the last one's page.
    appRouter.go(AppRoutes.home);
    final app = GymApp(session: _signedIn);
    app.gyms.membershipsResult = Success([
      member(gymId: gymA),
      if (second)
        member(
          id: 'm2',
          gym: 'Other Gym',
          gymId: '33333333-3333-4333-8333-333333333333',
        ),
    ]);
    app.local.workspace = const GymWorkspace('m1');
    FeatureFlags.overrides[Flags.gymCard] = cardFlag;
    FeatureFlags.overrides[Flags.gymRequests] = flag;
    await app.pump(
      tester,
      at: at,
      appBuilder: (context, child) =>
          NewsPushHost(child: child ?? const SizedBox.shrink()),
      overrides: [
        gymCardRepositoryProvider.overrideWithValue(cardServer),
        gymCardCacheProvider.overrideWithValue(InMemoryGymCardCache()),
        gymCardRemindersProvider.overrideWithValue(card.FakeReminders()),
        screenBrightnessProvider.overrideWithValue(card.FakeBrightness()),
        gymRequestsRepositoryProvider.overrideWithValue(server),
        urlOpenerProvider.overrideWithValue((uri) async {
          opened.add(uri);
          return true;
        }),
        pushServiceProvider.overrideWithValue(push),
      ],
    );
    return app;
  }

  Finder field(String key) => find.descendant(
    of: find.byKey(Key(key)),
    matching: find.byType(TextField),
  );

  Future<void> type(WidgetTester tester, String key, String text) async {
    await tester.scrollUntilVisible(
      field(key),
      120,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(field(key), text);
    await tester.pump();
  }

  /// The card is a long list that builds lazily: go to its end, where the
  /// requests are, before looking for them (or for their absence).
  Future<void> toEnd(WidgetTester tester) async {
    await tester.drag(find.byType(ListView).first, const Offset(0, -3000));
    await tester.pumpAndSettle();
  }

  Future<void> toPay(
    WidgetTester tester, {
    String package = 'p-quarter',
  }) async {
    await toEnd(tester);
    await tester.tap(find.byKey(const Key('card_renew')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('renew_package_$package')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('renew_continue')));
    await tester.pumpAndSettle();
  }

  group('the buttons on the card', () {
    testWidgets('both show when the flag and the gym allow them', (
      tester,
    ) async {
      await open(tester);
      await toEnd(tester);
      expect(find.byKey(const Key('card_renew')), findsOneWidget);
      expect(find.byKey(const Key('card_freeze')), findsOneWidget);
      expect(find.byKey(const Key('card_my_requests')), findsOneWidget);
      expect(server.optionsAsked, [gymA]);
    });

    testWidgets('flag off: nothing, and the server is not asked', (
      tester,
    ) async {
      await open(tester, flag: false);
      await toEnd(tester);
      expect(find.byType(GymCardView), findsOneWidget);
      expect(find.byKey(const Key('card_requests')), findsNothing);
      expect(server.optionsAsked, isEmpty);
    });

    testWidgets('renew needs the switch, a way to pay and a package', (
      tester,
    ) async {
      for (final options in [
        sampleOptions(renew: false),
        sampleOptions(instapay: null, wallet: null),
        sampleOptions(packages: const []),
      ]) {
        server.optionsResult = Success(options);
        await open(tester);
        await toEnd(tester);
        expect(find.byKey(const Key('card_renew')), findsNothing);
        expect(find.byKey(const Key('card_freeze')), findsOneWidget);
      }
    });

    testWidgets('freeze needs its own switch', (tester) async {
      server.optionsResult = Success(sampleOptions(freeze: false));
      await open(tester);
      await toEnd(tester);
      expect(find.byKey(const Key('card_renew')), findsOneWidget);
      expect(find.byKey(const Key('card_freeze')), findsNothing);
    });

    testWidgets('neither allowed, or the server unreachable: no section', (
      tester,
    ) async {
      server.optionsResult = Success(
        sampleOptions(renew: false, freeze: false),
      );
      await open(tester);
      await toEnd(tester);
      expect(find.byKey(const Key('card_requests')), findsNothing);
      server.optionsResult = const Failed(NetworkFailure());
      await open(tester);
      await toEnd(tester);
      expect(find.byKey(const Key('card_requests')), findsNothing);
      expect(find.byType(GymCardView), findsOneWidget);
    });
  });

  group('renew by transfer', () {
    testWidgets('the whole journey sends one request and shows it', (
      tester,
    ) async {
      server.listResult = Success([sampleRequest('r-new')]);
      await open(tester);
      await toPay(tester);
      expect(find.text('Pay 900.50 EGP'), findsOneWidget);

      await tester.tap(find.byKey(const Key('renew_method_wallet')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('renew_paid')));
      await tester.pumpAndSettle();
      await type(tester, 'renew_payer', 'Ahmed Samir');
      await type(tester, 'renew_reference', 'AB-12');
      await tester.tap(find.byKey(const Key('renew_send')));
      await tester.pumpAndSettle();

      final sent = server.renewals.single;
      expect(sent.gymId, gymA);
      expect(sent.input.packageId, 'p-quarter');
      expect(sent.input.payer, 'Ahmed Samir');
      expect(sent.input.reference, 'AB-12');
      expect(find.byKey(const Key('request_done')), findsOneWidget);

      await tester.tap(find.byKey(const Key('request_see')));
      await tester.pumpAndSettle();
      expect(find.byType(RequestsView), findsOneWidget);
      expect(find.byKey(const Key('request_r-new')), findsOneWidget);
    });

    testWidgets('Done goes back to the card', (tester) async {
      await open(tester);
      await toPay(tester);
      await tester.tap(find.byKey(const Key('renew_method_instapay')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('renew_paid')));
      await tester.pumpAndSettle();
      await type(tester, 'renew_payer', 'Ahmed');
      await tester.tap(find.byKey(const Key('renew_send')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('request_done_button')));
      await tester.pumpAndSettle();
      expect(find.byType(GymCardView), findsOneWidget);
      expect(find.byType(RenewView), findsNothing);
    });

    testWidgets('a server refusal is told in words and the form stays', (
      tester,
    ) async {
      server.createResult = refused(MemberRequestProblem.limitOpen);
      await open(tester);
      await toPay(tester);
      await tester.tap(find.byKey(const Key('renew_method_instapay')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('renew_paid')));
      await tester.pumpAndSettle();
      await type(tester, 'renew_payer', 'Ahmed');
      await tester.tap(find.byKey(const Key('renew_send')));
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.reqErrLimitOpen), findsOneWidget);
      expect(find.byKey(const Key('renew_send')), findsOneWidget);
      expect(find.byKey(const Key('request_done')), findsNothing);
    });

    testWidgets('a hostile payer never reaches the server', (tester) async {
      await open(tester);
      await toPay(tester);
      await tester.tap(find.byKey(const Key('renew_paid')));
      await tester.pumpAndSettle();
      await type(tester, 'renew_payer', '\u202E\u200F');
      await type(
        tester,
        'renew_reference',
        "x'; DROP TABLE member_requests;--",
      );
      await tester.tap(find.byKey(const Key('renew_send')));
      await tester.pump();
      expect(server.renewals, isEmpty);
    });

    testWidgets('only an ipn.eg link opens, in the browser', (tester) async {
      server.optionsResult = Success(
        sampleOptions(instapay: 'https://ipn.eg/S/iron/abc'),
      );
      await open(tester);
      await toPay(tester);
      await tester.tap(find.byKey(const Key('renew_open_link')));
      await tester.pump();
      expect(opened.single.toString(), 'https://ipn.eg/S/iron/abc');
    });

    testWidgets('a look-alike link is text only: nothing opens', (
      tester,
    ) async {
      for (final link in [
        'https://ipn.eg.evil.com/x',
        'http://ipn.eg',
        'https://evil.com/ipn.eg',
      ]) {
        server.optionsResult = Success(sampleOptions(instapay: link));
        await open(tester);
        await toPay(tester);
        expect(find.byKey(const Key('renew_open_link')), findsNothing);
        expect(find.text(link), findsOneWidget);
      }
      expect(opened, isEmpty);
    });

    testWidgets('copy puts the value on the clipboard', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await open(tester);
      await toPay(tester);
      await tester.tap(find.byKey(const Key('renew_copy_wallet')));
      await tester.pump();
      expect(copied, '01012345678');
      AppToast.dismiss();
    });
  });

  group('ask to freeze', () {
    testWidgets('sends the reason and shows the result', (tester) async {
      await open(tester);
      await toEnd(tester);
      await tester.tap(find.byKey(const Key('card_freeze')));
      await tester.pumpAndSettle();
      expect(find.byType(FreezeView), findsOneWidget);
      await tester.enterText(field('freeze_reason'), 'Travel for work');
      await tester.pump();
      await tester.tap(find.byKey(const Key('freeze_send')));
      await tester.pumpAndSettle();
      expect(server.freezes.single, (gymId: gymA, reason: 'Travel for work'));
      expect(find.byKey(const Key('request_done')), findsOneWidget);
    });

    testWidgets('not active: told in words', (tester) async {
      server.createResult = refused(MemberRequestProblem.notActive);
      await open(tester);
      await toEnd(tester);
      await tester.tap(find.byKey(const Key('card_freeze')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('freeze_send')));
      await tester.pumpAndSettle();
      expect(find.text(l10nEn.reqErrNotActive), findsOneWidget);
    });
  });

  group('my requests', () {
    testWidgets('opens from the card and lists the requests', (tester) async {
      server.listResult = Success([
        sampleRequest('r1'),
        sampleRequest('r2', status: RequestStatus.accepted),
      ]);
      await open(tester);
      await toEnd(tester);
      await tester.tap(find.byKey(const Key('card_my_requests')));
      await tester.pumpAndSettle();
      expect(find.byType(RequestsView), findsOneWidget);
      expect(server.listed, [gymA]);
      expect(find.byKey(const Key('request_r1')), findsOneWidget);
      expect(find.text(l10nEn.reqWaitingDesk), findsOneWidget);
    });

    testWidgets('cancel asks first, then withdraws and reloads', (
      tester,
    ) async {
      server.listResult = Success([sampleRequest('r1')]);
      await open(tester, at: '/profile/card/requests');
      await tester.tap(find.byKey(const Key('request_cancel_r1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('request_cancel_keep')));
      await tester.pumpAndSettle();
      expect(server.cancelled, isEmpty);

      server.listResult = Success([
        sampleRequest('r1', status: RequestStatus.cancelled),
      ]);
      await tester.tap(find.byKey(const Key('request_cancel_r1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('request_cancel_confirm')));
      await tester.pumpAndSettle();
      expect(server.cancelled, ['r1']);
      expect(find.byKey(const Key('request_cancel_r1')), findsNothing);
      expect(find.text(l10nEn.reqStatusCancelled), findsOneWidget);
    });

    testWidgets('empty and offline', (tester) async {
      await open(tester, at: '/profile/card/requests');
      expect(find.byKey(const Key('requests_empty')), findsOneWidget);
      server.listResult = requestsOffline;
      await open(tester, at: '/profile/card/requests');
      expect(find.text(l10nEn.errorNetwork), findsOneWidget);
    });

    testWidgets('the route is behind the flag: off, it opens the card', (
      tester,
    ) async {
      await open(tester, at: '/profile/card/requests', flag: false);
      expect(find.byType(RequestsView), findsNothing);
      expect(find.byType(GymCardView), findsOneWidget);
    });
  });

  group('a tap on the push', () {
    const requestId = '55555555-5555-4555-8555-555555555555';
    PushNewsTap tapFor(String gym) => PushNewsTap(
      gymId: gym,
      announcementId: requestId,
      kind: PushTapKind.memberRequest,
    );

    testWidgets('opens My requests of the gym the member is in', (
      tester,
    ) async {
      server.listResult = Success([sampleRequest('r1')]);
      await open(tester, at: '/profile');
      push.tapController.add(tapFor(gymA));
      await tester.pumpAndSettle();
      expect(find.byType(RequestsView), findsOneWidget);
    });

    testWidgets('another gym of the member: switches, then My requests', (
      tester,
    ) async {
      const other = '33333333-3333-4333-8333-333333333333';
      server.listResult = Success([sampleRequest('r1')]);
      await open(tester, at: '/profile', second: true);
      push.tapController.add(tapFor(other));
      await tester.pumpAndSettle();
      expect(find.byType(RequestsView), findsOneWidget);
      expect(server.listed.last, other);
    });

    testWidgets("a gym that is not the member's: Profile", (tester) async {
      await open(tester, at: '/profile');
      push.tapController.add(tapFor('44444444-4444-4444-8444-444444444444'));
      await tester.pumpAndSettle();
      expect(find.byType(RequestsView), findsNothing);
      expect(
        appRouter.routerDelegate.currentConfiguration.uri.path,
        '/profile',
      );
    });

    testWidgets('a news tap still opens the news', (tester) async {
      await open(tester, at: '/profile');
      push.tapController.add(
        const PushNewsTap(gymId: gymA, announcementId: annA),
      );
      await tester.pumpAndSettle();
      expect(
        appRouter.routerDelegate.currentConfiguration.uri.path,
        '/profile/news',
      );
    });
  });
}
