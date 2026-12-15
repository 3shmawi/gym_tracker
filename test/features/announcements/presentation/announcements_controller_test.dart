import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/announcements/data/prefs_announcements_seen.dart';
import 'package:gym_tracker/features/announcements/presentation/announcements_controller.dart';
import 'package:gym_tracker/features/announcements/presentation/announcements_providers.dart';
import 'package:gym_tracker/features/gym/data/repositories/in_memory_gym_local_repository.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_role.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/gym/domain/entities/workspace.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';

import '../../../helpers/gym_fakes.dart';
import '../fakes.dart';

void main() {
  late FakeAnnouncementsRepository server;
  late InMemoryAnnouncementsSeen seen;

  ProviderContainer container({List<Membership>? memberships}) {
    final all = memberships ?? [member()];
    final c = ProviderContainer(
      overrides: <Override>[
        announcementsRepositoryProvider.overrideWithValue(server),
        announcementsSeenProvider.overrideWithValue(seen),
        accountRepositoryProvider.overrideWithValue(
          FakeAccountRepository(emailSession),
        ),
        gymLocalRepositoryProvider.overrideWithValue(
          InMemoryGymLocalRepository(
            workspace: const GymWorkspace('m1'),
            memberships: all,
          ),
        ),
        gymRepositoryProvider.overrideWithValue(
          FakeGymRepository(memberships: Success(all)),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  setUp(() {
    server = FakeAnnouncementsRepository();
    seen = InMemoryAnnouncementsSeen();
  });

  group('announcementsControllerProvider', () {
    test('loads the gym news and marks it seen', () async {
      server.result = Success([news('a')]);
      final c = container();
      await c.read(gymControllerProvider.future);
      final sub = c.listen(announcementsControllerProvider, (_, _) {});
      final load = await c.read(announcementsControllerProvider.future);
      expect(load.items.single.id, 'a');
      expect(load.fromMemory, isFalse);
      expect(server.fetched.single, isNotEmpty);
      expect(await seen.read(server.fetched.single), isNotNull);
      sub.close();
    });

    test('the dot clears once the list was opened', () async {
      server.result = Success([news('a')]);
      final c = container();
      await c.read(gymControllerProvider.future);
      final dot = c.listen(unreadAnnouncementsProvider, (_, _) {});
      expect(await c.read(unreadAnnouncementsProvider.future), isTrue);
      final list = c.listen(announcementsControllerProvider, (_, _) {});
      await c.read(announcementsControllerProvider.future);
      expect(await c.read(unreadAnnouncementsProvider.future), isFalse);
      list.close();
      dot.close();
    });

    test('a captain (no trainee gym): no dot, not found', () async {
      server.result = Success([news('a')]);
      final c = container(memberships: [member(role: GymRole.captain)]);
      await c.read(gymControllerProvider.future);
      expect(await c.read(unreadAnnouncementsProvider.future), isFalse);
      final sub = c.listen(announcementsControllerProvider, (_, _) {});
      await expectLater(
        c.read(announcementsControllerProvider.future),
        throwsA(isA<NotFoundFailure>()),
      );
      sub.close();
      expect(server.fetched, isEmpty);
    });

    test('a failure with nothing in memory is an error', () async {
      server.result = newsOffline;
      final c = container();
      await c.read(gymControllerProvider.future);
      final sub = c.listen(announcementsControllerProvider, (_, _) {});
      await expectLater(
        c.read(announcementsControllerProvider.future),
        throwsA(isA<NetworkFailure>()),
      );
      sub.close();
    });
  });
}
