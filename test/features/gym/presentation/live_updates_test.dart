import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/announcements/presentation/announcements_controller.dart';
import 'package:gym_tracker/features/body/presentation/body_sync.dart';
import 'package:gym_tracker/features/gym/data/repositories/in_memory_gym_local_repository.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_signal.dart';
import 'package:gym_tracker/features/gym/domain/entities/workspace.dart';
import 'package:gym_tracker/features/gym/domain/repositories/signal_source.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym/presentation/gym_sync.dart';
import 'package:gym_tracker/features/gym/presentation/live_updates.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/gym_card.dart';
import 'package:gym_tracker/features/gym_card/presentation/card_controller.dart';
import 'package:gym_tracker/features/gym_requests/presentation/requests_controller.dart';

import '../../../helpers/gym_fakes.dart';

class _CountingCard extends GymCardController {
  static int refreshes = 0;
  static int builds = 0;

  @override
  Future<CardLoad> build() async {
    builds++;
    return const CardLoad.notLinked();
  }

  @override
  Future<void> refresh() async => refreshes++;
}

class _CountingRequests extends MyRequestsController {
  static int refreshes = 0;
  static int builds = 0;

  @override
  Future<RequestsLoad> build() async {
    builds++;
    return const RequestsLoad(items: []);
  }

  @override
  Future<void> refresh() async => refreshes++;
}

class _CountingNews extends AnnouncementsController {
  static int refreshes = 0;
  static int builds = 0;

  @override
  Future<NewsLoad> build() async {
    builds++;
    return const NewsLoad(items: []);
  }

  @override
  Future<void> refresh() async => refreshes++;
}

class _CountingSync extends GymSync {
  // The base class names its parameter `_ref`; a private name can not be used.
  // ignore: matching_super_parameters
  new(super.ref);

  static int plans = 0;

  @override
  Future<void> syncPlan() async => plans++;
}

class _CountingBody extends BodySync {
  // The base class names its parameter `_ref`; a private name can not be used.
  // ignore: matching_super_parameters
  new(super.ref);

  static int runs = 0;

  @override
  Future<void> run() async => runs++;
}

class _FakeSource implements SignalSource {
  final controller = StreamController<GymSignal>.broadcast();
  final calls = <String>[];

  @override
  Stream<GymSignal> get signals => controller.stream;

  @override
  Future<void> join({required Set<String> gymIds}) async {
    calls.add('join ${(gymIds.toList()..sort()).join(',')}');
  }

  @override
  Future<void> leave() async => calls.add('leave');
}

/// A way to hand a real `Ref` to `LiveRefresh`.
final _refProvider = Provider<Ref>((ref) => ref);

