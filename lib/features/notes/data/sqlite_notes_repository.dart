import 'dart:convert';

import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/notes/domain/entities/note.dart';
import 'package:gym_tracker/features/notes/domain/repositories/notes_repository.dart';
import 'package:gym_tracker/features/notes/domain/usecases/note_rules.dart';
import 'package:sqflite/sqflite.dart';

/// A database step on the notes table failed. Carries the step only: sqflite
/// errors quote the SQL and its arguments, which would put a note's text in
/// error reports (docs/designs/notes.md §2).
class NotesStoreError implements Exception {
  const new(this.step);

  final String step;

  @override
  String toString() => 'NotesStoreError($step)';
}

/// The notes in the phone's database (`notes`, schema version 2). Times are
/// microseconds since the epoch, UTC. A deleted note that was backed up stays
/// as a row (`deleted = 1`, empty text) until the backup deletes it too; one
/// never backed up is removed at once.
class SqliteNotesRepository implements NotesRepository {
  const new(this._db);

  final DatabaseExecutor _db;

  static Map<String, Object?> toRow(Note n) => {
    'id': n.id,
    'body': n.body,
    'exercise_id': n.exerciseId,
    'day_id': n.dayId,
    'created_at': n.createdAt.toUtc().microsecondsSinceEpoch,
    'updated_at': n.updatedAt.toUtc().microsecondsSinceEpoch,
  };

  /// A stored row as a note; throws when the row breaks the rules (a
  /// hand-edited or damaged database).
  static Note fromRow(Map<String, Object?> row) {
    final body = row['body']! as String;
    if (NoteRules.check(body) != null || NoteRules.clean(body) != body) {
      throw const FormatException('note body');
    }
    final exerciseId = row['exercise_id'] as String?;
    final dayId = row['day_id'] as String?;
    if ((exerciseId != null && !NoteRules.isId(exerciseId)) ||
        (dayId != null && !NoteRules.isId(dayId))) {
      throw const FormatException('note link');
    }
    return Note(
      id: row['id']! as String,
      body: body,
      exerciseId: exerciseId,
      dayId: dayId,
      createdAt: DateTime.fromMicrosecondsSinceEpoch(
        row['created_at']! as int,
        isUtc: true,
      ),
      updatedAt: DateTime.fromMicrosecondsSinceEpoch(
        row['updated_at']! as int,
        isUtc: true,
      ),
    );
  }

  Future<T> _step<T>(String step, Future<T> Function() action) async {
    try {
      return await action();
    } on DatabaseException {
      throw NotesStoreError(step);
    }
  }

  @override
  Future<Result<List<Note>>> load({String? exerciseId}) => guard(
    () => _step('load', () async {
      final rows = await _db.query(
        'notes',
        where: exerciseId == null
            ? 'deleted = 0'
            : 'deleted = 0 AND exercise_id = ?',
        whereArgs: exerciseId == null ? null : [exerciseId],
        orderBy: 'created_at, id',
      );
      final notes = <Note>[];
      for (final row in rows) {
        try {
          notes.add(fromRow(row));
        } on Object {
          // A row we can't read is set aside, not an error screen for ever.
          await _db.insert('quarantine', {
            'kind': 'note',
            'raw': jsonEncode(row),
            'at': DateTime.now().millisecondsSinceEpoch,
          });
          await _db.delete('notes', where: 'id = ?', whereArgs: [row['id']]);
        }
      }
      return notes;
    }),
    retries: 0,
  );

  @override
  Future<Result<Map<String, Note>>> latestByExercise() => guard(
    () => _step('latest', () async {
      // SQLite returns the row holding max() for each group.
      final rows = await _db.rawQuery(
        'SELECT *, max(created_at) FROM notes '
        'WHERE deleted = 0 AND exercise_id IS NOT NULL '
        'GROUP BY exercise_id',
      );
      final latest = <String, Note>{};
      for (final row in rows) {
        try {
          final note = fromRow(row);
          latest[note.exerciseId!] = note;
        } on Object {
          // Unreadable: left for load() to set aside; no hint for it.
        }
      }
      return latest;
    }),
    retries: 0,
  );

  @override
  Future<Result<int>> count() => guard(
    () => _step('count', () async {
      final rows = await _db.rawQuery('SELECT count(*) AS n FROM notes');
      return rows.first['n']! as int;
    }),
    retries: 0,
  );

  @override
  Future<Result<void>> add(Note note) => guard(
    () => _step('add', () async {
      await _db.insert('notes', toRow(note));
    }),
    retries: 0,
  );

  @override
  Future<Result<void>> update(Note note) => guard(
    () => _step('update', () async {
      final changed = await _db.update(
        'notes',
        {
          ...toRow(note)
            ..remove('id')
            ..remove('created_at'),
          'synced_at': null,
          'sync_problem': null,
        },
        where: 'id = ? AND deleted = 0',
        whereArgs: [note.id],
      );
      if (changed == 0) throw const NotFoundFailure();
    }),
    retries: 0,
  );

  @override
  Future<Result<void>> delete(String id) => guard(
    () => _step('delete', () async {
      // Never backed up: nothing to delete anywhere else.
      final gone = await _db.delete(
        'notes',
        where: 'id = ? AND synced_at IS NULL',
        whereArgs: [id],
      );
      if (gone > 0) return;
      await _db.update(
        'notes',
        {
          'deleted': 1,
          'body': '',
          'updated_at': DateTime.now().toUtc().microsecondsSinceEpoch,
          'synced_at': null,
          'sync_problem': null,
        },
        where: 'id = ?',
        whereArgs: [id],
      );
    }),
    retries: 0,
  );

  @override
  Future<Result<void>> clear() => guard(
    () => _step('clear', () async {
      await _db.delete('notes');
    }),
    retries: 0,
  );
}

/// No notes store this start (the phone's database didn't open; the
/// workouts use the preferences). Every call says so; nothing is written.
class UnavailableNotesRepository implements NotesRepository {
  const new();

  static const _no = Failed<Never>(NotesFailure(NotesProblem.unavailable));

  @override
  Future<Result<List<Note>>> load({String? exerciseId}) async => _no;

  @override
  Future<Result<Map<String, Note>>> latestByExercise() async => _no;

  @override
  Future<Result<int>> count() async => _no;

  @override
  Future<Result<void>> add(Note note) async => _no;

  @override
  Future<Result<void>> update(Note note) async => _no;

  @override
  Future<Result<void>> delete(String id) async => _no;

  @override
  Future<Result<void>> clear() async => const Success(null);
}
