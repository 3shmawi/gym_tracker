import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/announcements/presentation/news_push_host.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_role.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/l10n/l10n.dart';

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
