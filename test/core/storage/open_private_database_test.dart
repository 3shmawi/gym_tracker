import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/storage/move_private_rows.dart';
import 'package:gym_tracker/core/storage/open_private_database.dart';
import 'package:gym_tracker/core/storage/private_database.dart';
import 'package:gym_tracker/features/body/data/sqlite_body_queue.dart';
import 'package:gym_tracker/features/body/data/sqlite_body_repository.dart';
import 'package:gym_tracker/features/gym/data/in_memory_coach_message_store.dart';
import 'package:gym_tracker/features/nutrition/data/sqlite_nutrition_repository.dart';
import 'package:gym_tracker/features/workout/data/local/workout_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers.dart';

void main() {
  late Phone phone;
  late WorkoutDatabase workout;
  PrivateDatabase? private;
  late List<(String, Map<String, Object>)> events;
  late List<Object> errors;

  setUp(() async {
    phone = await Phone.create();
    workout = await phone.workout();
    events = [];
    errors = [];
  });
  tearDown(() async {
    await private?.close();
    private = null;
    await workout.close();
    await phone.delete();
  });

  Future<PrivateDatabase?> open({
    bool noWorkout = false,
    Future<bool> Function(Directory)? exclude,
  }) async {
    await private?.close();
    return private = await openPrivateDatabase(
      workout: noWorkout ? null : workout,
      prefs: phone.prefs,
      onEvent: (name, data) => events.add((name, data)),
      onError: (error, stack) => errors.add(error),
      factory: databaseFactoryFfi,
      support: () async => phone.support,
      exclude: exclude ?? (_) async => true,
      workoutFolder: phone.databases.path,
    );
  }

  List<Object?> reasons() => [for (final (_, data) in events) data['reason']];

  Future<int> cursor() =>
      SqliteBodyQueue(private!.database, phone.prefs).pullCursor();

  test('the folder is left out before the file exists, every start', () async {
    final seen = <(String, bool)>[];
    Future<bool> exclude(Directory dir) async {
      seen.add((
        dir.path,
        dir.existsSync() && File(phone.privatePath).existsSync(),
      ));
      return true;
    }

    await open(exclude: exclude);
    await open(exclude: exclude);
    expect(seen, [(phone.folder.path, false), (phone.folder.path, true)]);
    expect(File(phone.privatePath).existsSync(), isTrue);
    expect(events, isEmpty);
  });

  test('still opens when the folder could not be left out', () async {
    expect(await open(exclude: (_) async => false), isNotNull);
  });

  test('a damaged file is set aside inside private/', () async {
    await phone.folder.create(recursive: true);
    File(phone.privatePath).writeAsStringSync('not a database' * 200);
    await phone.prefs.setInt('body.pull_cursor', 42);
    final db = await open();
    expect(db!.repaired, isTrue);
    expect(reasons(), ['repaired']);
    expect(await cursor(), 0);
    await fill(db.database);
    expect(
      phone.folder.listSync().where((f) => f.path.contains('.corrupt-')),
      isNotEmpty,
    );
  });

  test('a set-aside azm.db moves into private/', () async {
    const name = '${WorkoutDatabase.fileName}.corrupt-1';
    for (final file in [name, '$name-journal']) {
      File('${phone.databases.path}/$file').writeAsStringSync('old');
    }
    await open();
    for (final file in [name, '$name-journal']) {
      expect(File('${phone.folder.path}/$file').existsSync(), isTrue);
      expect(File('${phone.databases.path}/$file').existsSync(), isFalse);
    }
    expect(File(phone.workoutPath).existsSync(), isTrue);
  });

  test('without azm.db: unavailable until the first move ran', () async {
    expect(await open(noWorkout: true), isNull);
    expect(reasons(), ['no_workout_db']);
    expect('${errors.single}', 'PrivateDatabaseError(no_workout_db)');

    await open();
    events.clear();
    final db = await open(noWorkout: true);
    expect(await db!.getMeta(privateMovedKey), '1');
    expect(events, isEmpty);
  });

  test('a failed move: nothing is used, workouts still read', () async {
    await fill(workout.database);
    await (await phone.private()).close();
    final raw = await databaseFactoryFfi.openDatabase(phone.privatePath);
    await raw.execute(
      'CREATE TRIGGER stop BEFORE INSERT ON body_entries '
      "BEGIN SELECT RAISE(ABORT, 'a note'); END",
    );
    await raw.close();

    expect(await open(), isNull);
    expect(reasons(), ['move']);
    expect('${errors.single}', 'PrivateDatabaseError(move:copy)');
    expect(await workout.database.query('body_entries'), hasLength(1));
    expect(await workout.sessions.readAll(), isEmpty);
  });

  test('a file that cannot be made reports the step only', () async {
    File(phone.folder.path).writeAsStringSync('in the way');
    expect(await open(), isNull);
    expect(reasons(), ['open']);
    expect('${errors.single}', 'PrivateDatabaseError(open)');
  });

  test('a rebuilt azm.db drops the cursors even if the open fails', () async {
    await phone.prefs.setInt('body.pull_cursor', 42);
    await workout.close();
    File(phone.workoutPath).writeAsStringSync('not a database' * 200);
    workout = await phone.workout();
    expect(workout.report.repaired, isTrue);
    File(phone.folder.path).writeAsStringSync('in the way');
    expect(await open(), isNull);
    expect(phone.prefs.containsKey('body.pull_cursor'), isFalse);
  });

  test('restored phone backup: everything is pulled again', () async {
    await fill(workout.database);
    await phone.prefs.setInt('body.pull_cursor', 42);
    await open();
    expect(await cursor(), 42);
    await private!.close();
    private = null;
    await phone.folder.delete(recursive: true);

    final db = await open();
    for (final table in movedTables) {
      expect(await db!.database.query(table), isEmpty, reason: table);
    }
    expect(await cursor(), 0);
  });

  test('old backup restored: rows and cursor come over', () async {
    await fill(workout.database);
    await phone.prefs.setInt('body.pull_cursor', 42);
    expect(phone.folder.existsSync(), isFalse);
    final db = await open();
    for (final table in movedTables) {
      expect(await db!.database.query(table), hasLength(1), reason: table);
    }
    expect(await cursor(), 42);
  });

  group('an erase asked for while the file could not be used', () {
    test('body rows go from both files and never come back', () async {
      await fill(workout.database);
      await open();
      await fill(workout.database, suffix: '2');
      await SqliteBodyQueue(private!.database, phone.prefs).setPullCursor(9);
      await UnavailableBodyRepository(
        onClear: () => phone.prefs.setBool(privateEraseBodyKey, true),
      ).clear();

      final db = await open();
      expect(await db!.database.query('body_entries'), isEmpty);
      expect(await db.database.query('body_photos'), isEmpty);
      expect(await workout.database.query('body_entries'), isEmpty);
      expect(await cursor(), 0);
      expect(await db.database.query(cacheTable), hasLength(2));

      // Done once: what is added later stays.
      await fill(db.database, suffix: '3');
      final again = await open();
      expect(await again!.database.query('body_entries'), hasLength(1));
    });

    test('messages go from both files, measurements stay', () async {
      await fill(workout.database);
      await InMemoryCoachMessageStore(
        onClear: () => phone.prefs.setBool(privateEraseMessagesKey, true),
      ).clearAll();

      final db = await open();
      expect(await db!.database.query(cacheTable), isEmpty);
      expect(await db.database.query(outboxTable), isEmpty);
      expect(await workout.database.query(outboxTable), isEmpty);
      expect(await db.database.query('body_entries'), hasLength(1));
    });

    test('without azm.db it waits, and nothing is used', () async {
      await open();
      await phone.prefs.setBool(privateEraseBodyKey, true);
      expect(await open(noWorkout: true), isNull);
      expect(reasons(), ['erase']);
      expect(phone.prefs.getBool(privateEraseBodyKey), isTrue);
    });

    Future<void> fillNutrition() async {
      final db = private!.database;
      await db.insert('nutrition_days', {
        'source': '',
        'day': '2026-12-20',
        'updated_at': 1,
      });
      await db.insert('nutrition_plans', {
        'source': '',
        'body': '{}',
        'version': 1,
      });
      await db.insert('nutrition_shares', {
        'membership_id': 'm',
        'since': '2026-12-20',
      });
      await private!.setMeta('nutrition.hide_calories', '1');
    }

    Future<void> askToErase() => UnavailableNutritionRepository(
      onClear: () => phone.prefs.setBool(privateEraseNutritionKey, true),
    ).clear();

    Future<void> expectNoNutrition(PrivateDatabase db) async {
      for (final table in [
        'nutrition_days',
        'nutrition_plans',
        'nutrition_shares',
      ]) {
        expect(await db.database.query(table), isEmpty, reason: table);
      }
      expect(await db.getMeta('nutrition.hide_calories'), isNull);
      expect(phone.prefs.getBool(privateEraseNutritionKey), isNull);
    }

    test('nutrition goes, measurements stay', () async {
      await fill(workout.database);
      await open();
      await fillNutrition();
      await askToErase();
      final db = await open();
      await expectNoNutrition(db!);
      expect(await db.database.query('body_entries'), hasLength(1));
    });

    test('nutrition goes even without azm.db', () async {
      await open();
      await fillNutrition();
      await askToErase();
      final db = await open(noWorkout: true);
      await expectNoNutrition(db!);
    });
  });
}
