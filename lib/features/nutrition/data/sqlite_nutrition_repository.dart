import 'dart:async';
import 'dart:convert';

import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/nutrition/data/nutrition_json.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_meal.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_plan.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_share.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_targets.dart';
import 'package:gym_tracker/features/nutrition/domain/repositories/nutrition_repositories.dart';
import 'package:gym_tracker/features/nutrition/domain/usecases/nutrition_dates.dart';
import 'package:sqflite/sqflite.dart';

/// A database step on the nutrition tables failed. Carries the step only:
/// sqflite errors quote the SQL and its arguments.
class NutritionStoreError implements Exception {
  const new(this.step);

  final String step;

  @override
  String toString() => 'NutritionStoreError($step)';
}

/// Runs [action]; a database error becomes a [NutritionStoreError].
Future<T> nutritionStep<T>(String step, Future<T> Function() action) async {
  try {
    return await action();
  } on DatabaseException {
    throw NutritionStoreError(step);
  }
}

/// Nutrition in `PrivateDatabase`. A source is a membership id, or '' for the
/// person's own targets. Times are microseconds since the epoch, UTC. The
/// pull cursor and the settings are `meta` rows starting with `nutrition.`.
class SqliteNutritionRepository implements NutritionRepository {
  new(this._db, {this._now = DateTime.now});

  final Database _db;
  final DateTime Function() _now;
  final _changes = StreamController<void>.broadcast();
  final _saves = StreamController<void>.broadcast();

  static const plansTable = 'nutrition_plans';
  static const daysTable = 'nutrition_days';
  static const sharesTable = 'nutrition_shares';

  static const metaPrefix = 'nutrition.';
  static const cursorKey = '${metaPrefix}pull_cursor';
  static const hideCaloriesKey = '${metaPrefix}hide_calories';
  static const adultKey = '${metaPrefix}adult';
  static const askedPrefix = '${metaPrefix}asked.';

  /// Whose account data this phone holds.
  static const personKey = '${metaPrefix}person';

  static Future<void> createTables(DatabaseExecutor db) async {
    await db.execute('''
CREATE TABLE IF NOT EXISTS $plansTable(
  source TEXT PRIMARY KEY,
  body TEXT NOT NULL,
  version INTEGER NOT NULL,
  seen_version INTEGER,
  edited_at INTEGER,
  pending INTEGER NOT NULL DEFAULT 0
)''');
    await db.execute('''
CREATE TABLE IF NOT EXISTS $daysTable(
  source TEXT,
  day TEXT,
  followed TEXT,
  water_ml INTEGER,
  plan_version INTEGER,
  updated_at INTEGER NOT NULL,
  synced_at INTEGER,
  sync_problem TEXT,
  server_seq INTEGER,
  meals TEXT,
  meals_total INTEGER,
  PRIMARY KEY(source, day)
)''');
    await db.execute('''
CREATE TABLE IF NOT EXISTS $sharesTable(
  membership_id TEXT PRIMARY KEY,
  since TEXT NOT NULL
)''');
  }

  /// The meal columns (private database version 3) for a table made before
  /// them. Safe to run again, also after an older app opened the file.
  static Future<void> addMealColumns(DatabaseExecutor db) async {
    final columns = {
      for (final row in await db.rawQuery('PRAGMA table_info($daysTable)'))
        row['name'],
    };
    for (final (name, type) in [
      ('meals', 'TEXT'),
      ('meals_total', 'INTEGER'),
    ]) {
      if (!columns.contains(name)) {
        await db.execute('ALTER TABLE $daysTable ADD COLUMN $name $type');
      }
    }
  }

  /// Everything about nutrition goes. Needs the `meta` table.
  static Future<void> eraseAll(DatabaseExecutor db) async {
    await db.delete(plansTable);
    await db.delete(daysTable);
    await db.delete(sharesTable);
    await db.delete('meta', where: "key LIKE '$metaPrefix%'");
  }

