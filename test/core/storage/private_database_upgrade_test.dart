import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/storage/private_database.dart';
import 'package:gym_tracker/features/gym/data/sqlite_coach_message_store.dart';
import 'package:gym_tracker/features/workout/data/local/workout_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test(
    'a version 1 file gets the nutrition tables and keeps its rows',
    () async {
      sqfliteFfiInit();
      final dir = await Directory.systemTemp.createTemp('azm_private_v1');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/${PrivateDatabase.fileName}';

      final old = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) async {
            await WorkoutDatabase.createBodyTables(db);
            await SqliteCoachMessageStore.createTables(db);
            await db.execute(
              'CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT)',
            );
            await db.insert('meta', {'key': 'body.pull_cursor', 'value': '7'});
          },
        ),
      );
      await old.close();

      final db = await PrivateDatabase.open(
        factory: databaseFactoryFfi,
        path: path,
      );
      addTearDown(db.close);
      expect(db.repaired, isFalse);
      expect(await db.database.getVersion(), 3);
      expect(await db.getMeta('body.pull_cursor'), '7');
      for (final table in [
        'nutrition_plans',
        'nutrition_days',
        'nutrition_shares',
      ]) {
        expect(await db.database.query(table), isEmpty, reason: table);
      }
    },
  );

  test('a version 2 file gets the meal columns and keeps its days', () async {
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp('azm_private_v2');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/${PrivateDatabase.fileName}';

    // nutrition_days as version 2 made it.
    Future<void> schema(Database db) async {
      await db.execute(
        'CREATE TABLE nutrition_days(source TEXT, day TEXT, followed TEXT, '
        'water_ml INTEGER, plan_version INTEGER, updated_at INTEGER NOT NULL, '
        'synced_at INTEGER, sync_problem TEXT, server_seq INTEGER, '
        'PRIMARY KEY(source, day))',
      );
      await db.insert('nutrition_days', {
        'source': 'cm1',
        'day': '2026-12-20',
        'followed': 'partly',
        'water_ml': 500,
        'updated_at': 7,
      });
    }

    final old = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(version: 2, onCreate: (db, _) => schema(db)),
    );
    await old.close();

    var db = await PrivateDatabase.open(
      factory: databaseFactoryFfi,
      path: path,
    );
    expect(await db.database.getVersion(), 3);
    final row = (await db.database.query('nutrition_days')).single;
    expect(
      (row['followed'], row['water_ml'], row['meals'], row['meals_total']),
      ('partly', 500, null, null),
    );
    // An older app sets the version back; the next upgrade finds the columns.
    await db.database.setVersion(2);
    await db.close();
    db = await PrivateDatabase.open(factory: databaseFactoryFfi, path: path);
    addTearDown(db.close);
    expect(db.repaired, isFalse);
    expect(await db.database.query('nutrition_days'), hasLength(1));
  });
}
