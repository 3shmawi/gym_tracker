import 'dart:io';

import 'package:gym_tracker/core/device/backup_exclusion.dart';
import 'package:gym_tracker/core/storage/move_private_rows.dart';
import 'package:gym_tracker/core/storage/private_database.dart';
import 'package:gym_tracker/features/gym/data/sqlite_coach_message_store.dart';
import 'package:gym_tracker/features/nutrition/data/sqlite_nutrition_repository.dart';
import 'package:gym_tracker/features/workout/data/local/open_workout_repository.dart';
import 'package:gym_tracker/features/workout/data/local/workout_database.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

/// The private database could not be used this start. Carries one word for
/// the step: no path, SQL or value reaches a report.
class PrivateDatabaseError implements Exception {
  const new(this.step);

  final String step;

  @override
  String toString() => 'PrivateDatabaseError($step)';
}

/// Preferences keys: the member erased their body data, or signed out, on a
/// start where the private file could not be used. The rows are erased from
/// both files before anything reads them again, so they never come back for
/// the next person on this phone.
const privateEraseBodyKey = 'private.erase_body';
const privateEraseMessagesKey = 'private.erase_messages';

/// The same for nutrition, which only ever was in the private file.
const privateEraseNutritionKey = 'private.erase_nutrition';

/// The private database for this start, with what `azm.db` still held moved
/// into it. Never throws. Null means body measurements and stored messages
/// are unavailable this start and nothing may be written to the private file:
/// the rows in `azm.db` are untouched and the next start tries again.
Future<PrivateDatabase?> openPrivateDatabase({
  required WorkoutDatabase? workout,
  required SharedPreferences prefs,
  required DatabaseEvent onEvent,
  required void Function(Object error, StackTrace stack) onError,
  DatabaseFactory? factory,
  Future<Directory> Function()? support,
  Future<bool> Function(Directory)? exclude,
  String? workoutFolder,
}) async {
  PrivateDatabase? db;
  var reason = 'open';
  var step = 'open';
  try {
    // azm.db was rebuilt empty: a cursor left in the preferences would say
    // the account was already read. Removed now, in case the move waits for
    // another start.
    if (workout != null && workout.report.repaired) {
      for (final key in privateCursorKeys) {
        await prefs.remove(key);
      }
    }
    final root = await (support ?? getApplicationSupportDirectory)();
    final folder = Directory(
      '${root.path}${Platform.pathSeparator}${PrivateDatabase.folderName}',
    );
    await folder.create(recursive: true);
    // Every start, before the file is opened: the flag can get lost.
    // A failure is reported by BackupExclusion and doesn't stop us.
    await (exclude ?? BackupExclusion.exclude)(folder);
    db = await PrivateDatabase.open(
      factory: factory ?? databaseFactory,
      path:
          '${folder.path}${Platform.pathSeparator}${PrivateDatabase.fileName}',
    );
    await _takeSetAsideFiles(folder, workoutFolder);
    reason = 'erase';
    step = 'erase';
    await _eraseWaiting(workout?.database, db, prefs);
    if (workout != null) {
      reason = 'move';
      step = 'move';
      await movePrivateRows(
        from: workout.database,
        fromRepaired: workout.report.repaired,
        to: db,
        prefs: prefs,
      );
    } else if (await db.getMeta(privateMovedKey) == null) {
      // The rows may still be in azm.db: an empty Body screen would look
      // like they were lost.
      reason = 'no_workout_db';
      step = 'no_workout_db';
      throw const PrivateDatabaseError('no_workout_db');
    }
    if (db.repaired) onEvent('private_db_failed', {'reason': 'repaired'});
    return db;
  } on Object catch (error, stack) {
    try {
      await db?.close();
    } on Object {
      // Nothing left to do with it.
    }
    if (error is PrivateMoveError) step = 'move:${error.step}';
    onEvent('private_db_failed', {'reason': reason});
    onError(PrivateDatabaseError(step), stack);
    return null;
  }
}

/// Finishes an erase that was asked for while the file could not be used.
/// Without azm.db the body and message erases can't be finished, and the
/// private file stays unused: a request left standing would later erase new
/// entries. Nutrition is only in the private file, so it is always erased.
Future<void> _eraseWaiting(
  Database? workout,
  PrivateDatabase db,
  SharedPreferences prefs,
) async {
  if (prefs.getBool(privateEraseNutritionKey) ?? false) {
    await db.database.rawQuery('PRAGMA secure_delete = ON');
    await db.database.transaction(SqliteNutritionRepository.eraseAll);
    await prefs.remove(privateEraseNutritionKey);
  }
  final body = prefs.getBool(privateEraseBodyKey) ?? false;
  final messages = prefs.getBool(privateEraseMessagesKey) ?? false;
  if (!body && !messages) return;
  if (workout == null) throw const PrivateDatabaseError('erase');
  await workout.rawQuery('PRAGMA secure_delete = ON');
  for (final file in [workout, db.database]) {
    await file.transaction((txn) async {
      if (body) {
        await txn.delete('body_entries');
        await txn.delete('body_photos');
        await txn.delete('quarantine', where: "kind = 'body'");
      }
      if (messages) {
        await txn.delete(SqliteCoachMessageStore.cacheTable);
        await txn.delete(SqliteCoachMessageStore.outboxTable);
      }
    });
  }
  if (body) {
    for (final key in privateCursorKeys) {
      await db.setMeta(key, null);
      await prefs.remove(key);
    }
  }
  await prefs.remove(privateEraseBodyKey);
  await prefs.remove(privateEraseMessagesKey);
}

/// A damaged `azm.db` set aside earlier may hold measurements and messages:
/// it goes into the folder that is left out of the backup. Best effort.
Future<void> _takeSetAsideFiles(Directory folder, String? from) async {
  try {
    final source = Directory(from ?? await getDatabasesPath());
    final files = source.listSync().whereType<File>();
    for (final file in files) {
      final name = file.uri.pathSegments.last;
      if (!name.startsWith('${WorkoutDatabase.fileName}.corrupt-')) continue;
      try {
        await file.rename('${folder.path}${Platform.pathSeparator}$name');
      } on FileSystemException {
        // Stays where it is; tried again next start.
      }
    }
  } on Object {
    // No database folder to look in.
  }
}
