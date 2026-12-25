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
      expect(await db.database.getVersion(), 2);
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
}
