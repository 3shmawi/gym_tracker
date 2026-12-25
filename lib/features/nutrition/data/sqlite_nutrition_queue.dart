import 'dart:convert';

import 'package:gym_tracker/features/nutrition/data/nutrition_json.dart';
import 'package:gym_tracker/features/nutrition/data/sqlite_nutrition_repository.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_share.dart';
import 'package:gym_tracker/features/nutrition/domain/repositories/nutrition_repositories.dart';
import 'package:sqflite/sqflite.dart';

/// [NutritionQueue] on the same tables as [SqliteNutritionRepository]: a day
/// waits while `synced_at` is empty and it has no `sync_problem`.
class SqliteNutritionQueue implements NutritionQueue {
  new(this._db, {void Function()? onChanged, this._now = DateTime.now})
    : _onChanged = onChanged ?? _nothing;

  final Database _db;
  final DateTime Function() _now;

  /// The screens read again.
  final void Function() _onChanged;

  static void _nothing() {}

  static const String _plans = SqliteNutritionRepository.plansTable;
  static const String _days = SqliteNutritionRepository.daysTable;
  static const String _shares = SqliteNutritionRepository.sharesTable;
  static const String _cursor = SqliteNutritionRepository.cursorKey;

  static const _waiting = 'synced_at IS NULL AND sync_problem IS NULL';
  static const _sameEdit = 'source = ? AND day = ? AND updated_at = ?';

  static List<Object> _edit(String? membershipId, String day, DateTime at) => [
    SqliteNutritionRepository.sourceOf(membershipId),
    day,
    at.toUtc().microsecondsSinceEpoch,
  ];

  @override
  Future<List<NutritionDay>> pending() => nutritionStep('pending', () async {
    final rows = await _db.query(
      _days,
      where: _waiting,
      orderBy: 'updated_at, source, day',
    );
    final days = <NutritionDay>[];
    for (final row in rows) {
      try {
        days.add(SqliteNutritionRepository.dayFromRow(row));
      } on Object {
        // Unreadable: never sent.
        await _db.update(
          _days,
          {'sync_problem': 'unreadable'},
          where: 'source IS ? AND day IS ?',
          whereArgs: [row['source'], row['day']],
        );
      }
    }
    return days;
  });

  @override
  Future<void> markSynced(
    String? membershipId,
    String day,
    DateTime updatedAt,
  ) => nutritionStep('synced', () async {
    await _db.update(
      _days,
      {'synced_at': _now().millisecondsSinceEpoch},
      where: _sameEdit,
      whereArgs: _edit(membershipId, day, updatedAt),
    );
  });

  @override
  Future<void> markProblem(
    String? membershipId,
    String day,
    DateTime updatedAt,
    String reason,
  ) => nutritionStep('problem', () async {
    await _db.update(
      _days,
      {'sync_problem': reason},
      where: _sameEdit,
      whereArgs: _edit(membershipId, day, updatedAt),
    );
  });

  @override
  Future<void> applyRemote(List<RemoteNutritionDay> rows) =>
      nutritionStep('apply', () async {
        var changed = false;
        final at = _now().millisecondsSinceEpoch;
        await _db.transaction((txn) async {
          for (final remote in rows) {
            final row = SqliteNutritionRepository.dayToRow(remote.day);
            final local = await txn.query(
              _days,
              columns: ['updated_at', 'synced_at'],
              where: 'source = ? AND day = ?',
              whereArgs: [row['source'], row['day']],
            );
            if (local.isNotEmpty &&
                (local.first['synced_at'] == null ||
                    (local.first['updated_at']! as int) >
                        (row['updated_at']! as int))) {
              continue;
            }
            await txn.insert(_days, {
              ...row,
              'synced_at': at,
              'server_seq': remote.seq,
            }, conflictAlgorithm: ConflictAlgorithm.replace);
            changed = true;
          }
        });
        if (changed) _onChanged();
      });

  /// Bad or missing text reads as 0: everything is pulled again.
  @override
  Future<int> pullCursor() => nutritionStep('cursor', () async {
    final rows = await _db.query(
      'meta',
      where: 'key = ?',
      whereArgs: [_cursor],
    );
    if (rows.isEmpty) return 0;
    return int.tryParse('${rows.first['value']}') ?? 0;
  });