  /// What belongs to the account: coach plans, shares, the pull cursor and
  /// the asked marks. Needs the `meta` table.
  static Future<void> eraseAccountData(DatabaseExecutor db) async {
    await db.delete(plansTable, where: "source <> ''");
    await db.delete(sharesTable);
    await db.delete(
      'meta',
      where: "key IN (?, ?) OR key LIKE '$askedPrefix%'",
      whereArgs: [cursorKey, personKey],
    );
  }

  static String sourceOf(String? membershipId) => membershipId ?? '';

  static DateTime time(Object? us) =>
      DateTime.fromMicrosecondsSinceEpoch(us! as int, isUtc: true);

  /// A stored row as a day; throws when the row is unreadable.
  static NutritionDay dayFromRow(Map<String, Object?> row) {
    final source = row['source']! as String;
    final day = row['day']! as String;
    final followed = row['followed'];
    final answer = NutritionAnswer.fromWire(followed);
    final water = row['water_ml'] as int?;
    final version = row['plan_version'] as int?;
    if (!isNutritionDay(day) || (followed != null && answer == null)) {
      throw const FormatException('day');
    }
    final ticks = source.isEmpty
        ? null
        : readTicks(row['meals'], row['meals_total']);
    final value = NutritionDay(
      membershipId: source.isEmpty ? null : source,
      day: day,
      answer: answer,
      waterMl: water,
      planVersion: version,
      meals: ticks?.meals,
      mealsTotal: ticks?.total,
      updatedAt: time(row['updated_at']),
    );
    if (!_valid(value)) throw const FormatException('day');
    return value;
  }

  /// The ticks of a row ([meals] as JSON text or already decoded), or null
  /// when there are none or they can't be read: the day is then without
  /// ticks.
  static ({Map<String, String> meals, int total})? readTicks(
    Object? meals,
    Object? total,
  ) {
    var value = meals;
    if (value is String) {
      try {
        value = jsonDecode(value);
      } on FormatException {
        return null;
      }
    }
    final count = wholeNumber(total);
    if (value is! Map || count == null) return null;
    final ticks = <String, String>{};
    for (final MapEntry(:key, value: option) in value.entries) {
      if (key is! String || option is! String) return null;
      ticks[key] = option;
    }
    return NutritionMealRules.areTicks(ticks, count)
        ? (meals: ticks, total: count)
        : null;
  }

  static bool _valid(NutritionDay d) =>
      NutritionMealRules.areTicks(d.meals, d.mealsTotal) &&
      (d.meals == null || d.membershipId != null) &&
      d.membershipId != '' &&
      isNutritionDay(d.day) &&
      (d.waterMl == null ||
          (d.waterMl! >= 0 && d.waterMl! <= NutritionDay.maxWaterMl)) &&
      (d.planVersion == null || d.planVersion! >= 1);

  static Map<String, Object?> dayToRow(NutritionDay d) => {
    'source': sourceOf(d.membershipId),
    'day': d.day,
    'followed': d.answer?.wire,
    'water_ml': d.waterMl,
    'plan_version': d.planVersion,
    'meals': d.meals == null ? null : jsonEncode(d.meals),
    'meals_total': d.mealsTotal,
    'updated_at': d.updatedAt.toUtc().microsecondsSinceEpoch,
  };

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Stream<void> get saves => _saves.stream;

  /// Also called by the queue after the sync writes.
  void notifyChanged() {
    if (!_changes.isClosed) _changes.add(null);
  }

  void _saved() {
    notifyChanged();
    if (!_saves.isClosed) _saves.add(null);
  }

  Future<Result<T>> _guard<T>(String step, Future<T> Function() action) =>
      guard(() => nutritionStep(step, action), retries: 0);

