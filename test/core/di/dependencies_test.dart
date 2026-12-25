import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/storage/open_private_database.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_message.dart';
import 'package:gym_tracker/features/gym/domain/entities/coaching.dart';
import 'package:gym_tracker/features/gym/domain/entities/invite_code.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/nutrition/data/sqlite_nutrition_repository.dart';
import 'package:gym_tracker/features/nutrition/data/supabase_nutrition_remote.dart';
import 'package:gym_tracker/features/nutrition/domain/repositories/nutrition_repositories.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../features/body/helpers.dart';
import '../../features/nutrition/helpers.dart' show day, targets;

void main() {
  test(
    'init can run more than once (the app restarts in one process)',
    () async {
      SharedPreferences.setMockInitialValues({});
      await Dependencies.init();
      final first = Dependencies.workoutRepository;
      await Dependencies.init();
      expect(Dependencies.workoutRepository, isNot(same(first)));
    },
  );

  test(
    'without Supabase values, joining is "offline" and nobody is signed in',
    () async {
      SharedPreferences.setMockInitialValues({});
      await Dependencies.init();
      expect(Dependencies.accountRepository.session.isSignedIn, isFalse);
      final result = await Dependencies.gymRepository.redeem(
        InviteCode.tryParse('K7M2QX')!,
      );
      expect((result as Failed<RedeemOutcome>).failure, isA<NetworkFailure>());
      final memberships = await Dependencies.gymRepository.loadMemberships();
      expect((memberships as Success<List<Membership>>).value, isEmpty);
    },
  );

  test('the gym state is saved on the phone', () async {
    SharedPreferences.setMockInitialValues({});
    await Dependencies.init();
    await Dependencies.gymLocalRepository.saveOnboardingDone();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('gym.onboarding_done'), isTrue);
  });

  test('without a database nutrition is unavailable', () async {
    SharedPreferences.setMockInitialValues({});
    await Dependencies.init();
    expect(
      Dependencies.nutritionRepository,
      isA<UnavailableNutritionRepository>(),
    );
    expect(Dependencies.nutritionQueue, isA<EmptyNutritionQueue>());
    expect(Dependencies.nutritionRemote, isA<UnconfiguredNutritionRemote>());
    await Dependencies.nutritionRepository.clear();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(privateEraseNutritionKey), isTrue);
  });

  // Last: it gives the process a working database.
  test('body, messages and nutrition are in the private database', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    sqfliteFfiInit();
    final root = await Directory.systemTemp.createTemp('azm_di_test');
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          ..setMockMethodCallHandler(paths, (_) async => root.path);
    databaseFactory = databaseFactoryFfi;
    await databaseFactory.setDatabasesPath(root.path);
    addTearDown(() async {
      await Dependencies.workoutDatabase?.close();
      await Dependencies.privateDatabase?.close();
      Dependencies.workoutDatabase = null;
      Dependencies.privateDatabase = null;
      databaseFactory = null;
      messenger.setMockMethodCallHandler(paths, null);
      await root.delete(recursive: true);
    });

    await Dependencies.init();
    final private = Dependencies.privateDatabase!.database;
    await Dependencies.bodyRepository.upsert(entry(1));
    await Dependencies.coachMessageStore.enqueue(
      OutboxMessage(
        clientId: 'c1',
        membershipId: 'm1',
        body: 'hi',
        createdAt: DateTime.utc(2026),
      ),
    );
    final old = Dependencies.workoutDatabase!.database;
    for (final table in ['body_entries', 'coach_message_outbox']) {
      expect(await private.query(table), hasLength(1), reason: table);
      expect(await old.query(table), isEmpty, reason: table);
    }

    var changes = 0;
    Dependencies.nutritionRepository.changes.listen((_) => changes++);
    await Dependencies.nutritionRepository.saveDay(day('2026-12-20'));
    await Dependencies.nutritionRepository.saveOwnTargets(targets);
    expect(await private.query('nutrition_days'), hasLength(1));
    expect(await Dependencies.nutritionQueue.pending(), hasLength(1));
    await Dependencies.nutritionQueue.resetAll();
    await pumpEventQueue();
    expect(changes, 3, reason: 'the queue tells the screens too');
  });
}