void main() {
  late FakeGymRepository gyms;

  ProviderContainer container({
    _FakeSource? source,
    Duration debounce = const Duration(seconds: 1),
  }) {
    final all = [member(gymId: 'g1')];
    gyms = FakeGymRepository(memberships: Success(all));
    final c = ProviderContainer(
      overrides: <Override>[
        gymCardControllerProvider.overrideWith(_CountingCard.new),
        myRequestsControllerProvider.overrideWith(_CountingRequests.new),
        announcementsControllerProvider.overrideWith(_CountingNews.new),
        gymSyncProvider.overrideWith(_CountingSync.new),
        bodySyncProvider.overrideWith(_CountingBody.new),
        accountRepositoryProvider.overrideWithValue(
          FakeAccountRepository(emailSession),
        ),
        gymLocalRepositoryProvider.overrideWithValue(
          InMemoryGymLocalRepository(
            workspace: const GymWorkspace('m1'),
            memberships: all,
          ),
        ),
        gymRepositoryProvider.overrideWithValue(gyms),
        if (source != null) signalSourceProvider.overrideWithValue(source),
        liveRefreshDebounceProvider.overrideWithValue(debounce),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  setUp(() {
    _CountingCard.refreshes = _CountingCard.builds = 0;
    _CountingRequests.refreshes = _CountingRequests.builds = 0;
    _CountingNews.refreshes = _CountingNews.builds = 0;
    _CountingSync.plans = 0;
    _CountingBody.runs = 0;
  });

  Future<void> settle([int ms = 200]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  const quick = Duration(milliseconds: 60);

  group('LiveRefresh', () {
    test('three quick card signals make one refresh', () async {
      final c = container(debounce: quick)
        ..listen(gymCardControllerProvider, (_, _) {});
      await settle(10);
      final refresh = c.read(liveRefreshProvider)..onSignal(GymSignal.card);
      await settle(20);
      refresh.onSignal(GymSignal.card);
      await settle(20);
      refresh.onSignal(GymSignal.card);
      // Each signal restarts the wait: nothing yet.
      await settle(40);
      expect(_CountingCard.refreshes, 0);
      await settle();
      expect(_CountingCard.refreshes, 1);
      await settle();
      expect(_CountingCard.refreshes, 1);
    });

    test('each kind has its own timer and its own refresh', () async {
      final c = container(debounce: quick)
        ..listen(gymCardControllerProvider, (_, _) {})
        ..listen(myRequestsControllerProvider, (_, _) {})
        ..listen(announcementsControllerProvider, (_, _) {});
      await settle(10);
      c.read(liveRefreshProvider)
        ..onSignal(GymSignal.card)
        ..onSignal(GymSignal.requests)
        ..onSignal(GymSignal.news)
        ..onSignal(GymSignal.plan);
      await settle();
      expect(_CountingCard.refreshes, 1);
      expect(_CountingRequests.refreshes, 1);
      expect(_CountingNews.refreshes, 1);
      expect(_CountingSync.plans, 1);
    });

    test('a signal for a screen that is not open builds nothing', () async {
      final c = container(debounce: quick);
      c.read(liveRefreshProvider)
        ..onSignal(GymSignal.card)
        ..onSignal(GymSignal.requests)
        ..onSignal(GymSignal.news);
      await settle();
      expect(_CountingCard.builds + _CountingCard.refreshes, 0);
      expect(_CountingRequests.builds + _CountingRequests.refreshes, 0);
      expect(_CountingNews.builds + _CountingNews.refreshes, 0);
    });

    test('a screen that closed in the meantime is not built again', () async {
      final c = container(debounce: quick);
      final sub = c.listen(gymCardControllerProvider, (_, _) {});
      await settle(10);
      c.read(liveRefreshProvider).onSignal(GymSignal.card);
      sub.close();
      await settle(10);
      final builds = _CountingCard.builds;
      await settle();
      expect(_CountingCard.refreshes, 0);
      expect(_CountingCard.builds, builds);
    });

    test('members: the memberships are read again', () async {
      final c = container(debounce: Duration.zero);
      await c.read(gymControllerProvider.future);
      await settle(50);
      final before = gyms.loads;
      c.read(liveRefreshProvider).onSignal(GymSignal.members);
      await settle(50);
      expect(gyms.loads, before + 1);
    });

    test('body: three quick signals run the body sync once', () async {
      final c = container(debounce: quick);
      c.read(liveRefreshProvider)
        ..onSignal(GymSignal.body)
        ..onSignal(GymSignal.body)
        ..onSignal(GymSignal.body);
      await settle();
      expect(_CountingBody.runs, 1);
    });

    test('resume or return: the open screens ask again, no others', () {
      final c = container()..listen(gymCardControllerProvider, (_, _) {});
      c.read(liveRefreshProvider).refreshScreens();
      expect(_CountingCard.refreshes, 1);
      expect(_CountingRequests.builds, 0);
      expect(_CountingNews.builds, 0);
    });

    test('a timer left when the container closes does nothing', () async {
      final c = container(debounce: quick)
        ..listen(gymCardControllerProvider, (_, _) {});
      await settle(10);
      c.read(liveRefreshProvider).onSignal(GymSignal.card);
      c.dispose();
      await settle();
      expect(_CountingCard.refreshes, 0);
    });
  });

  group('LiveUpdates', () {
    late _FakeSource source;
    late LiveUpdates updates;

    void up({
      required bool signedIn,
      required bool foreground,
      required Set<String> gymIds,
    }) => updates.update(
      signedIn: signedIn,
      foreground: foreground,
      gymIds: gymIds,
    );

    setUp(() {
      source = _FakeSource();
      updates = LiveUpdates(
        source,
        LiveRefresh(
          container(source: source).read(_refProvider),
          debounce: Duration.zero,
        ),
      );
      addTearDown(updates.dispose);
    });

    test('joins when signed in and in front, leaves in the background', () {
      up(signedIn: true, foreground: true, gymIds: {'g1'});
      up(signedIn: true, foreground: false, gymIds: {'g1'});
      up(signedIn: true, foreground: true, gymIds: {'g1'});
      expect(source.calls, ['join g1', 'leave', 'join g1']);
    });

    test('the same state again does nothing', () {
      up(signedIn: true, foreground: true, gymIds: {'g1'});
      up(signedIn: true, foreground: true, gymIds: {'g1'});
      up(signedIn: true, foreground: false, gymIds: {'g1'});
      up(signedIn: true, foreground: false, gymIds: {'g1'});
      expect(source.calls, ['join g1', 'leave']);
    });

    test('another gym joins again', () {
      up(signedIn: true, foreground: true, gymIds: {'g1'});
      up(signedIn: true, foreground: true, gymIds: {'g2'});
      up(signedIn: true, foreground: true, gymIds: {'g1', 'g2'});
      expect(source.calls, ['join g1', 'join g2', 'join g1,g2']);
    });

    test('signed out leaves, and nothing joins while signed out', () {
      up(signedIn: true, foreground: true, gymIds: {'g1'});
      up(signedIn: false, foreground: true, gymIds: const {});
      up(signedIn: false, foreground: true, gymIds: {'g1'});
      expect(source.calls, ['join g1', 'leave']);
    });

    test('solo and signed in: only the person channel (no gyms)', () {
      up(signedIn: true, foreground: true, gymIds: const {});
      expect(source.calls, ['join ']);
    });
  });
}
