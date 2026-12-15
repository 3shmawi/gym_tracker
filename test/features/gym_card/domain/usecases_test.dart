import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym_card/data/prefs_gym_card_cache.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/gym_card.dart';
import 'package:gym_tracker/features/gym_card/domain/repositories/gym_card_cache.dart';
import 'package:gym_tracker/features/gym_card/domain/repositories/gym_card_repository.dart';
import 'package:gym_tracker/features/gym_card/domain/usecases/gym_card_usecases.dart';

import '../fakes.dart';

/// A copy that cannot be read or saved.
class BrokenCache implements GymCardCache {
  @override
  Future<({GymCard card, DateTime savedAt})?> read(String gymId) =>
      throw StateError('disk');

  @override
  Future<void> write(String gymId, GymCard card, {required DateTime savedAt}) =>
      throw StateError('disk');

  @override
  Future<void> clear(String gymId) => throw StateError('disk');

  @override
  Future<void> clearAll() => throw StateError('disk');
}

void main() {
  final savedAt = DateTime.utc(2026, 12, 14, 12);

  group(LoadGymCard, () {
    test('the server card is shown and kept on the phone', () async {
      final server = FakeGymCardRepository();
      final cache = InMemoryGymCardCache();
      final result = await LoadGymCard(server, cache, now: () => savedAt)('g1');
      final load = (result as Success<CardLoad>).value;
      expect(load.isLinked, isTrue);
      expect(load.fromCache, isFalse);
      expect(load.card, sampleCard());
      expect((await cache.read('g1'))?.card, sampleCard());
      expect((await cache.read('g1'))?.savedAt, savedAt);
    });

    test('not linked: says so and forgets the copy', () async {
      final cache = InMemoryGymCardCache();
      await cache.write('g1', sampleCard(), savedAt: savedAt);
      final server = FakeGymCardRepository(fetchResult: const Success(null));
      final result = await LoadGymCard(server, cache)('g1');
      expect((result as Success<CardLoad>).value.isLinked, isFalse);
      expect(await cache.read('g1'), isNull);
    });

    for (final failure in [
      const NetworkFailure(),
      const TimeoutFailure(),
      const ServerFailure(),
    ]) {
      test(
        "${failure.runtimeType}: the phone's copy, marked as such",
        () async {
          final cache = InMemoryGymCardCache();
          await cache.write('g1', sampleCard(), savedAt: savedAt);
          final server = FakeGymCardRepository(fetchResult: Failed(failure));
          final result = await LoadGymCard(server, cache)('g1');
          final load = (result as Success<CardLoad>).value;
          expect(load.fromCache, isTrue);
          expect(load.card, sampleCard());
          expect(load.savedAt, savedAt);
        },
      );
    }

    test('no copy and no server: the failure', () async {
      final server = FakeGymCardRepository(
        fetchResult: const Failed(NetworkFailure()),
      );
      final result = await LoadGymCard(server, InMemoryGymCardCache())('g1');
      expect((result as Failed<CardLoad>).failure, isA<NetworkFailure>());
    });

    test('a refusal never shows an old card', () async {
      final cache = InMemoryGymCardCache();
      await cache.write('g1', sampleCard(), savedAt: savedAt);
      final server = FakeGymCardRepository(
        fetchResult: const Failed(UnauthorizedFailure()),
      );
      final result = await LoadGymCard(server, cache)('g1');
      expect((result as Failed<CardLoad>).failure, isA<UnauthorizedFailure>());
    });

    test('a copy that cannot be read or saved changes nothing', () async {
      final ok = await LoadGymCard(FakeGymCardRepository(), BrokenCache())('g');
      expect((ok as Success<CardLoad>).value.card, sampleCard());
      final offline = await LoadGymCard(
        FakeGymCardRepository(fetchResult: const Failed(NetworkFailure())),
        BrokenCache(),
      )('g');
      expect(offline, isA<Failed<CardLoad>>());
    });
  });

  group(LinkGymCard, () {
    test('links, and drops an older copy of that gym', () async {
      final cache = InMemoryGymCardCache();
      await cache.write('g-m1', sampleCard(), savedAt: savedAt);
      final server = FakeGymCardRepository();
      final result = await LinkGymCard(server, cache)(testLinkCode);
      expect((result as Success<LinkedGym>).value.gymId, 'g-m1');
      expect(server.linked, [testLinkCode]);
      expect(await cache.read('g-m1'), isNull);
    });

    test('a refusal comes back as it is', () async {
      final server = FakeGymCardRepository(
        linkResult: const Failed(GymCardFailure(GymCardProblem.expired)),
      );
      final result = await LinkGymCard(server, InMemoryGymCardCache())(
        testLinkCode,
      );
      final failure = (result as Failed<LinkedGym>).failure;
      expect((failure as GymCardFailure).problem, GymCardProblem.expired);
    });

    test('a broken copy does not undo the link', () async {
      final result = await LinkGymCard(FakeGymCardRepository(), BrokenCache())(
        testLinkCode,
      );
      expect(result, isA<Success<LinkedGym>>());
    });
  });

  group(UnlinkGymCard, () {
    test('forgets the copy and the reminders', () async {
      final cache = InMemoryGymCardCache();
      await cache.write('g1', sampleCard(), savedAt: savedAt);
      final reminders = FakeReminders();
      final server = FakeGymCardRepository();
      final result = await UnlinkGymCard(server, cache, reminders)('g1');
      expect(result, isA<Success<void>>());
      expect(server.unlinked, ['g1']);
      expect(await cache.read('g1'), isNull);
      expect(reminders.calls, ['cancelAll']);
    });

    test('also when nothing was linked any more (false)', () async {
      final cache = InMemoryGymCardCache();
      await cache.write('g1', sampleCard(), savedAt: savedAt);
      final server = FakeGymCardRepository(unlinkResult: const Success(false));
      final result = await UnlinkGymCard(server, cache, FakeReminders())('g1');
      expect(result, isA<Success<void>>());
      expect(await cache.read('g1'), isNull);
    });

    test('a failure keeps the card and the reminders', () async {
      final cache = InMemoryGymCardCache();
      await cache.write('g1', sampleCard(), savedAt: savedAt);
      final reminders = FakeReminders();
      final server = FakeGymCardRepository(
        unlinkResult: const Failed(NetworkFailure()),
      );
      final result = await UnlinkGymCard(server, cache, reminders)('g1');
      expect(result, isA<Failed<void>>());
      expect(await cache.read('g1'), isNotNull);
      expect(reminders.calls, isEmpty);
    });

    test('a broken copy does not undo the unlink', () async {
      final result = await UnlinkGymCard(
        FakeGymCardRepository(),
        BrokenCache(),
        FakeReminders(),
      )('g1');
      expect(result, isA<Success<void>>());
    });
  });

  group(RequestCheckin, () {
    test('sends the code and returns the answer', () async {
      final server = FakeGymCardRepository();
      final result = await RequestCheckin(server)(testCheckinCode);
      expect(result, isA<Success<Object?>>());
      expect(server.checkedIn, [testCheckinCode]);
    });
  });
}
