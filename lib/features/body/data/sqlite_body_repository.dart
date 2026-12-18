import 'dart:async';
import 'dart:convert';

import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';
import 'package:sqflite/sqflite.dart';

/// A database step on the body tables failed. Carries the step only: sqflite
/// errors quote the SQL and its arguments, which would put a measurement or
/// a note in error reports.
class BodyStoreError implements Exception {
  const new(this.step);

  final String step;

  @override
  String toString() => 'BodyStoreError($step)';
}

/// The measurements in the phone's database (`body_entries`, schema version
/// 3). Times are microseconds since the epoch, UTC. `server_seq` is null for a
/// row the account has never had, 0 for one it has (position not read yet).
class SqliteBodyRepository implements BodyRepository {
  new(this._db, {DateTime Function()? now}) : _now = now ?? DateTime.now;

  final Database _db;
  final DateTime Function() _now;
  final _changes = StreamController<void>.broadcast();

  @override
  Stream<void> get changes => _changes.stream;

  static Map<String, Object?> toRow(BodyEntry e) => {
    'id': e.id,
    'measured_at': e.measuredAt.toUtc().microsecondsSinceEpoch,
    'source': e.source.name,
    'kind': e.kind.name,
    'gym_id': e.gymId,
    for (final m in BodyMetric.values) m.column: e.values[m],
    'note': e.note,
    'created_at': e.createdAt.toUtc().microsecondsSinceEpoch,
    'updated_at': e.updatedAt.toUtc().microsecondsSinceEpoch,
    'deleted': e.deleted ? 1 : 0,
  };

  /// A stored row as an entry; throws when the row is unreadable.
  static BodyEntry fromRow(Map<String, Object?> row) {
    final source = BodySource.fromName(row['source']);
    final kind = BodyEntryKind.fromName(row['kind']);
    if (source == null || kind == null) throw const FormatException('row');
    final values = <BodyMetric, double>{};
    for (final m in BodyMetric.values) {
      final v = row[m.column];
      if (v == null) continue;
      if (v is! num || !m.accepts(v.toDouble())) {
        throw const FormatException('value');
      }
      values[m] = v.toDouble();
    }
    final deleted = row['deleted'] == 1;
    if (!deleted && values.isEmpty) throw const FormatException('empty');
    return BodyEntry(
      id: row['id']! as String,
      measuredAt: _time(row['measured_at']),
      source: source,
      kind: kind,
      values: values,
      note: row['note'] as String?,
      createdAt: _time(row['created_at']),
      updatedAt: _time(row['updated_at']),
      deleted: deleted,
      gymId: row['gym_id'] as String?,
    );
  }

  static DateTime _time(Object? us) =>
      DateTime.fromMicrosecondsSinceEpoch(us! as int, isUtc: true);

