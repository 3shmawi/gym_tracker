import 'dart:convert';

import 'package:gym_tracker/features/body/data/sqlite_body_repository.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_share.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

/// [BodyQueue] on the `body_entries` table: rows with `synced_at` empty and
/// no `sync_problem`. The pull cursors are in the same file's `meta` table, so
/// they are kept or lost together with the rows (the preferences come back
/// with a phone restore, the private file doesn't). The cached shares, photo
/// problems and file retries live in the preferences (keys `body.*`). Errors
/// carry no values ([BodyStoreError]).
class SqliteBodyQueue implements BodyQueue {
  new(this._db, this._prefs, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final Database _db;
  final SharedPreferences _prefs;
  final DateTime Function() _now;

  static const cursorKey = 'body.pull_cursor';
  static const sharesKey = 'body.shares';
  static const photoCursorKey = 'body.photo_pull_cursor';
  static const photoProblemsKey = 'body.photo_problems';
  static const fileRetriesKey = 'body.photo_file_retries';

  /// The gym's live entries are never sent (only the member's own, and any
  /// delete).
  static const _waiting =
      'synced_at IS NULL AND sync_problem IS NULL '
      "AND (source = 'self' OR deleted = 1)";

  Future<T> _step<T>(String step, Future<T> Function() action) async {
    try {
      return await action();
    } on DatabaseException {
      throw BodyStoreError(step);
    }
  }

  @override
  Future<List<BodyEntry>> pending(int limit, {bool deletesOnly = false}) =>
      _step('pending', () async {
        final rows = await _db.query(
          'body_entries',
          where: deletesOnly ? '$_waiting AND deleted = 1' : _waiting,
          orderBy: 'updated_at, id',
          limit: limit,
        );
        final entries = <BodyEntry>[];
        for (final row in rows) {
          try {
            entries.add(SqliteBodyRepository.fromRow(row));
          } on Object {
            // Unreadable: never sent.
            await markProblem(row['id']! as String, 'unreadable');
          }
        }
        return entries;
      });

  @override
  Future<void> clearConsentProblems() => _step('consent', () async {
    await _db.update(
      'body_entries',
      {'sync_problem': null},
      where: 'sync_problem = ?',
      whereArgs: ['consent_required'],
    );
    await _prefs.remove(photoProblemsKey);
  });

  @override
  Future<void> detachFromAccount({required bool photosOnly}) =>
      _step('detach', () async {
        final shares = photosOnly
            ? [
                for (final s in await cachedShares())
                  BodyShare(membershipId: s.membershipId, photos: false),
              ]
            : const <BodyShare>[];
        await setCachedShares(shares);
        await _prefs.remove(photoProblemsKey);
        await _prefs.remove(fileRetriesKey);
      });

  @override
  Future<void> markSynced(String id, DateTime updatedAt) =>
      _step('synced', () async {
        final version = updatedAt.toUtc().microsecondsSinceEpoch;
        // A deleted entry's row has done its job.
        final gone = await _db.delete(
          'body_entries',
          where: 'id = ? AND updated_at = ? AND deleted = 1',
          whereArgs: [id, version],
        );
        if (gone > 0) return;
        await _db.rawUpdate(
          'UPDATE body_entries SET synced_at = ?, '
          'server_seq = COALESCE(server_seq, 0) '
          'WHERE id = ? AND updated_at = ?',
          [_now().millisecondsSinceEpoch, id, version],
        );
      });

  @override
  Future<void> markProblem(String id, String reason) =>
      _step('problem', () async {
        await _db.update(
          'body_entries',
          {'sync_problem': reason},
          where: 'id = ?',
          whereArgs: [id],
        );
      });

  @override
  Future<int> pendingCount() => _step(
    'count',
    () async =>
        Sqflite.firstIntValue(
          await _db.rawQuery(
            'SELECT count(*) FROM body_entries WHERE $_waiting',
          ),
        ) ??
        0,
  );

  @override
  Future<void> resetAll() => _step('reset', () async {
    await _db.delete('body_entries', where: "deleted = 1 OR source = 'gym'");
    await _db.update('body_entries', {
      'synced_at': null,
      'sync_problem': null,
      'server_seq': null,
    });
    await _setCursor(cursorKey, null);
    // The account erased the photos too: the files that are on this phone
    // wait to be sent again; pictures that only the account had are gone.
    await _db.delete('body_photos', where: 'deleted = 1 OR local_path IS NULL');
    await _db.update('body_photos', {
      'synced_at': null,
      'uploaded_at': null,
      'server_seq': null,
    });
    await _setCursor(photoCursorKey, null);
    await _prefs.remove(photoProblemsKey);
    await _prefs.remove(fileRetriesKey);
  });

  /// Bad or missing text reads as 0: everything is pulled again.
  Future<int> _cursor(String key) => _step('cursor', () async {
    final rows = await _db.query('meta', where: 'key = ?', whereArgs: [key]);
    if (rows.isEmpty) return 0;
    return int.tryParse('${rows.first['value']}') ?? 0;
  });

  Future<void> _setCursor(String key, int? value) =>
      _step('set_cursor', () async {
        if (value == null) {
          await _db.delete('meta', where: 'key = ?', whereArgs: [key]);
        } else {
          await _db.insert('meta', {
            'key': key,
            'value': '$value',
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      });

  @override
  Future<int> pullCursor() => _cursor(cursorKey);

  @override
  Future<void> setPullCursor(int? value) => _setCursor(cursorKey, value);

  @override
  Future<List<BodyShare>> cachedShares() async {
    final raw = _prefs.getString(sharesKey);
    if (raw == null) return const [];
    try {
      final list = jsonDecode(raw) as List<Object?>;
      return [
        for (final item in list)
          if (item is Map && item['m'] is String && item['p'] is bool)
            BodyShare(
              membershipId: item['m']! as String,
              photos: item['p']! as bool,
            ),
      ];
    } on Object {
      return const [];
    }
  }

  @override
  Future<void> setCachedShares(List<BodyShare> shares) async {
    if (shares.isEmpty) {
      await _prefs.remove(sharesKey);
      return;
    }
    await _prefs.setString(
      sharesKey,
      jsonEncode([
        for (final s in shares) {'m': s.membershipId, 'p': s.photos},
      ]),
    );
  }

  @override
  Future<int> photoPullCursor() => _cursor(photoCursorKey);

  @override
  Future<void> setPhotoPullCursor(int? value) =>
      _setCursor(photoCursorKey, value);

  Set<String> _ids(String key) => {...?_prefs.getStringList(key)};

  Future<void> _setIds(String key, Set<String> ids) async {
    if (ids.isEmpty) {
      await _prefs.remove(key);
    } else {
      await _prefs.setStringList(key, ids.toList()..sort());
    }
  }

  @override
  Future<Set<String>> photoProblems() async => _ids(photoProblemsKey);

  @override
  Future<void> markPhotoProblem(String id) =>
      _setIds(photoProblemsKey, _ids(photoProblemsKey)..add(id));

  @override
  Future<Set<String>> fileDeleteRetries() async => _ids(fileRetriesKey);

  @override
  Future<void> addFileDeleteRetry(String id) =>
      _setIds(fileRetriesKey, _ids(fileRetriesKey)..add(id));

  @override
  Future<void> clearFileDeleteRetry(String id) =>
      _setIds(fileRetriesKey, _ids(fileRetriesKey)..remove(id));
}
