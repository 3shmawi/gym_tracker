import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/data/in_memory_coach_message_store.dart';
import 'package:gym_tracker/features/gym/data/repositories/in_memory_gym_local_repository.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_signal.dart';
import 'package:gym_tracker/features/gym/domain/entities/workspace.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_providers.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym/presentation/live_updates.dart';
import 'package:gym_tracker/features/gym/presentation/message_providers.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/gym_card.dart';
import 'package:gym_tracker/features/gym_card/presentation/card_controller.dart';

import '../../../helpers/gym_fakes.dart';
import '../../../helpers/message_fakes.dart';

class _CountingCard extends GymCardController {
  static int refreshes = 0;

  @override
  Future<CardLoad> build() async => const CardLoad.notLinked();

  @override
  Future<void> refresh() async => refreshes++;
}

void main() {
  late FakeCoachMessagesRepository repo;

  ProviderContainer container({bool inCoachSpace = true}) {
    final all = [member(gymId: 'g1'), coachMember()];
    final c = ProviderContainer(
      overrides: <Override>[
        coachMessagesRepositoryProvider.overrideWithValue(repo),
        coachMessageStoreProvider.overrideWithValue(
          InMemoryCoachMessageStore(),
        ),
        checkinOnlineProvider.overrideWith((ref) => Stream.value(true)),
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
        liveMessagesDebounceProvider.overrideWithValue(
          const Duration(milliseconds: 40),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  setUp(() => repo = FakeCoachMessagesRepository());

  Future<void> settle([int ms = 150]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  test('the wire word is `messages`', () {
    expect(GymSignal.fromKind('messages'), GymSignal.messages);
  });

  test('a messages signal reads the open thread once and asks the '
      'unread count again', () async {
    final c = container();
    await c.read(gymControllerProvider.future);
    c
      ..listen(threadControllerProvider('cm1'), (_, _) {})
      ..listen(coachUnreadProvider('cm1'), (_, _) {});
    await c.read(threadControllerProvider('cm1').future);
    await c.read(coachUnreadProvider('cm1').future);
    await settle(50);
    final pages = repo.log.where((e) => e == 'page').length;
    final unread = repo.log.where((e) => e == 'unread').length;
    c.read(liveRefreshProvider)
      ..onSignal(GymSignal.messages)
      ..onSignal(GymSignal.messages)
      ..onSignal(GymSignal.messages);
    await settle();
    expect(
      repo.log.where((e) => e == 'page').length,
      pages + 1,
      reason: 'three signals, one read',
    );
    expect(repo.log.where((e) => e == 'unread').length, unread + 1);
  });

  test('threads that are not open are not built for it', () async {
    final c = container();
    await c.read(gymControllerProvider.future);
    c.read(liveRefreshProvider).onSignal(GymSignal.messages);
    await settle();
    expect(repo.log, isEmpty);
  });

  test('outside a coach space nothing is read', () async {
    final c = container(inCoachSpace: false);
    await c.read(gymControllerProvider.future);
    // The memberships still hold the coach, but a signal never builds
    // anything that is not open.
    c.read(liveRefreshProvider).onSignal(GymSignal.messages);
    await settle();
    expect(repo.log, isEmpty);
  });

  testWidgets('a burst of five messages signals reads once, 100 ms after the '
      'last', (tester) async {
    final all = [member(gymId: 'g1'), coachMember()];
    // The real debounces: nothing about time is overridden.
    final c = ProviderContainer(
      overrides: <Override>[
        coachMessagesRepositoryProvider.overrideWithValue(repo),
        coachMessageStoreProvider.overrideWithValue(
          InMemoryCoachMessageStore(),
        ),
        checkinOnlineProvider.overrideWith((ref) => Stream.value(true)),
        accountRepositoryProvider.overrideWithValue(
          FakeAccountRepository(emailSession),
        ),
        gymLocalRepositoryProvider.overrideWithValue(
          InMemoryGymLocalRepository(
            workspace: const GymWorkspace('cm1'),
            memberships: all,
          ),
        ),
        gymRepositoryProvider.overrideWithValue(
          FakeGymRepository(memberships: Success(all)),
        ),
        gymCardControllerProvider.overrideWith(_CountingCard.new),
      ],
    );
    addTearDown(c.dispose);
    _CountingCard.refreshes = 0;
    await c.read(gymControllerProvider.future);
    c
      ..listen(threadControllerProvider('cm1'), (_, _) {})
      ..listen(gymCardControllerProvider, (_, _) {});
    await c.read(threadControllerProvider('cm1').future);
    await tester.pump(const Duration(seconds: 2));
    int pages() => repo.log.where((e) => e == 'page').length;
    final before = pages();

    final live = c.read(liveRefreshProvider)..onSignal(GymSignal.card);
    for (var i = 0; i < 5; i++) {
      live.onSignal(GymSignal.messages);
      await tester.pump(const Duration(milliseconds: 20));
    }
    // 80 ms after the last one.
    await tester.pump(const Duration(milliseconds: 60));
    expect(pages(), before);
    await tester.pump(const Duration(milliseconds: 25));
    await tester.pump();
    expect(pages(), before + 1);

    // Any other kind still waits one second.
    await tester.pump(const Duration(milliseconds: 700));
    expect(_CountingCard.refreshes, 0);
    await tester.pump(const Duration(milliseconds: 200));
    expect(_CountingCard.refreshes, 1);
    expect(pages(), before + 1);
  });

  test('coming back to the app reads the open thread again', () async {
    final c = container();
    await c.read(gymControllerProvider.future);
    c.listen(threadControllerProvider('cm1'), (_, _) {});
    await c.read(threadControllerProvider('cm1').future);
    await settle(50);
    final pages = repo.log.where((e) => e == 'page').length;
    c.read(liveRefreshProvider).refreshScreens();
    await settle(50);
    expect(repo.log.where((e) => e == 'page').length, pages + 1);
  });
}
