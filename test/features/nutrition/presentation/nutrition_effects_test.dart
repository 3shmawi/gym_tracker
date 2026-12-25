import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/backup/data/in_memory_backup.dart';
import 'package:gym_tracker/features/backup/presentation/backup_sync.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_signal.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym/presentation/live_updates.dart';
import 'package:gym_tracker/features/nutrition/data/sqlite_nutrition_repository.dart';
import 'package:gym_tracker/features/nutrition/domain/repositories/nutrition_repositories.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_providers.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_sync.dart';
import 'package:gym_tracker/features/workout/data/repositories/local_workout_repository.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/gym_fakes.dart';
import '../../backup/fakes.dart';

class _Repo extends UnavailableNutritionRepository {
  final calls = <String>[];

  @override
  Future<Result<void>> clear() async {
    calls.add('clear');
    return const Success(null);
  }

  @override
  Future<Result<void>> clearAccountData() async {
    calls.add('clearAccountData');
    return const Success(null);
  }
}

class _Queue extends EmptyNutritionQueue {
  int resets = 0;

  @override
  Future<void> resetAll() async => resets++;
}

class _Sync extends NutritionSync {
  // The base class names its parameter `_ref`; a private name can not be used.
  // ignore: matching_super_parameters
  new(super.ref);

  static int runs = 0;

  @override
  Future<void> run() async => runs++;
}

void main() {
  late _Repo repo;
  late _Queue queue;

  Future<ProviderContainer> app() async {
    SharedPreferences.setMockInitialValues({});
    final c = ProviderContainer(
      overrides: [
        nutritionRepositoryProvider.overrideWithValue(repo),
        nutritionQueueProvider.overrideWithValue(queue),
        nutritionSyncProvider.overrideWith(_Sync.new),
        backupRemoteProvider.overrideWithValue(FakeServer().phone()),
        backupQueueProvider.overrideWithValue(FakeQueue()),
        backupSettingsProvider.overrideWithValue(InMemoryBackupSettings()),
        accountRepositoryProvider.overrideWithValue(
          FakeAccountRepository(emailSession),
        ),
        localWorkoutRepositoryProvider.overrideWithValue(
          LocalWorkoutRepository(await SharedPreferences.getInstance()),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  setUp(() {
    repo = _Repo();
    queue = _Queue();
    _Sync.runs = 0;
  });

  test('every backup run also syncs nutrition', () async {
    final c = await app();
    await c.read(backupSyncProvider).run();
    expect(_Sync.runs, 1);
  });

  test('erasing the backup queues everything again', () async {
    final c = await app();
    expect(await c.read(backupSyncProvider).disableAndErase(), isTrue);
    expect(queue.resets, 1);
    expect(repo.calls, isEmpty);
  });

  test('"remove from this phone" clears nutrition', () async {
    final c = await app();
    await c.read(backupSyncProvider).removeTrainingFromPhone();
    expect(repo.calls, ['clear']);
  });

  test('sign out drops what belongs to the account', () async {
    final c = await app();
    await c.read(accountActionsProvider).signOut();
    expect(repo.calls, ['clearAccountData']);
  });

  test('delete account, keeping or erasing what is on the phone', () async {
    var c = await app();
    await c
        .read(accountActionsProvider)
        .deleteAccount(eraseLocalWorkouts: false);
    expect(repo.calls, ['clearAccountData']);
    repo.calls.clear();
    c = await app();
    await c
        .read(accountActionsProvider)
        .deleteAccount(eraseLocalWorkouts: true);
    expect(repo.calls, ['clearAccountData', 'clear']);
  });

  test('a nutrition signal runs the sync once', () async {
    final c = ProviderContainer(
      overrides: [
        nutritionRepositoryProvider.overrideWithValue(repo),
        nutritionSyncProvider.overrideWith(_Sync.new),
        liveRefreshDebounceProvider.overrideWithValue(
          const Duration(milliseconds: 20),
        ),
      ],
    );
    addTearDown(c.dispose);
    expect(GymSignal.fromKind('nutrition'), GymSignal.nutrition);
    c.read(liveRefreshProvider)
      ..onSignal(GymSignal.nutrition)
      ..onSignal(GymSignal.nutrition);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(_Sync.runs, 1);
  });
}
