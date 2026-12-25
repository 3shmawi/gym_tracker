import 'package:gym_tracker/core/storage/private_database.dart';
import 'package:gym_tracker/features/body/data/sqlite_body_queue.dart';
import 'package:gym_tracker/features/gym/data/sqlite_coach_message_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

/// A step of the move failed. Carries the step only: sqflite errors quote the
/// SQL and its values, which here are measurements and messages.
class PrivateMoveError implements Exception {
  const new(this.step);

  final String step;

  @override
  String toString() => 'PrivateMoveError($step)';
}

/// `meta` key: the first move ran, so the preferences' cursors are not read
/// again.
const privateMovedKey = 'moved_v1';

/// The pull cursors, under the same names in the preferences (before) and in
/// the private file's `meta` (now).
const List<String> privateCursorKeys = [
  SqliteBodyQueue.cursorKey,
  SqliteBodyQueue.photoCursorKey,
];

/// Moves the body and coach rows of `azm.db` ([from]) into the private file
/// ([to]). Runs on every start, because an older app version installed again
/// writes to the old tables.
///
/// The order matters: the rows are copied and checked in one transaction,
/// and only then deleted from [from]. Stopped anywhere, the next start
/// finishes the job without doubling anything.
Future<void> movePrivateRows({
  required Database from,
  required bool fromRepaired,
  required PrivateDatabase to,
  required SharedPreferences prefs,
}) async {
  var step = 'read';
  try {
    final entries = await from.query('body_entries');
    final photos = await from.query('body_photos');
    final cache = await from.query(SqliteCoachMessageStore.cacheTable);
    final outbox = await from.query(SqliteCoachMessageStore.outboxTable);
    // Measurements that could not be read hold the same data.
    final unreadable = await from.query(
      'quarantine',
      columns: ['kind', 'raw', 'at'],
      where: "kind = 'body'",
    );
    final any =
        entries.isNotEmpty ||
        photos.isNotEmpty ||
        cache.isNotEmpty ||
        outbox.isNotEmpty ||
        unreadable.isNotEmpty;

    step = 'copy';
    await to.database.transaction((txn) async {
      if (any) {
        await _copyEntries(txn, entries);
        await _copyPhotos(txn, photos);
        await _copyNew(txn, SqliteCoachMessageStore.cacheTable, cache);
        await _copyNew(txn, SqliteCoachMessageStore.outboxTable, outbox);
        await _copyUnreadable(txn, unreadable);
      }
      final moved = await txn.query(
        'meta',
        where: 'key = ?',
        whereArgs: [privateMovedKey],
      );
      if (moved.isEmpty) {
        // A cursor says "read up to here". It is only true when both files
        // are the ones it was written for.
        if (!fromRepaired && !to.repaired) {
          for (final key in privateCursorKeys) {
            final value = prefs.get(key);
            if (value is! int) continue;
            await txn.insert('meta', {
              'key': key,
              'value': '$value',
            }, conflictAlgorithm: ConflictAlgorithm.replace);
          }
        }
        await txn.insert('meta', {'key': privateMovedKey, 'value': '1'});
      }
      // Any row that did not arrive throws, and nothing is committed.
      if (any) {
        await _verify(txn, 'body_entries', ['id'], entries);
        await _verify(txn, 'body_photos', ['id'], photos);
        await _verify(txn, SqliteCoachMessageStore.cacheTable, [
          'membership_id',
          'id',
        ], cache);
        await _verify(txn, SqliteCoachMessageStore.outboxTable, [
          'client_id',
        ], outbox);
        await _verify(txn, 'quarantine', ['kind', 'raw', 'at'], unreadable);
      }
    });

    step = 'prefs';
    for (final key in privateCursorKeys) {
      if (prefs.containsKey(key)) await prefs.remove(key);
    }

    if (!any) return;
    step = 'delete';
    // Zeroes what is deleted, so the file that is backed up doesn't keep it.
    await from.rawQuery('PRAGMA secure_delete = ON');
    await from.transaction((txn) async {
      await txn.delete('body_entries');
      await txn.delete('body_photos');
      await txn.delete(SqliteCoachMessageStore.cacheTable);
      await txn.delete(SqliteCoachMessageStore.outboxTable);
      await txn.delete('quarantine', where: "kind = 'body'");
    });
    // Best effort: pages freed earlier, and a write-ahead log, if any.
    try {
      await from.execute('VACUUM');
      await from.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    } on Object {
      // The rows are deleted and zeroed already.
    }
  } on Object {
    throw PrivateMoveError(step);
  }
}

/// The same id in both files: the newest `updated_at` wins, a tie keeps the
/// private row.
Future<void> _copyEntries(
  Transaction txn,
  List<Map<String, Object?>> rows,
) async {
  final kept = {
    for (final row in await txn.query(
      'body_entries',
      columns: ['id', 'updated_at'],
    ))
      row['id']: row['updated_at']! as int,
  };
  final batch = txn.batch();
  for (final row in rows) {
    final mine = kept[row['id']];
    if (mine != null && (row['updated_at']! as int) <= mine) continue;
    batch.insert(
      'body_entries',
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
  await batch.commit(noResult: true);
}

/// The same id in both files: a delete wins, else the private row stays.
Future<void> _copyPhotos(
  Transaction txn,
  List<Map<String, Object?>> rows,
) async {
  final kept = {
    for (final row in await txn.query(
      'body_photos',
      columns: ['id', 'deleted'],
    ))
      row['id']: row['deleted'],
  };
  final batch = txn.batch();
  for (final row in rows) {
    final known = kept.containsKey(row['id']);
    if (known && !(row['deleted'] == 1 && kept[row['id']] != 1)) continue;
    batch.insert(
      'body_photos',
      row,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
  await batch.commit(noResult: true);
}

/// Adds the rows the private table doesn't have.
Future<void> _copyNew(
  Transaction txn,
  String table,
  List<Map<String, Object?>> rows,
) async {
  final batch = txn.batch();
  for (final row in rows) {
    batch.insert(table, row, conflictAlgorithm: ConflictAlgorithm.ignore);
  }
  await batch.commit(noResult: true);
}

/// `quarantine` rows have no key of their own that survives the move.
Future<void> _copyUnreadable(
  Transaction txn,
  List<Map<String, Object?>> rows,
) async {
  for (final row in rows) {
    final there = await txn.query(
      'quarantine',
      where: 'kind = ? AND raw = ? AND at = ?',
      whereArgs: [row['kind'], row['raw'], row['at']],
    );
    if (there.isEmpty) await txn.insert('quarantine', row);
  }
}

Future<void> _verify(
  Transaction txn,
  String table,
  List<String> key,
  List<Map<String, Object?>> rows,
) async {
  if (rows.isEmpty) return;
  String of(Map<String, Object?> row) =>
      [for (final column in key) row[column]].join('\u0000');
  final there = {
    for (final row in await txn.query(table, columns: key)) of(row),
  };
  if (rows.any((row) => !there.contains(of(row)))) {
    throw const PrivateMoveError('verify');
  }
}