  Future<T> _step<T>(String step, Future<T> Function() action) async {
    try {
      return await action();
    } on DatabaseException {
      throw BodyStoreError(step);
    }
  }

  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }

  @override
  Future<Result<List<BodyEntry>>> list() => guard(
    () => _step('list', () async {
      final rows = await _db.query(
        'body_entries',
        where: 'deleted = 0',
        orderBy: 'measured_at DESC, id',
      );
      final entries = <BodyEntry>[];
      for (final row in rows) {
        try {
          entries.add(fromRow(row));
        } on Object {
          // A row we can't read is set aside, not an error screen for ever.
          await _db.insert('quarantine', {
            'kind': 'body',
            'raw': jsonEncode(row),
            'at': _now().millisecondsSinceEpoch,
          });
          await _db.delete(
            'body_entries',
            where: 'id = ?',
            whereArgs: [row['id']],
          );
        }
      }
      return entries;
    }),
    retries: 0,
  );

  @override
  Future<Result<BodyEntry?>> get(String id) => guard(
    () => _step('get', () async {
      final rows = await _db.query(
        'body_entries',
        where: 'id = ?',
        whereArgs: [id],
      );
      if (rows.isEmpty) return null;
      try {
        return fromRow(rows.first);
      } on Object {
        return null;
      }
    }),
    retries: 0,
  );

  @override
  Future<Result<void>> upsert(BodyEntry entry) => guard(
    () => _step('upsert', () async {
      await _db.transaction((txn) async {
        final row = toRow(entry);
        final changed = await txn.update(
          'body_entries',
          {
            ...toRow(entry)
              ..remove('id')
              ..remove('created_at'),
            'synced_at': null,
            'sync_problem': null,
          },
          where: 'id = ?',
          whereArgs: [entry.id],
        );
        if (changed == 0) await txn.insert('body_entries', row);
      });
      _changed();
    }),
    retries: 0,
  );

  @override
  Future<Result<void>> markDeleted(String id) => guard(
    () => _step('delete', () async {
      await _db.transaction((txn) async {
        final rows = await txn.query(
          'body_entries',
          columns: ['updated_at', 'synced_at', 'server_seq'],
          where: 'id = ?',
          whereArgs: [id],
        );
        if (rows.isEmpty) return;
        final onAccount =
            rows.first['synced_at'] != null || rows.first['server_seq'] != null;
        if (!onAccount) {
          await txn.delete('body_entries', where: 'id = ?', whereArgs: [id]);
          return;
        }
        final old = rows.first['updated_at']! as int;
        final now = _now().toUtc().microsecondsSinceEpoch;
        await txn.update(
          'body_entries',
          {
            for (final m in BodyMetric.values) m.column: null,
            'note': null,
            'deleted': 1,
            'updated_at': now > old ? now : old + 1,
            'synced_at': null,
            'sync_problem': null,
          },
          where: 'id = ?',
          whereArgs: [id],
        );
      });
      _changed();
    }),
    retries: 0,
  );

  @override
  Future<Result<int>> applyRemote(List<RemoteBodyRow> rows) => guard(
    () => _step('apply', () async {
      var changed = 0;
      final at = _now().millisecondsSinceEpoch;
      await _db.transaction((txn) async {
        for (final remote in rows) {
          final local = await txn.query(
            'body_entries',
            columns: ['source', 'deleted', 'synced_at'],
            where: 'id = ?',
            whereArgs: [remote.id],
          );
          final has = local.isNotEmpty;
          final unsent = has && local.first['synced_at'] == null;
          final entry = remote.entry;
          if (entry == null) {
            // The account deleted it: gone here too, unless this phone has a
            // change that has not been sent yet.
            if (has && !unsent) {
              await txn.delete(
                'body_entries',
                where: 'id = ?',
                whereArgs: [remote.id],
              );
              changed++;
            }
            continue;
          }
          // The member's own edit (or delete) that waits wins and is sent.
          if (unsent &&
              (local.first['source'] == BodySource.self.name ||
                  local.first['deleted'] == 1)) {
            continue;
          }
          await txn.insert('body_entries', {
            ...toRow(entry),
            'server_seq': remote.seq,
            'synced_at': at,
            'sync_problem': null,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
          changed++;
        }
      });
      if (changed > 0) _changed();
      return changed;
    }),
    retries: 0,
  );

  @override
  Future<Result<int>> countLive() => guard(
    () => _step('count', () async {
      return Sqflite.firstIntValue(
            await _db.rawQuery(
              'SELECT count(*) FROM body_entries WHERE deleted = 0',
            ),
          ) ??
          0;
    }),
    retries: 0,
  );

  @override
  Future<Result<void>> clear() => guard(
    () => _step('clear', () async {
      await _db.delete('body_entries');
      await _db.delete('body_photos');
      _changed();
    }),
    retries: 0,
  );
}

/// No body store this start (the phone's database didn't open). Every call
/// says so; nothing is written.
class UnavailableBodyRepository implements BodyRepository {
  const new();

  static const _no = Failed<Never>(BodyUnavailableFailure());

  @override
  Stream<void> get changes => const Stream.empty();

  @override
  Future<Result<List<BodyEntry>>> list() async => _no;

  @override
  Future<Result<BodyEntry?>> get(String id) async => _no;

  @override
  Future<Result<void>> upsert(BodyEntry entry) async => _no;

  @override
  Future<Result<void>> markDeleted(String id) async => _no;

  @override
  Future<Result<int>> applyRemote(List<RemoteBodyRow> rows) async => _no;

  @override
  Future<Result<int>> countLive() async => _no;

  @override
  Future<Result<void>> clear() async => const Success(null);
}