  @override
  Future<Result<NutritionPlan?>> plan(String? membershipId) =>
      _guard('plan', () async {
        if (membershipId == '') return null;
        final rows = await _db.query(
          plansTable,
          where: 'source = ?',
          whereArgs: [sourceOf(membershipId)],
        );
        if (rows.isEmpty) return null;
        final Object? body;
        try {
          body = jsonDecode(rows.first['body']! as String);
        } on FormatException {
          return null;
        }
        final parsed = parseBody(body);
        if (parsed == null) return null;
        return NutritionPlan(
          membershipId: membershipId,
          targets: parsed.targets,
          note: membershipId == null ? null : parsed.note,
          meals: membershipId == null ? const [] : parsed.meals,
          version: rows.first['version']! as int,
          seenVersion: rows.first['seen_version'] as int?,
        );
      });

  @override
  Future<Result<void>> saveOwnTargets(NutritionTargets targets) async {
    if (targets.problem != null) return const Failed(ValidationFailure());
    return await _guard('own_save', () async {
      await _db.transaction((txn) async {
        final rows = await txn.query(
          plansTable,
          columns: ['version', 'edited_at'],
          where: "source = ''",
        );
        final old = rows.isEmpty ? null : rows.first['edited_at'] as int?;
        await txn.insert(plansTable, {
          'source': '',
          'body': jsonEncode(targetsBody(targets)),
          'version': rows.isEmpty ? 0 : rows.first['version'],
          'edited_at': _later(old),
          'pending': 1,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      });
      _saved();
    });
  }

  /// Now, but always after [old]: an edit never looks older than what it
  /// replaces (the phone's clock may be behind).
  int _later(int? old) {
    final now = _now().toUtc().microsecondsSinceEpoch;
    return old == null || now > old ? now : old + 1;
  }

  @override
  Future<Result<NutritionDay?>> day(String? membershipId, String day) =>
      _guard('day', () async {
        final rows = await _db.query(
          daysTable,
          where: 'source = ? AND day = ?',
          whereArgs: [sourceOf(membershipId), day],
        );
        return rows.isEmpty ? null : _readable(rows).firstOrNull;
      });

  @override
  Future<Result<List<NutritionDay>>> days(
    String? membershipId,
    String fromDay,
    String toDay,
  ) => _guard('days', () async {
    return _readable(
      await _db.query(
        daysTable,
        where: 'source = ? AND day >= ? AND day <= ?',
        whereArgs: [sourceOf(membershipId), fromDay, toDay],
        orderBy: 'day',
      ),
    );
  });

  static List<NutritionDay> _readable(List<Map<String, Object?>> rows) {
    final days = <NutritionDay>[];
    for (final row in rows) {
      try {
        days.add(dayFromRow(row));
      } on Object {
        // Skipped.
      }
    }
    return days;
  }

  @override
  Future<Result<void>> saveDay(NutritionDay day) async {
    if (!_valid(day)) return const Failed(ValidationFailure());
    return await _guard('day_save', () async {
      await _db.transaction((txn) async {
        final source = sourceOf(day.membershipId);
        final rows = await txn.query(
          daysTable,
          columns: ['updated_at', 'server_seq'],
          where: 'source = ? AND day = ?',
          whereArgs: [source, day.day],
        );
        final old = rows.isEmpty ? null : rows.first['updated_at'] as int?;
        var at = day.updatedAt.toUtc().microsecondsSinceEpoch;
        if (old != null && at <= old) at = old + 1;
        await txn.insert(daysTable, {
          ...dayToRow(day),
          'updated_at': at,
          'server_seq': rows.isEmpty ? null : rows.first['server_seq'],
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      });
      _saved();
    });
  }

  @override
  Future<Result<NutritionShare?>> share(String membershipId) =>
      _guard('share', () async {
        final rows = await _db.query(
          sharesTable,
          where: 'membership_id = ?',
          whereArgs: [membershipId],
        );
        if (rows.isEmpty) return null;
        final since = rows.first['since'];
        return since is String && isNutritionDay(since)
            ? NutritionShare(membershipId: membershipId, since: since)
            : null;
      });

  @override
  Future<Result<void>> markPlanSeen(String membershipId) =>
      _guard('seen', () async {
        final changed = await _db.rawUpdate(
          'UPDATE $plansTable SET seen_version = version '
          "WHERE source = ? AND source <> '' "
          'AND COALESCE(seen_version, -1) <> version',
          [membershipId],
        );
        if (changed > 0) notifyChanged();
      });

  Future<bool> _flag(String key) async {
    final rows = await _db.query('meta', where: 'key = ?', whereArgs: [key]);
    return rows.isNotEmpty && rows.first['value'] == '1';
  }

  Future<void> _setFlag(String key, {required bool value}) async {
    await _db.insert('meta', {
      'key': key,
      'value': value ? '1' : '0',
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    notifyChanged();
  }

  @override
  Future<Result<bool>> hideCalories() =>
      _guard('setting', () => _flag(hideCaloriesKey));

  @override
  Future<Result<void>> setHideCalories({required bool value}) =>
      _guard('set_setting', () => _setFlag(hideCaloriesKey, value: value));

  @override
  Future<Result<bool>> shareAsked(String membershipId) =>
      _guard('setting', () => _flag('$askedPrefix$membershipId'));

  @override
  Future<Result<void>> setShareAsked(String membershipId) => _guard(
    'set_setting',
    () => _setFlag('$askedPrefix$membershipId', value: true),
  );

  @override
  Future<Result<bool>> adultConfirmed() =>
      _guard('setting', () => _flag(adultKey));

  @override
  Future<Result<void>> setAdultConfirmed() =>
      _guard('set_setting', () => _setFlag(adultKey, value: true));

  @override
  Future<Result<void>> clear() => _guard('clear', () async {
    await _db.rawQuery('PRAGMA secure_delete = ON');
    await _db.transaction(eraseAll);
    notifyChanged();
  });

  @override
  Future<Result<void>> clearAccountData() => _guard('clear_account', () async {
    await _db.rawQuery('PRAGMA secure_delete = ON');
    await _db.transaction(eraseAccountData);
    notifyChanged();
  });
}

/// No phone database this start.
class UnavailableNutritionRepository implements NutritionRepository {
  const new({this.onClear});

  /// Remembers an erase for the next start: the rows may still be on the
  /// phone.
  final Future<void> Function()? onClear;

  static const _no = Failed<Never>(
    NutritionUnavailableFailure(NutritionStoreError('unavailable')),
  );

  @override
  Stream<void> get changes => const Stream.empty();

  @override
  Stream<void> get saves => const Stream.empty();

  @override
  Future<Result<NutritionPlan?>> plan(String? membershipId) async => _no;

  @override
  Future<Result<void>> saveOwnTargets(NutritionTargets targets) async => _no;

  @override
  Future<Result<NutritionDay?>> day(String? membershipId, String day) async =>
      _no;

  @override
  Future<Result<List<NutritionDay>>> days(
    String? membershipId,
    String fromDay,
    String toDay,
  ) async => _no;

  @override
  Future<Result<void>> saveDay(NutritionDay day) async => _no;

  @override
  Future<Result<NutritionShare?>> share(String membershipId) async => _no;

  @override
  Future<Result<void>> markPlanSeen(String membershipId) async => _no;

  @override
  Future<Result<bool>> hideCalories() async => _no;

  @override
  Future<Result<void>> setHideCalories({required bool value}) async => _no;

  @override
  Future<Result<bool>> shareAsked(String membershipId) async => _no;

  @override
  Future<Result<void>> setShareAsked(String membershipId) async => _no;

  @override
  Future<Result<bool>> adultConfirmed() async => _no;

  @override
  Future<Result<void>> setAdultConfirmed() async => _no;

  @override
  Future<Result<void>> clear() async {
    await onClear?.call();
    return const Success(null);
  }

  @override
  Future<Result<void>> clearAccountData() async => _no;
}
