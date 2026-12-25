import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/features/backup/data/in_memory_backup.dart';
import 'package:gym_tracker/features/backup/presentation/backup_sync.dart';
import 'package:gym_tracker/features/gym/domain/entities/account_session.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/nutrition/data/sqlite_nutrition_repository.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_providers.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_sync.dart';

import '../helpers.dart';

class _SignedIn extends AccountSessionNotifier {
  @override
  AccountSession build() =>
      const AccountSession(isSignedIn: true, email: 'a@b.c');
}

class _SignedOut extends AccountSessionNotifier {
  @override
  AccountSession build() => AccountSession.signedOut;
}

void main() {
  late NutritionStore store;
  late MemoryNutritionRemote remote;

  setUp(() async {
    store = await NutritionStore.open();
    remote = MemoryNutritionRemote();
  });
  tearDown(() => store.close());

  ProviderContainer app({bool signedIn = true, List<Override>? extra}) {
    final c = ProviderContainer(
      overrides: [
        nutritionRepositoryProvider.overrideWithValue(store.repo),
        nutritionQueueProvider.overrideWithValue(store.queue),
        nutritionRemoteProvider.overrideWithValue(remote),
        backupSettingsProvider.overrideWithValue(
          InMemoryBackupSettings()..enabled = true,
        ),
        accountSessionProvider.overrideWith(
          signedIn ? _SignedIn.new : _SignedOut.new,
        ),
        ...?extra,
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  test('runs the sync', () async {
    final c = app();
    await store.repo.saveDay(day('2026-12-20'));
    await c.read(nutritionSyncProvider).run();
    expect(remote.sentKeys, ['own 2026-12-20']);
  });

  test('signed out or no database: nothing happens', () async {
    await store.repo.saveDay(day('2026-12-20'));
    await app(signedIn: false).read(nutritionSyncProvider).run();
    final none = ProviderContainer(
      overrides: [
        nutritionRepositoryProvider.overrideWithValue(
          const UnavailableNutritionRepository(),
        ),
        nutritionRemoteProvider.overrideWithValue(remote),
      ],
    );
    addTearDown(none.dispose);
    await none.read(nutritionSyncProvider).run();
    expect(remote.savedDays, isEmpty);
  });

  test('a save nudges one run, a little later', () async {
    final c = app()..read(nutritionSyncProvider);
    await c.read(nutritionRepositoryProvider).saveDay(day('2026-12-19'));
    await c.read(nutritionRepositoryProvider).saveDay(day('2026-12-20'));
    expect(remote.savedDays, isEmpty);
    await Future<void>.delayed(
      NutritionSync.nudgeDelay + const Duration(milliseconds: 500),
    );
    expect(remote.savedDays, hasLength(1));
    expect(remote.savedDays.single, hasLength(2));
  });

  test('a network failure and a broken store never throw', () async {
    final c = app();
    remote.failWith = const NetworkFailure();
    await c.read(nutritionSyncProvider).run();
    remote.failWith = null;
    await store.db.execute('DROP TABLE nutrition_days');
    await c.read(nutritionSyncProvider).run();
  });

  test('asked while running: one more run, and only one', () async {
    final c = app();
    final gate = Completer<void>();
    var reads = 0;
    remote.onMyShares = () async {
      reads++;
      if (reads == 1) await gate.future;
    };
    final sync = c.read(nutritionSyncProvider);
    final first = sync.run();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await sync.run();
    await sync.run();
    gate.complete();
    await first;
    expect(reads, 2);
  });
}