  @override
  Future<void> setPullCursor(int? value) =>
      nutritionStep('set_cursor', () async {
        if (value == null) {
          await _db.delete('meta', where: 'key = ?', whereArgs: [_cursor]);
        } else {
          await _db.insert('meta', {
            'key': _cursor,
            'value': '$value',
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      });

  @override
  Future<void> resetAll() => nutritionStep('reset', () async {
    await _db.transaction((txn) async {
      await txn.update(_days, {
        'synced_at': null,
        'sync_problem': null,
        'server_seq': null,
      });
      await txn.delete('meta', where: 'key = ?', whereArgs: [_cursor]);
      await txn.delete(_shares);
      await _requeueOwn(txn);
    });
    _onChanged();
  });

  @override
  Future<void> replaceCoachPlans(List<RemoteCoachPlan> plans) => nutritionStep(
    'plans',
    () async {
      var changed = false;
      await _db.transaction((txn) async {
        final old = {
          for (final row in await txn.query(_plans, where: "source <> ''"))
            row['source']! as String: row,
        };
        for (final plan in plans) {
          if (plan.membershipId.isEmpty) continue;
          final body = jsonEncode(plan.body);
          final had = old.remove(plan.membershipId);
          if (had != null &&
              had['body'] == body &&
              had['version'] == plan.version) {
            continue;
          }
          // A version that went back is a new plan: not seen.
          final keep = had != null && plan.version >= (had['version']! as int);
          await txn.insert(_plans, {
            'source': plan.membershipId,
            'body': body,
            'version': plan.version,
            'seen_version': keep ? had['seen_version'] : null,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
          changed = true;
        }
        for (final source in old.keys) {
          await txn.delete(_plans, where: 'source = ?', whereArgs: [source]);
          changed = true;
        }
      });
      if (changed) _onChanged();
    },
  );

  @override
  Future<void> replaceShares(List<NutritionShare> shares) =>
      nutritionStep('shares', () async {
        var changed = false;
        await _db.transaction((txn) async {
          final old = {
            for (final row in await txn.query(_shares))
              NutritionShare(
                membershipId: row['membership_id']! as String,
                since: row['since']! as String,
              ),
          };
          final next = shares.toSet();
          if (old.length == next.length && old.containsAll(next)) return;
          await txn.delete(_shares);
          for (final share in next) {
            await _insertShare(txn, share);
          }
          changed = true;
        });
        if (changed) _onChanged();
      });

  static Future<void> _insertShare(DatabaseExecutor db, NutritionShare share) =>
      db.insert(_shares, {
        'membership_id': share.membershipId,
        'since': share.since,
      }, conflictAlgorithm: ConflictAlgorithm.replace);

  @override
  Future<void> putShare(NutritionShare share) =>
      nutritionStep('share_put', () async {
        await _insertShare(_db, share);
        _onChanged();
      });

  @override
  Future<void> removeShare(String membershipId) =>
      nutritionStep('share_remove', () async {
        await _db.delete(
          _shares,
          where: 'membership_id = ?',
          whereArgs: [membershipId],
        );
        _onChanged();
      });

  @override
  Future<LocalOwnTargets?> ownTargets() => nutritionStep('own', () async {
    final rows = await _db.query(_plans, where: "source = ''");
    if (rows.isEmpty) return null;
    final row = rows.first;
    Object? body;
    try {
      body = jsonDecode(row['body']! as String);
    } on FormatException {
      body = null;
    }
    final parsed = parseBody(body);
    if (parsed == null) {
      // Unreadable: never sent; the account's copy may replace it.
      await _db.update(_plans, {'pending': 0}, where: "source = ''");
      return null;
    }
    return LocalOwnTargets(
      targets: parsed.targets,
      version: row['version']! as int,
      editedAt: SqliteNutritionRepository.time(row['edited_at'] ?? 0),
      pending: row['pending'] == 1,
    );
  });

  @override
  Future<void> markOwnSynced(DateTime editedAt, int version) =>
      nutritionStep('own_synced', () async {
        await _db.rawUpdate(
          'UPDATE $_plans SET version = ?, '
          'pending = CASE WHEN edited_at = ? THEN 0 ELSE pending END '
          "WHERE source = ''",
          [version, editedAt.toUtc().microsecondsSinceEpoch],
        );
        _onChanged();
      });

  @override
  Future<void> takeOwnTargets(
    RemoteOwnTargets targets, {
    DateTime? replacing,
  }) => nutritionStep('own_take', () async {
    var changed = false;
    await _db.transaction((txn) async {
      final rows = await txn.query(_plans, where: "source = ''");
      if (rows.isNotEmpty &&
          rows.first['pending'] == 1 &&
          rows.first['edited_at'] !=
              replacing?.toUtc().microsecondsSinceEpoch) {
        return;
      }
      await txn.insert(_plans, {
        'source': '',
        'body': jsonEncode(targetsBody(targets.targets)),
        'version': targets.version,
        'edited_at': targets.updatedAt.toUtc().microsecondsSinceEpoch,
        'pending': 0,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      changed = true;
    });
    if (changed) _onChanged();
  });

  static Future<void> _requeueOwn(DatabaseExecutor db) =>
      db.update(_plans, {'version': 0, 'pending': 1}, where: "source = ''");

  @override
  Future<void> requeueOwnTargets() => nutritionStep('own_requeue', () async {
    await _requeueOwn(_db);
    _onChanged();
  });
}
