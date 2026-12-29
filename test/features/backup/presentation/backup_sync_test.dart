import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/backup/data/in_memory_backup.dart';
import 'package:gym_tracker/features/backup/domain/entities/backup_status.dart';
import 'package:gym_tracker/features/backup/presentation/backup_sync.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/gym/domain/entities/account_session.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/workout/data/datasources/plan_templates.dart';
import 'package:gym_tracker/features/workout/data/repositories/local_workout_repository.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/memory_body.dart';
import '../fakes.dart';

class _SignedIn extends AccountSessionNotifier {
  @override
  AccountSession build() =>
      const AccountSession(isSignedIn: true, email: 'a@b.c');
}

class _SignedOut extends AccountSessionNotifier {
  @override
  AccountSession build() => AccountSession.signedOut;
}

WorkoutSession workout(int i) => WorkoutSession(
  dayId: legacyDayId(i % 5),
  finishedAt: DateTime.utc(2026).add(Duration(hours: i)),
  sets: const [],
);

class _PhotoRemote extends MemoryBodyRemote {
  int removed = 0;

  @override
  Future<Result<void>> removeAllPhotoFiles() async {
    removed++;
    final failure = failWith;
    return failure == null ? const Success(null) : Failed(failure);
  }
}

void main() {
  late FakeServer server;
  late FakeQueue queue;
  late InMemoryBackupSettings settings;

  Future<ProviderContainer> app({
    bool signedIn = true,
    BodyRemote? bodyRemote,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final c = ProviderContainer(
      overrides: [
        backupRemoteProvider.overrideWithValue(server.phone()),
        if (bodyRemote != null)
          bodyRemoteProvider.overrideWithValue(bodyRemote),
        bodyConsentRemoteProvider.overrideWithValue(MemoryBodyConsentRemote()),
        backupQueueProvider.overrideWithValue(queue),
        backupSettingsProvider.overrideWithValue(settings),
        accountSessionProvider.overrideWith(
          signedIn ? _SignedIn.new : _SignedOut.new,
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
    server = FakeServer();
    queue = FakeQueue();
    settings = InMemoryBackupSettings();
  });

  test('off by default: running does nothing and says off', () async {
    final c = await app();
    queue.all.add(workout(1));
    await c.read(backupSyncProvider).run();
    expect(c.read(backupStatusProvider), BackupStatus.off);
    expect(server.uploadCalls, 0);
  });

  test('turning it on backs up what is waiting and shows it', () async {
    final c = await app();
    queue.all.addAll([workout(1), workout(2)]);
    await c.read(backupSyncProvider).enable();
    expect(settings.enabled, isTrue);
    expect(server.sessions, hasLength(2));
    expect(c.read(backupStatusProvider).state, BackupState.upToDate);
  });

  test('no network: it waits and says how many', () async {
    server.failWith = const NetworkFailure();
    final c = await app();
    queue.all.addAll([workout(1), workout(2), workout(3)]);
    await c.read(backupSyncProvider).enable();
    final status = c.read(backupStatusProvider);
    expect(status.state, BackupState.waiting);
    expect(status.pending, 3);
    // Back online: the next run finishes it.
    server.failWith = null;
    await c.read(backupSyncProvider).run();
    expect(c.read(backupStatusProvider).state, BackupState.upToDate);
  });

  test(
    'signed out while backup is on: asks to sign in again, sends nothing',
    () async {
      settings.enabled = true;
      final c = await app(signedIn: false);
      queue.all.add(workout(1));
      await c.read(backupSyncProvider).run();
      expect(c.read(backupStatusProvider).state, BackupState.signInAgain);
      expect(server.uploadCalls, 0);
    },
  );

  test(
    "turning it off stops further runs and keeps the phone's training",
    () async {
      final c = await app();
      queue.all.add(workout(1));
      await c.read(backupSyncProvider).enable();
      await c.read(backupSyncProvider).disable();
      expect(settings.enabled, isFalse);
      expect(c.read(backupStatusProvider), BackupStatus.off);
      queue.all.add(workout(2));
      await c.read(backupSyncProvider).run();
      expect(server.sessions, hasLength(1));
      expect(queue.all, hasLength(2));
    },
  );

  test('two runs at once do not upload twice', () async {
    final c = await app();
    settings.enabled = true;
    queue.all.addAll([for (var i = 1; i <= 3; i++) workout(i)]);
    final sync = c.read(backupSyncProvider);
    await Future.wait([sync.run(), sync.run()]);
    expect(server.uploadCalls, 1);
  });

  test('the back-off grows from 30 seconds to 15 minutes', () {
    expect(BackupSync.backoff(1), const Duration(seconds: 30));
    expect(BackupSync.backoff(2), const Duration(minutes: 1));
    expect(BackupSync.backoff(3), const Duration(minutes: 2));
    expect(BackupSync.backoff(20), const Duration(minutes: 15));
  });

  test(
    'a restore that was started and not finished goes on by itself',
    () async {
      final c = await app();
      for (var i = 1; i <= 4; i++) {
        server.sessions[workout(i).clientId] = workout(i);
      }
      settings
        ..enabled = true
        ..restoreCursor = '2026-01-01T01:00:00.000Z|x';
      final sink = FakeSink(queue);
      final c2 = ProviderContainer(
        overrides: [
          backupRemoteProvider.overrideWithValue(server.phone()),
          backupQueueProvider.overrideWithValue(queue),
          backupSettingsProvider.overrideWithValue(settings),
          restoreSinkProvider.overrideWithValue(sink),
          accountSessionProvider.overrideWith(_SignedIn.new),
          localWorkoutRepositoryProvider.overrideWithValue(
            LocalWorkoutRepository(await SharedPreferences.getInstance()),
          ),
        ],
      );
      addTearDown(c2.dispose);
      addTearDown(c.dispose);
      await c2.read(backupSyncProvider).run();
      expect(settings.restoreCursor, 'done');
      expect(sink.local, isNotEmpty);
    },
  );

  test(
    'no restore was ever started: nothing is downloaded in the background',
    () async {
      final c = await app();
      settings.enabled = true;
      await c.read(backupSyncProvider).run();
      expect(server.fetchCalls, 0);
    },
  );

  group('erase', () {
    test(
      'turn off and erase: the account is emptied, the phone is not',
      () async {
        final c = await app();
        queue.all.addAll([workout(1), workout(2)]);
        await c.read(backupSyncProvider).enable();
        expect(server.sessions, hasLength(2));
        expect(await c.read(backupSyncProvider).disableAndErase(), isTrue);
        expect(server.sessions, isEmpty);
        expect(server.deleteCalls, 1);
        expect(settings.enabled, isFalse);
        expect(c.read(backupStatusProvider), BackupStatus.off);
        // The phone's own workouts are still there, waiting for a next "on".
        expect(queue.all, hasLength(2));
        expect(await queue.pendingCount(), 2);
      },
    );

    test('turning it on again uploads everything again', () async {
      final c = await app();
      queue.all.add(workout(1));
      await c.read(backupSyncProvider).enable();
      await c.read(backupSyncProvider).disableAndErase();
      await c.read(backupSyncProvider).enable();
      expect(server.sessions, hasLength(1));
    });

    test('the photo files go first, then the backup', () async {
      final body = _PhotoRemote();
      final c = await app(bodyRemote: body);
      queue.all.add(workout(1));
      await c.read(backupSyncProvider).enable();
      expect(await c.read(backupSyncProvider).disableAndErase(), isTrue);
      expect(body.removed, 1);
      expect(server.deleteCalls, 1);
    });

    test('photo files that cannot be removed: nothing is erased', () async {
      final body = _PhotoRemote()..failWith = const NetworkFailure();
      final c = await app(bodyRemote: body);
      queue.all.add(workout(1));
      await c.read(backupSyncProvider).enable();
      expect(await c.read(backupSyncProvider).disableAndErase(), isFalse);
      expect(server.deleteCalls, 0);
      expect(settings.enabled, isTrue);
      // The member can try again.
      body.failWith = null;
      expect(await c.read(backupSyncProvider).disableAndErase(), isTrue);
      expect(server.deleteCalls, 1);
    });

    test('signed out of the account: the erase still goes on', () async {
      final body = _PhotoRemote()..failWith = const UnauthorizedFailure();
      final c = await app(bodyRemote: body);
      queue.all.add(workout(1));
      await c.read(backupSyncProvider).enable();
      expect(await c.read(backupSyncProvider).disableAndErase(), isTrue);
    });

    test('the erase failing changes nothing', () async {
      final c = await app();
      queue.all.add(workout(1));
      await c.read(backupSyncProvider).enable();
      server.failWith = const NetworkFailure();
      expect(await c.read(backupSyncProvider).disableAndErase(), isFalse);
      expect(settings.enabled, isTrue);
      expect(server.sessions, hasLength(1));
    });
  });

  test(
    'sign out and remove: the phone is emptied, the account is not',
    () async {
      final c = await app();
      final repo = c.read(localWorkoutRepositoryProvider);
      await repo.saveSession(workout(1));
      queue.all.add(workout(1));
      await c.read(backupSyncProvider).enable();
      await c.read(backupSyncProvider).removeTrainingFromPhone();
      final history = await repo.loadHistory();
      expect((history as Success<List<WorkoutSession>>).value, isEmpty);
      expect(settings.enabled, isFalse);
      expect(settings.restoreCursor, isNull);
      expect(server.sessions, hasLength(1));
      expect(c.read(backupStatusProvider), BackupStatus.off);
    },
  );

  group('the other plan', () {
    WorkoutPlan named(String name) {
      final json = PlanTemplates.fiveDaySplit.toJson();
      ((json['days']! as List<Object?>).first!
          as Map<String, Object?>)['name'] = {
        'ar': 'س',
        'en': name,
      };
      return WorkoutPlan.fromJson(json);
    }

    Future<String?> firstDay(ProviderContainer c) async {
      final plan = await c.read(localWorkoutRepositoryProvider).loadPlan();
      return (plan as Success<WorkoutPlan?>).value?.days.first.name.en;
    }

    test('swapping puts the kept plan in use and keeps the other', () async {
      final c = await app();
      final repo = c.read(localWorkoutRepositoryProvider);
      await repo.savePlan(named('Mine'));
      await settings.setKeptPlan(
        jsonEncode(named('Other').toJson()),
        DateTime.now(),
      );
      final sync = c.read(backupSyncProvider);
      expect(sync.keptPlan(), isNotNull);
      expect(await sync.useKeptPlan(), isTrue);
      expect(await firstDay(c), 'Other');
      expect(settings.keptPlan, contains('Mine'));
      // And back again.
      expect(await sync.useKeptPlan(), isTrue);
      expect(await firstDay(c), 'Mine');
    });

    test('after 30 days it is gone', () async {
      final c = await app();
      await settings.setKeptPlan(
        jsonEncode(named('Old').toJson()),
        DateTime.now().subtract(const Duration(days: 31)),
      );
      final sync = c.read(backupSyncProvider);
      expect(sync.keptPlan(), isNull);
      expect(await sync.useKeptPlan(), isFalse);
    });

    test('a damaged kept plan is ignored', () async {
      final c = await app();
      await settings.setKeptPlan('{not json', DateTime.now());
      expect(c.read(backupSyncProvider).keptPlan(), isNull);
    });
  });
}
