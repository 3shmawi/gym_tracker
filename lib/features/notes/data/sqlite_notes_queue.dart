import 'package:gym_tracker/features/notes/data/sqlite_notes_repository.dart';
import 'package:gym_tracker/features/notes/domain/entities/note.dart';
import 'package:gym_tracker/features/notes/domain/repositories/notes_queue.dart';
import 'package:sqflite/sqflite.dart';

/// [NotesQueue] on the `notes` table: rows with `synced_at` empty and no
/// `sync_problem`. Errors carry no note text ([NotesStoreError]).
class SqliteNotesQueue implements NotesQueue {
  new(this._db, {this.now = DateTime.now});

  final Database _db;
  final DateTime Function() now;

  static const _waiting = 'synced_at IS NULL AND sync_problem IS NULL';

  Future<T> _step<T>(String step, Future<T> Function() action) async {
    try {
      return await action();
    } on DatabaseException {
      throw NotesStoreError(step);
    }
  }

  @override
  Future<List<NoteUpload>> pending(int limit) => _step('pending', () async {
    final rows = await _db.query(
      'notes',
      where: _waiting,
      orderBy: 'updated_at, id',
      limit: limit,
    );
    final uploads = <NoteUpload>[];
    for (final row in rows) {
      final id = row['id']! as String;
      final updatedAt = DateTime.fromMicrosecondsSinceEpoch(
        row['updated_at']! as int,
        isUtc: true,
      );
      if (row['deleted'] == 1) {
        uploads.add(NoteUpload(id: id, updatedAt: updatedAt));
        continue;
      }
      try {
        uploads.add(
          NoteUpload(
            id: id,
            updatedAt: updatedAt,
            note: SqliteNotesRepository.fromRow(row),
          ),
        );
      } on Object {
        // Unreadable: never sent; load() sets it aside.
        await markProblem(id, 'unreadable');
      }
    }
    return uploads;
  });

  @override
  Future<void> markSynced(String id, DateTime updatedAt) =>
      _step('synced', () async {
        final version = updatedAt.toUtc().microsecondsSinceEpoch;
        // A deleted note's row has done its job.
        final gone = await _db.delete(
          'notes',
          where: 'id = ? AND updated_at = ? AND deleted = 1',
          whereArgs: [id, version],
        );
        if (gone > 0) return;
        await _db.update(
          'notes',
          {'synced_at': now().millisecondsSinceEpoch},
          where: 'id = ? AND updated_at = ?',
          whereArgs: [id, version],
        );
      });

  @override
  Future<void> markProblem(String id, String reason) =>
      _step('problem', () async {
        await _db.update(
          'notes',
          {'sync_problem': reason},
          where: 'id = ?',
          whereArgs: [id],
        );
      });

  @override
  Future<int> pendingCount() => _count(_waiting);

  @override
  Future<int> problemCount() => _count('sync_problem IS NOT NULL');

  Future<int> _count(String where) => _step(
    'count',
    () async =>
        Sqflite.firstIntValue(
          await _db.rawQuery('SELECT count(*) FROM notes WHERE $where'),
        ) ??
        0,
  );

  @override
  Future<void> resetAll() => _step('reset', () async {
    await _db.delete('notes', where: 'deleted = 1');
    await _db.update('notes', {'synced_at': null, 'sync_problem': null});
  });

  @override
  Future<int> addBackedUp(List<Note> notes) => _step('restore', () async {
    if (notes.isEmpty) return 0;
    final at = now().millisecondsSinceEpoch;
    var added = 0;
    await _db.transaction((txn) async {
      for (final n in notes) {
        await txn.insert('notes', {
          ...SqliteNotesRepository.toRow(n),
          'synced_at': at,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        // What an ignored insert returns differs by platform; the row count
        // of the last statement does not.
        added +=
            Sqflite.firstIntValue(await txn.rawQuery('SELECT changes()')) ?? 0;
      }
    });
    return added;
  });
}
