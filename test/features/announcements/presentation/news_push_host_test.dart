import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/push/push_service.dart';
import 'package:gym_tracker/core/router/app_router.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/features/announcements/presentation/news_push_host.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_role.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/gym/domain/entities/workspace.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/l10n/l10n.dart';

import '../../../helpers/gym_app.dart';
import '../../../helpers/gym_fakes.dart';
import '../../../helpers/pump_app.dart';
import '../../../helpers/push_fakes.dart';

final AppLocalizations l10nAr = lookupAppLocalizations(const Locale('ar'));

void main() {
  group('newsTargetFor', () {
    final here = member(gymId: gymA);
    final other = member(
      id: 'm2',
      gymId: '33333333-3333-4333-8333-333333333333',
    );

    test('the gym the news screen shows now: straight to the list', () {
      final target = newsTargetFor(
        gymA,
        currentGymId: gymA,
        memberships: [here, other],
      );
      expect(target.open, NewsOpen.news);
    });

    test('another gym where the member trains: switch, then the list', () {
      final target = newsTargetFor(
        other.gym.id,
        currentGymId: gymA,
        memberships: [here, other],
      );
      expect(target.open, NewsOpen.switchThenNews);
      expect(target.membershipId, 'm2');
    });

    test("a gym that is not the member's: Profile", () {
      final target = newsTargetFor(
        '44444444-4444-4444-8444-444444444444',
        currentGymId: gymA,
        memberships: [here, other],
      );
      expect(target.open, NewsOpen.profile);
      expect(target.membershipId, isNull);
    });

    test('an ended membership or another role does not count', () {
      final ended = member(
        id: 'm3',
        gymId: 'ffffffff-ffff-4fff-8fff-ffffffffffff',
        status: MembershipStatus.ended,
      );
      final captain = member(
        id: 'm4',
        gymId: 'eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee',
        role: GymRole.captain,
      );
      for (final m in [ended, captain]) {
        expect(
          newsTargetFor(m.gym.id, currentGymId: null, memberships: [m]).open,
          NewsOpen.profile,
        );
      }
    });

    test('no current gym and no memberships: Profile', () {
      expect(
        newsTargetFor(gymA, currentGymId: null, memberships: const []).open,
        NewsOpen.profile,
      );
    });
  });

  group('coachJoinedMembershipFor', () {
    final coach = member(id: 'mc', gymId: gymA);

    test('the active trainee membership of that space', () {
      expect(coachJoinedMembershipFor(gymA, [coach]), 'mc');
    });

    test('left, ended, another role or another space: null', () {
      final ended = member(
        id: 'm3',
        gymId: gymA,
        status: MembershipStatus.ended,
      );
      final captain = member(id: 'm4', gymId: gymA, role: GymRole.captain);
      expect(coachJoinedMembershipFor(gymA, [ended, captain]), isNull);
      expect(
        coachJoinedMembershipFor('44444444-4444-4444-8444-444444444444', [
          coach,
        ]),
        isNull,
      );
      expect(coachJoinedMembershipFor(gymA, const []), isNull);
    });
  });

  group('a coach_joined tap', () {
    const tap = PushNewsTap(
      gymId: gymA,
      announcementId: annA,
      kind: PushTapKind.coachJoined,
    );

    Future<GymApp> open(
      WidgetTester tester,
      FakePushService push,
      List<Membership> memberships,
    ) async {
      final app = GymApp(session: emailSession);
      // The phone does not know the acceptance yet: it comes with the refresh.
      app.gyms.membershipsResult = Success(memberships);
      await app.pump(
        tester,
        at: AppRoutes.gymNews,
        overrides: [pushServiceProvider.overrideWithValue(push)],
        appBuilder: (context, child) => NewsPushHost(child: child!),
      );
      push.tapController.add(tap);
      await tester.pumpAndSettle();
      return app;
    }

    String path() => appRouter.routeInformationProvider.value.uri.path;

    testWidgets('refreshes, switches to the coach space and opens home', (
      tester,
    ) async {
      final push = FakePushService();
      final app = await open(tester, push, [member(gymId: gymA)]);
      expect(app.local.workspace, const GymWorkspace('m1'));
      expect(path(), AppRoutes.home);
    });

    testWidgets('no such membership: Profile', (tester) async {
      final push = FakePushService();
      final app = await open(tester, push, const []);
      expect(app.local.workspace, isNot(isA<GymWorkspace>()));
      expect(path(), AppRoutes.profile);
    });
  });

  group('NewsPushHost', () {
    testWidgets("registers again at start, in the app's language", (
      tester,
    ) async {
      final push = FakePushService();
      await tester.pumpApp(
        ProviderScope(
          overrides: [pushServiceProvider.overrideWithValue(push)],
          child: const NewsPushHost(child: SizedBox()),
        ),
        locale: const Locale('ar'),
      );
      await tester.pump();
      expect(push.calls, ['refresh:ar']);
      expect(push.texts?.channelName, l10nAr.newsPushChannel);
    });

    testWidgets('a phone without push is left alone', (tester) async {
      final push = FakePushService(available: false);
      await tester.pumpApp(
        ProviderScope(
          overrides: [pushServiceProvider.overrideWithValue(push)],
          child: const NewsPushHost(child: SizedBox()),
        ),
      );
      await tester.pump();
      expect(push.calls, isEmpty);
    });
  });
}
