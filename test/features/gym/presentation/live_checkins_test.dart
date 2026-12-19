import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/data/repositories/in_memory_gym_local_repository.dart';
import 'package:gym_tracker/features/gym/domain/entities/checkin.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_signal.dart';
import 'package:gym_tracker/features/gym/domain/entities/workspace.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_providers.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym/presentation/live_updates.dart';

import '../../../helpers/gym_fakes.dart';

class _CountingState extends CheckinStateController {
  new(super.membershipId);

  static int builds = 0;
  static int refreshes = 0;

  @override
  Future<CheckinState> build() async {
    builds++;
    return openCheckinState();
  }

  @override
  Future<void> refresh() async => refreshes++;
}

class _CountingPage extends CheckinPageController {
  new(super.membershipId);

  static int builds = 0;
  static int refreshes = 0;

  @override
  Future<CheckinPageData> build() async {
    builds++;
    return CheckinPageData(
      state: openCheckinState(),
      past: const [],
      form: const CheckinForm(),
    );
  }

  @override
  Future<void> refresh() async => refreshes++;
}

void main() {
  ProviderContainer container({required bool inCoachSpace}) {
    final all = [member(gymId: 'g1'), coachMember()];
    final c = ProviderContainer(
      overrides: <Override>[
        checkinStateControllerProvider.overrideWith2(_CountingState.new),
        checkinPageControllerProvider.overrideWith2(_CountingPage.new),
        accountRepositoryProvider.overrideWithValue(
          FakeAccountRepository(emailSession),
        ),
        gymLocalRepositoryProvider.overrideWithValue(
          InMemoryGymLocalRepository(
            workspace: GymWorkspace(inCoachSpace ? 'cm1' : 'm1'),
            memberships: all,
          ),
        ),
        gymRepositoryProvider.overrideWithValue(
          FakeGymRepository(memberships: Success(all)),
        ),
        liveRefreshDebounceProvider.overrideWithValue(
          const Duration(milliseconds: 40),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  setUp(() {
    _CountingState.builds = _CountingState.refreshes = 0;
    _CountingPage.builds = _CountingPage.refreshes = 0;
  });

  Future<void> settle([int ms = 150]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  test('the wire word is `checkins`', () {
    expect(GymSignal.fromKind('checkins'), GymSignal.checkins);
  });

  test(
    'a checkins signal refreshes the open card row and the open screen',
    () async {
      final c = container(inCoachSpace: true);
      await c.read(gymControllerProvider.future);
      c
        ..listen(checkinStateControllerProvider('cm1'), (_, _) {})
        ..listen(checkinPageControllerProvider('cm1'), (_, _) {});
      await settle(20);
      c.read(liveRefreshProvider)
        ..onSignal(GymSignal.checkins)
        ..onSignal(GymSignal.checkins)
        ..onSignal(GymSignal.checkins);
      await settle();
      expect(_CountingState.refreshes, 1, reason: 'three signals, one read');
      expect(_CountingPage.refreshes, 1);
    },
  );

  test('screens that are not open are not built for it', () async {
    final c = container(inCoachSpace: true);
    await c.read(gymControllerProvider.future);
    c.read(liveRefreshProvider).onSignal(GymSignal.checkins);
    await settle();
    expect(_CountingState.builds + _CountingState.refreshes, 0);
    expect(_CountingPage.builds + _CountingPage.refreshes, 0);
  });

  test('outside a coach space nothing is read', () async {
    final c = container(inCoachSpace: false);
    await c.read(gymControllerProvider.future);
    c.listen(checkinStateControllerProvider('cm1'), (_, _) {});
    await settle(20);
    c.read(liveRefreshProvider).onSignal(GymSignal.checkins);
    await settle();
    expect(_CountingState.refreshes, 0);
  });

  test(
    'coming back to the app reads the open check-in screens again',
    () async {
      final c = container(inCoachSpace: true);
      await c.read(gymControllerProvider.future);
      c.listen(checkinStateControllerProvider('cm1'), (_, _) {});
      await settle(20);
      c.read(liveRefreshProvider).refreshScreens();
      await settle(20);
      expect(_CountingState.refreshes, 1);
      expect(_CountingPage.builds, 0);
    },
  );
}
