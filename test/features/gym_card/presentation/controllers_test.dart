import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/data/repositories/in_memory_gym_local_repository.dart';
import 'package:gym_tracker/features/gym/domain/entities/account_session.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_role.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/gym/domain/entities/workspace.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym_card/data/prefs_gym_card_cache.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/checkin_result.dart';
import 'package:gym_tracker/features/gym_card/domain/repositories/gym_card_repository.dart';
import 'package:gym_tracker/features/gym_card/presentation/card_controller.dart';
import 'package:gym_tracker/features/gym_card/presentation/checkin_controller.dart';
import 'package:gym_tracker/features/gym_card/presentation/gym_card_providers.dart';
import 'package:gym_tracker/features/gym_card/presentation/link_controller.dart';

import '../../../helpers/gym_fakes.dart';
import '../fakes.dart';

void main() {
  late FakeGymCardRepository server;
  late InMemoryGymCardCache cache;
  late FakeReminders reminders;
  late InMemoryGymLocalRepository local;

  ProviderContainer container({
    AccountSession session = emailSession,
    List<Membership>? memberships,
  }) {
    final all = memberships ?? [member()];
    local = InMemoryGymLocalRepository(
      workspace: const GymWorkspace('m1'),
      memberships: all,
    );
    final c = ProviderContainer(
      overrides: <Override>[
        gymCardRepositoryProvider.overrideWithValue(server),
        gymCardCacheProvider.overrideWithValue(cache),
        gymCardRemindersProvider.overrideWithValue(reminders),
        accountRepositoryProvider.overrideWithValue(
          FakeAccountRepository(session),
        ),
        gymLocalRepositoryProvider.overrideWithValue(local),
        gymRepositoryProvider.overrideWithValue(
          FakeGymRepository(memberships: Success(all)),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  setUp(() {
    server = FakeGymCardRepository();
    cache = InMemoryGymCardCache();
    reminders = FakeReminders();
  });

  tearDown(FeatureFlags.overrides.clear);

  group('cardGymProvider', () {
    test('the active gym when the person is a trainee there', () async {
      final c = container();
      await c.read(gymControllerProvider.future);
      final gym = c.read(cardGymProvider);
      expect(gym?.id, 'g-m1');
      expect(gym?.name, 'Iron House');
      expect(gym?.membershipId, 'm1');
    });

    test('a captain has no card', () async {
      final c = container(memberships: [member(role: GymRole.captain)]);
      await c.read(gymControllerProvider.future);
      expect(c.read(cardGymProvider), isNull);
    });

    test('an ended membership has no card', () async {
      final c = container(
        memberships: [member(status: MembershipStatus.ended)],
      );
      await c.read(gymControllerProvider.future);
      expect(c.read(cardGymProvider), isNull);
    });

    test('solo with a gym elsewhere: the first gym where they train', () async {
      final c = container(
        memberships: [
          member(id: 'm9', gym: 'Peak', role: GymRole.captain),
          member(id: 'm2', gym: 'Gold'),
        ],
      );
      await c.read(gymControllerProvider.future);
      expect(c.read(cardGymProvider)?.id, 'g-m2');
    });
  });

  group('GymCardController', () {
    test('loads the card and keeps a copy', () async {
      final c = container();
      await c.read(gymControllerProvider.future);
      final load = await c.read(gymCardControllerProvider.future);
      expect(load.card, sampleCard());
      expect(server.fetched, ['g-m1']);
      expect((await cache.read('g-m1'))?.card, sampleCard());
    });

    test("offline: the phone's copy", () async {
      await cache.write(
        'g-m1',
        sampleCard(),
        savedAt: DateTime.utc(2026, 12, 13),
      );
      server.fetchResult = const Failed(NetworkFailure());
      final c = container();
      await c.read(gymControllerProvider.future);
      final load = await c.read(gymCardControllerProvider.future);
      expect(load.fromCache, isTrue);
      expect(load.card, sampleCard());
    });

    test('offline with no copy: an error the screen can retry', () async {
      server.fetchResult = const Failed(NetworkFailure());
      final c = container();
      await c.read(gymControllerProvider.future);
      final sub = c.listen(gymCardControllerProvider, (_, _) {});
      await expectLater(
        c.read(gymCardControllerProvider.future),
        throwsA(isA<NetworkFailure>()),
      );
      server.fetchResult = Success(sampleCard());
      await c.read(gymCardControllerProvider.notifier).refresh();
      expect(c.read(gymCardControllerProvider).value?.card, sampleCard());
      sub.close();
    });

    test('not linked clears the reminders', () async {
      server.fetchResult = const Success(null);
      final c = container();
      await c.read(gymControllerProvider.future);
      final load = await c.read(gymCardControllerProvider.future);
      expect(load.isLinked, isFalse);
      expect(reminders.calls, ['cancelAll']);
    });

    test('an account with no email never asks the server', () async {
      final c = container(session: anonymousSession);
      await c.read(gymControllerProvider.future);
      final load = await c.read(gymCardControllerProvider.future);
      expect(load.isLinked, isFalse);
      expect(server.fetched, isEmpty);
    });

    test('no gym: not found', () async {
      final c = container(memberships: const []);
      await c.read(gymControllerProvider.future);
      final sub = c.listen(gymCardControllerProvider, (_, _) {});
      await expectLater(
        c.read(gymCardControllerProvider.future),
        throwsA(isA<NotFoundFailure>()),
      );
      sub.close();
    });

    test('unlink: state is not linked; copy and reminders go', () async {
      final c = container();
      await c.read(gymControllerProvider.future);
      final sub = c.listen(gymCardControllerProvider, (_, _) {});
      await c.read(gymCardControllerProvider.future);
      final result = await c.read(gymCardControllerProvider.notifier).unlink();
      expect(result, isA<Success<void>>());
      expect(server.unlinked, ['g-m1']);
      expect(c.read(gymCardControllerProvider).value?.isLinked, isFalse);
      expect(await cache.read('g-m1'), isNull);
      expect(reminders.calls, contains('cancelAll'));
      sub.close();
    });

    test('a failed unlink keeps the card', () async {
      server.unlinkResult = const Failed(NetworkFailure());
      final c = container();
      await c.read(gymControllerProvider.future);
      final sub = c.listen(gymCardControllerProvider, (_, _) {});
      await c.read(gymCardControllerProvider.future);
      final result = await c.read(gymCardControllerProvider.notifier).unlink();
      expect(result, isA<Failed<void>>());
      expect(c.read(gymCardControllerProvider).value?.isLinked, isTrue);
      expect(await cache.read('g-m1'), isNotNull);
      sub.close();
    });
  });

  group('LinkController', () {
    test('success: done, and the card screens follow', () async {
      final c = container();
      await c.read(gymControllerProvider.future);
      final sub = c.listen(linkControllerProvider, (_, _) {});
      await c
          .read(linkControllerProvider.notifier)
          .submit(testLinkCode, via: LinkVia.typed);
      final state = c.read(linkControllerProvider);
      expect(state, isA<LinkDone>());
      expect((state as LinkDone).gym.gymId, 'g-m1');
      expect(server.linked, [testLinkCode]);
      sub.close();
    });

    test(
      'success: the open card screen asks again and shows the card',
      () async {
        server.fetchResult = const Success(null);
        final c = container();
        await c.read(gymControllerProvider.future);
        final card = c.listen(gymCardControllerProvider, (_, _) {});
        expect(
          (await c.read(gymCardControllerProvider.future)).isLinked,
          isFalse,
        );
        server.fetchResult = Success(sampleCard());
        final sub = c.listen(linkControllerProvider, (_, _) {});
        await c
            .read(linkControllerProvider.notifier)
            .submit(testLinkCode, via: LinkVia.typed);
        expect(
          (await c.read(gymCardControllerProvider.future)).card,
          sampleCard(),
        );
        sub.close();
        card.close();
      },
    );

    test('a code for another gym switches the workspace to it', () async {
      server.linkResult = const Success(
        LinkedGym(gymId: 'g-m2', gymName: 'Peak'),
      );
      final c = container(
        memberships: [
          member(),
          member(id: 'm2', gym: 'Peak'),
        ],
      );
      await c.read(gymControllerProvider.future);
      // The start-up refresh is done (it would save the old workspace).
      await c.read(gymControllerProvider.notifier).refresh();
      final sub = c.listen(linkControllerProvider, (_, _) {});
      await c
          .read(linkControllerProvider.notifier)
          .submit(testLinkCode, via: LinkVia.scan);
      expect((local.workspace as GymWorkspace).membershipId, 'm2');
      expect(c.read(cardGymProvider)?.id, 'g-m2');
      sub.close();
    });

    test('a refusal is kept for the screen, and reset clears it', () async {
      server.linkResult = const Failed(GymCardFailure(GymCardProblem.expired));
      final c = container();
      await c.read(gymControllerProvider.future);
      final sub = c.listen(linkControllerProvider, (_, _) {});
      final controller = c.read(linkControllerProvider.notifier);
      await controller.submit(testLinkCode, via: LinkVia.typed);
      final state = c.read(linkControllerProvider) as LinkRefused;
      expect((state.failure as GymCardFailure).problem, GymCardProblem.expired);
      controller.reset();
      expect(c.read(linkControllerProvider), isA<LinkIdle>());
      sub.close();
    });

    test('a second tap while one is on its way does nothing', () async {
      server.hold = Completer();
      final c = container();
      await c.read(gymControllerProvider.future);
      final sub = c.listen(linkControllerProvider, (_, _) {});
      final controller = c.read(linkControllerProvider.notifier);
      final first = controller.submit(testLinkCode, via: LinkVia.typed);
      await controller.submit(testLinkCode, via: LinkVia.typed);
      expect(server.linked, hasLength(1));
      controller.reset();
      expect(c.read(linkControllerProvider), isA<LinkSending>());
      server.hold!.complete();
      await first;
      expect(c.read(linkControllerProvider), isA<LinkDone>());
      sub.close();
    });
  });

  group('CheckinController', () {
    Future<CheckinState> scan(ProviderContainer c, String? raw) async {
      final sub = c.listen(checkinControllerProvider, (_, _) {});
      await c.read(checkinControllerProvider.notifier).scanned(raw);
      final state = c.read(checkinControllerProvider);
      sub.close();
      return state;
    }

    CheckinOutcome? outcomeOf(CheckinState s) =>
        s is CheckinFinished ? s.outcome : null;

    test('a valid QR is sent, and the hint says "in"', () async {
      final state = await scan(container(), testCheckinText);
      expect(outcomeOf(state), CheckinOutcome.inside);
      expect(server.checkedIn, [testCheckinCode]);
    });

    test('the hint says the subscription ended', () async {
      server.checkInResult = const Success(CheckinResult(alreadyIn: false));
      expect(
        outcomeOf(await scan(container(), testCheckinText)),
        CheckinOutcome.ended,
      );
    });

    test('already in', () async {
      server.checkInResult = const Success(CheckinResult(alreadyIn: true));
      expect(
        outcomeOf(await scan(container(), testCheckinText)),
        CheckinOutcome.alreadyIn,
      );
    });

    for (final raw in [
      null,
      '',
      'https://azmm.pages.dev/join/K7M2QX',
      'K7M2QX',
      'azm-checkin:short',
      'azm-checkin:ABCDEFGHJKMNPQRS ',
      'AZM-CHECKIN:ABCDEFGHJKMNPQRS',
    ]) {
      test('"$raw" is not the gym\'s code and is never sent', () async {
        final state = await scan(container(), raw);
        expect(outcomeOf(state), CheckinOutcome.wrongCode);
        expect(server.checkedIn, isEmpty);
      });
    }

    for (final (failure, outcome) in <(AppFailure, CheckinOutcome)>[
      (
        const GymCardFailure(GymCardProblem.invalidCode),
        CheckinOutcome.wrongCode,
      ),
      (
        const GymCardFailure(GymCardProblem.notMember),
        CheckinOutcome.notMember,
      ),
      (
        const GymCardFailure(GymCardProblem.notLinked),
        CheckinOutcome.notLinked,
      ),
      (
        const GymCardFailure(GymCardProblem.tooManyAttempts),
        CheckinOutcome.tooMany,
      ),
      (const NetworkFailure(), CheckinOutcome.offline),
      (const TimeoutFailure(), CheckinOutcome.offline),
      (const ServerFailure(), CheckinOutcome.error),
      (const UnauthorizedFailure(), CheckinOutcome.error),
    ]) {
      test('${failure.runtimeType} → $outcome', () async {
        server.checkInResult = Failed(failure);
        expect(outcomeOf(await scan(container(), testCheckinText)), outcome);
      });
    }

    test('scanning again after a result starts over', () async {
      final c = container();
      final sub = c.listen(checkinControllerProvider, (_, _) {});
      final controller = c.read(checkinControllerProvider.notifier);
      await controller.scanned('nope');
      expect(c.read(checkinControllerProvider), isA<CheckinFinished>());
      controller.again();
      expect(c.read(checkinControllerProvider), isA<CheckinScanning>());
      sub.close();
    });

    test('frames that come while a request is out are ignored', () async {
      server.hold = Completer();
      final c = container();
      final sub = c.listen(checkinControllerProvider, (_, _) {});
      final controller = c.read(checkinControllerProvider.notifier);
      final first = controller.scanned(testCheckinText);
      await controller.scanned(testCheckinText);
      expect(server.checkedIn, hasLength(1));
      controller.again();
      expect(c.read(checkinControllerProvider), isA<CheckinSending>());
      server.hold!.complete();
      await first;
      sub.close();
    });
  });

  test(
    'every outcome has an analytics word that is not text of the failure',
    () {
      final words = {for (final o in CheckinOutcome.values) o.analyticsWord};
      expect(words, containsAll(['pending', 'already_in', 'offline', 'error']));
    },
  );
}
