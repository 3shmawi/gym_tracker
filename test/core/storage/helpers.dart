import 'dart:convert';
import 'dart:io';

import 'package:gym_tracker/core/storage/private_database.dart';
import 'package:gym_tracker/features/gym/data/sqlite_coach_message_store.dart';
import 'package:gym_tracker/features/workout/data/local/workout_database.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A phone on real temporary files: `azm.db` in one folder, the private
/// database under `support/private/`.
class Phone {
  new _(this.root, this.prefs);

  final Directory root;
  final SharedPreferences prefs;

  static Future<Phone> create() async {
    sqfliteFfiInit();
    SharedPreferences.setMockInitialValues({});
    final root = await Directory.systemTemp.createTemp('azm_private_test');
    await Directory('${root.path}/databases').create();
    await Directory('${root.path}/support').create();
    return Phone._(root, await SharedPreferences.getInstance());
  }

  Directory get databases => Directory('${root.path}/databases');
  Directory get support => Directory('${root.path}/support');
  Directory get folder =>
      Directory('${support.path}/${PrivateDatabase.folderName}');
  String get workoutPath => '${databases.path}/${WorkoutDatabase.fileName}';
  String get privatePath => '${folder.path}/${PrivateDatabase.fileName}';

  Future<WorkoutDatabase> workout() => WorkoutDatabase.open(
    factory: databaseFactoryFfi,
    path: workoutPath,
    prefs: prefs,
  );

  Future<PrivateDatabase> private() async {
    await folder.create(recursive: true);
    return await PrivateDatabase.open(
      factory: databaseFactoryFfi,
      path: privatePath,
    );
  }

  Future<void> delete() => root.delete(recursive: true);
}

Map<String, Object?> entryRow(
  String id, {
  int updatedAt = 10,
  double weight = 81.5,
  String? note,
}) => {
  'id': id,
  'measured_at': 1,
  'source': 'self',
  'kind': 'manual',
  'gym_id': null,
  'weight_kg': weight,
  'body_fat_pct': 20.5,
  'muscle_kg': 35.0,
  'waist_cm': 88.0,
  'chest_cm': 100.0,
  'hips_cm': 98.0,
  'arm_cm': 35.0,
  'thigh_cm': 55.0,
  'neck_cm': 38.0,
  'body_water_kg': 44.0,
  'visceral_fat': 7,
  'bmr_kcal': 1700,
  'inbody_score': 80,
  'note': note,
  'created_at': 2,
  'updated_at': updatedAt,
  'deleted': 0,
  'server_seq': 4,
  'synced_at': 5,
  'sync_problem': 'why',
};

Map<String, Object?> photoRow(String id, {int deleted = 0, String? path}) => {
  'id': id,
  'entry_id': 'e1',
  'pose': 'front',
  'local_path': path,
  'created_at': 3,
  'deleted': deleted,
  'uploaded_at': 4,
  'synced_at': 5,
  'server_seq': 6,
};

Map<String, Object?> cacheRow(String id, {String body = 'hello'}) => {
  'membership_id': 'm1',
  'id': id,
  'from_coach': 1,
  'mine': 0,
  'body': body,
  'deleted': 0,
  'created_at': 7,
};

Map<String, Object?> outboxRow(String id, {String body = 'hi coach'}) => {
  'client_id': id,
  'membership_id': 'm1',
  'body': body,
  'created_at': 8,
  'state': 'failed',
  'problem': 'x',
};

const String cacheTable = SqliteCoachMessageStore.cacheTable;
const String outboxTable = SqliteCoachMessageStore.outboxTable;
const List<String> movedTables = [
  'body_entries',
  'body_photos',
  cacheTable,
  outboxTable,
];

/// One row in each of the four tables.
Future<void> fill(Database db, {String suffix = '1'}) async {
  await db.insert('body_entries', entryRow('e$suffix', note: 'a note'));
  await db.insert('body_photos', photoRow('p$suffix', path: 'p.jpg'));
  await db.insert(cacheTable, cacheRow('c$suffix'));
  await db.insert(outboxTable, outboxRow('o$suffix'));
}

/// Every row of the four tables, to compare before and after.
Future<Map<String, List<Map<String, Object?>>>> dump(Database db) async => {
  for (final table in movedTables)
    table: await db.query(
      table,
      orderBy: table == outboxTable ? 'client_id' : 'id',
    ),
};

/// Whether [text] is anywhere in the database's files.
bool filesContain(String path, String text) {
  final needle = latin1.decode(utf8.encode(text));
  for (final suffix in ['', '-wal', '-journal']) {
    final file = File('$path$suffix');
    if (file.existsSync() &&
        latin1.decode(file.readAsBytesSync()).contains(needle)) {
      return true;
    }
  }
  return false;
}
