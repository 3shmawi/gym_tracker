import 'package:gym_tracker/core/storage/set_aside_database.dart';
import 'package:gym_tracker/features/gym/data/sqlite_coach_message_store.dart';
import 'package:gym_tracker/features/nutrition/data/sqlite_nutrition_repository.dart';
import 'package:gym_tracker/features/workout/data/local/workout_database.dart';
import 'package:sqflite/sqflite.dart';

/// The phone's second database, for what must stay out of the phone's own
/// backup (docs/designs/private_phone_data.md): body measurements and photo
/// rows, the coach message cache and outbox, nutrition (targets, days, shares;
/// version 2; meal ticks, version 3), and `meta` (what has to be kept
/// or lost together with those rows, like the pull cursors). `quarantine`
/// holds the measurements that could not be read.
///
/// The file is `<app support>/private/azm_private.db`; the folder is what is
/// left out of the backup.
class PrivateDatabase {
  new _(this.database, {required this.repaired});

  final Database database;

  /// The file was unreadable and a new one was made.
  final bool repaired;

  static const version = 3;
  static const fileName = 'azm_private.db';
  static const folderName = 'private';

  /// Opens (and if needed creates or repairs) the database at [path]. A file
  /// that can't be opened is set aside in the same folder; a failed schema
  /// step throws [DatabaseUpgradeException] and keeps the file.
  static Future<PrivateDatabase> open({
    required DatabaseFactory factory,
    required String path,
    DateTime Function() now = DateTime.now,
  }) async {
    try {
      return PrivateDatabase._(await _open(factory, path), repaired: false);
    } on DatabaseException {
      if (path == inMemoryDatabasePath) rethrow;
      await setAsideDatabaseFiles(path, now());
      return PrivateDatabase._(await _open(factory, path), repaired: true);
    }
  }

  static Future<Database> _open(DatabaseFactory factory, String path) async {
    final db = await factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: version,
        onCreate: (db, to) => _schema(db, 0, to),
        onUpgrade: _schema,
      ),
    );
    // Opening a damaged file can succeed; reading it is what fails.
    try {
      await db.rawQuery('SELECT count(*) FROM sqlite_master');
    } on Object {
      await db.close();
      rethrow;
    }
    return db;
  }

  static Future<void> _schema(Database db, int from, int to) async {
    try {
      await WorkoutDatabase.createBodyTables(db);
      await SqliteCoachMessageStore.createTables(db);
      await SqliteNutritionRepository.createTables(db);
      await SqliteNutritionRepository.addMealColumns(db);
      await db.execute(
        'CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT)',
      );
      await db.execute('''
CREATE TABLE IF NOT EXISTS quarantine(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  kind TEXT NOT NULL,
  raw TEXT NOT NULL,
  at INTEGER NOT NULL
)''');
    } on Object catch (error) {
      throw DatabaseUpgradeException(from, to, error.runtimeType.toString());
    }
  }

  Future<String?> getMeta(String key) async {
    final rows = await database.query(
      'meta',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
    );
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  /// Null removes the key.
  Future<void> setMeta(String key, String? value) async {
    if (value == null) {
      await database.delete('meta', where: 'key = ?', whereArgs: [key]);
    } else {
      await database.insert('meta', {
        'key': key,
        'value': value,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  Future<void> close() => database.close();
}
