import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/router/app_router.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/announcements/presentation/announcements_providers.dart';
import 'package:gym_tracker/features/gym/domain/entities/account_session.dart';
import 'package:gym_tracker/features/gym/domain/entities/workspace.dart';
import 'package:gym_tracker/features/gym/presentation/gym_sync.dart';
import 'package:gym_tracker/features/gym_card/data/prefs_gym_card_cache.dart';
import 'package:gym_tracker/features/gym_card/presentation/gym_card_providers.dart';
import 'package:gym_tracker/features/gym_requests/presentation/gym_requests_providers.dart';

import '../../../helpers/gym_app.dart';
import '../../../helpers/gym_fakes.dart';
import '../../../helpers/plan_sync_fakes.dart';
import '../../announcements/fakes.dart' as news_fakes;
import '../../gym_card/fakes.dart' as card;
import '../../gym_requests/fakes.dart' as requests;

const _signedIn = AccountSession(isSignedIn: true, email: 'a@b.co');

/// Pull down on each gym screen: the screen keeps its data, asks again, and
/// shows the new answer (docs/designs/realtime.md, "Always, even without the
/// socket").
void main() {
  late card.FakeGymCardRepository cardServer;
  late requests.FakeGymRequestsRepository requestsServer;
  late news_fakes.FakeAnnouncementsRepository newsServer;
  late FakePlanServer planServer;

  setUp(() {
    cardServer = card.FakeGymCardRepository();
    requestsServer = requests.FakeGymRequestsRepository();
    newsServer = news_fakes.FakeAnnouncementsRepository();
    planServer = FakePlanServer();
  });

  Future<GymApp> open(WidgetTester tester, String at) async {
    appRouter.go(AppRoutes.home);
    final app = GymApp(session: _signedIn);
    app.gyms.membershipsResult = Success([member()]);
    app.local.workspace = const GymWorkspace('m1');
    FeatureFlags.overrides[Flags.gymCard] = true;
    FeatureFlags.overrides[Flags.gymRequests] = true;
    await app.pump(
      tester,
      at: at,
      overrides: [
        gymCardRepositoryProvider.overrideWithValue(cardServer),
        gymCardCacheProvider.overrideWithValue(InMemoryGymCardCache()),
        gymCardRemindersProvider.overrideWithValue(card.FakeReminders()),
        screenBrightnessProvider.overrideWithValue(card.FakeBrightness()),
        gymRequestsRepositoryProvider.overrideWithValue(requestsServer),
        announcementsRepositoryProvider.overrideWithValue(newsServer),
        announcementsSeenProvider.overrideWithValue(news_fakes.FakeSeen()),
        gymPlanRepositoryProvider.overrideWithValue(planServer),
        gymPlanStoreProvider.overrideWithValue(MemoryPlanStore()),
      ],
    );
    return app;
  }

  /// Pulls the first list down, far enough to trigger the refresh.
  Future<void> pull(WidgetTester tester) async {
    await tester.fling(
      find.byType(Scrollable).first,
      const Offset(0, 400),
      1000,
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }

  testWidgets('gym card: pulling asks again and shows the new card', (
    tester,
  ) async {
    await open(tester, AppRoutes.gymCard);
    expect(find.text('Ahmed Samir'), findsOneWidget);
    final before = cardServer.fetched.length;

    cardServer.fetchResult = Success(card.sampleCard(name: 'Ahmed Renewed'));
    await pull(tester);

    expect(cardServer.fetched.length, before + 1);
    expect(find.text('Ahmed Renewed'), findsOneWidget);
    expect(find.text('Ahmed Samir'), findsNothing);
  });

  testWidgets('gym card: while it asks, the card stays (no spinner)', (
    tester,
  ) async {
    await open(tester, AppRoutes.gymCard);
    cardServer.hold = Completer<void>();
    await tester.fling(
      find.byType(Scrollable).first,
      const Offset(0, 400),
      1000,
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Ahmed Samir'), findsOneWidget);
    expect(find.byType(LoadingView), findsNothing);
    cardServer.hold!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Ahmed Samir'), findsOneWidget);
  });

  testWidgets('gym card: a refresh that fails keeps the card on screen', (
    tester,
  ) async {
    await open(tester, AppRoutes.gymCard);
    cardServer.fetchResult = offline;
    await pull(tester);
    // The phone's copy of the same card is not "new": nothing changes, no
    // error page.
    expect(find.text('Ahmed Samir'), findsOneWidget);
  });

  testWidgets('my requests: pulling asks again and shows the new list', (
    tester,
  ) async {
    await open(tester, AppRoutes.gymCardRequests);
    expect(find.byKey(const Key('requests_empty')), findsOneWidget);
    final before = requestsServer.listed.length;

    requestsServer.listResult = Success([requests.sampleRequest('r1')]);
    await pull(tester);

    expect(requestsServer.listed.length, before + 1);
    expect(find.byKey(const Key('requests_empty')), findsNothing);
  });

  testWidgets('gym news: pulling asks again and shows the new item', (
    tester,
  ) async {
    await open(tester, AppRoutes.gymNews);
    expect(find.byKey(const Key('news_empty')), findsOneWidget);
    final before = newsServer.fetched.length;

    newsServer.result = Success([news_fakes.news('n1')]);
    await pull(tester);

    expect(newsServer.fetched.length, before + 1);
    expect(find.text('Closed on Friday'), findsOneWidget);
  });

  testWidgets('plan: pulling asks the gym for the plan', (tester) async {
    await open(tester, AppRoutes.plan);
    final before = planServer.fetches;
    await pull(tester);
    expect(planServer.fetches, greaterThan(before));
  });

  testWidgets('home: a gym member pulling asks the gym for the plan', (
    tester,
  ) async {
    await open(tester, AppRoutes.home);
    final before = planServer.fetches;
    await pull(tester);
    expect(planServer.fetches, greaterThan(before));
  });

  testWidgets('a solo member has nothing to pull on the plan', (tester) async {
    appRouter.go(AppRoutes.home);
    final app = GymApp();
    await app.pump(
      tester,
      at: AppRoutes.plan,
      overrides: [
        gymPlanRepositoryProvider.overrideWithValue(planServer),
        gymPlanStoreProvider.overrideWithValue(MemoryPlanStore()),
      ],
    );
    expect(find.byType(RefreshIndicator), findsNothing);
  });
}
