import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/nutrition/data/nutrition_json.dart';
import 'package:gym_tracker/features/nutrition/data/sqlite_nutrition_repository.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_share.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_targets.dart';
import 'package:gym_tracker/features/nutrition/domain/repositories/nutrition_repositories.dart';
import 'package:gym_tracker/features/nutrition/domain/usecases/nutrition_dates.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Rows as PostgREST returns them.
typedef NutritionRows = List<Map<String, Object?>>;

/// [NutritionRemote] on Supabase (migration 0068).
///
/// A person can also be a coach, and RLS then returns their clients' plans,
/// shares and days too: every read here is filtered by the caller's own
/// person id or own trainee memberships, in the query and again on the answer.
class SupabaseNutritionRemote implements NutritionRemote {
  new(
    this._client, {
    this.retries = 2,
    this.userId,
    this.readPerson,
    this.call,
    this.readMemberships,
    this.readPlans,
    this.readShares,
    this.readOwn,
    this.readDays,
  });

  final SupabaseClient _client;
  final int retries;

  /// Tests pass these; the defaults talk to Supabase.
  final String? Function()? userId;
  final Future<String?> Function(String user)? readPerson;
  final Future<Object?> Function(String name, Map<String, Object?> params)?
  call;
  final Future<NutritionRows> Function(String person)? readMemberships;
  final Future<NutritionRows> Function(List<String> memberships)? readPlans;
  final Future<NutritionRows> Function(String person)? readShares;
  final Future<NutritionRows> Function(String person)? readOwn;
  final Future<NutritionRows> Function(String person, int afterSeq, int limit)?
  readDays;

  String? _person;
  String? _user;

  /// The server's limit of one save.
  static const maxChunk = 100;

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  Future<String> _me() async {
    final uid = (userId ?? () => _client.auth.currentUser?.id)();
    if (uid == null) throw const UnauthorizedFailure();
    if (_user != uid) {
      _user = uid;
      _person = null;
    }
    final known = _person ??= await (readPerson ?? _readPerson)(uid);
    if (known == null) throw const UnauthorizedFailure();
    return known;
  }

  Future<String?> _readPerson(String uid) async {
    final row = await _client
        .from('people')
        .select('id')
        .eq('auth_user_id', uid)
        .maybeSingle();
    final id = row?['id'];
    return id is String ? id : null;
  }

  Future<Object?> _rpc(String name, Map<String, Object?> params) {
    final custom = call;
    return custom != null
        ? custom(name, params)
        : _client.rpc<Object?>(name, params: params);
  }

  static NutritionRows _maps(List<Map<String, dynamic>> rows) => [
    for (final r in rows) Map<String, Object?>.from(r),
  ];

  @override
  Future<Result<String>> personId() => guard(_me, retries: retries);

  // --- The coach's plans ---

  @override
  Future<Result<List<RemoteCoachPlan>>> coachPlans() => guard(() async {
    final person = await _me();
    final memberships = parseMemberships(
      await (readMemberships ?? _readMemberships)(person),
      person,
    );
    if (memberships.isEmpty) return const <RemoteCoachPlan>[];
    final rows = await (readPlans ?? _readPlans)(memberships.toList());
    return parsePlans(rows, memberships);
  }, retries: retries);

  Future<NutritionRows> _readMemberships(String person) async => _maps(
    await _client
        .from('memberships')
        .select('id, person_id, role, status, gyms!inner(kind)')
        .eq('person_id', person)
        .eq('role', 'trainee')
        .eq('status', 'active')
        .eq('gyms.kind', 'coach'),
  );

  /// The ids of [person]'s own active client memberships with a coach.
  static Set<String> parseMemberships(NutritionRows rows, String person) => {
    for (final r in rows)
      if (r['person_id'] == person &&
          r['role'] == 'trainee' &&
          r['status'] == 'active' &&
          (r['gyms'] is Map && (r['gyms']! as Map)['kind'] == 'coach'))
        if (r['id'] case final String id when _uuid.hasMatch(id)) id,
  };

  Future<NutritionRows> _readPlans(List<String> memberships) async => _maps(
    await _client
        .from('nutrition_plans')
        .select('membership_id, body, version')
        .inFilter('membership_id', memberships),
  );

  static List<RemoteCoachPlan> parsePlans(
    NutritionRows rows,
    Set<String> memberships,
  ) => [
    for (final r in rows)
      if (memberships.contains(r['membership_id']))
        if ((wholeNumber(r['version']), r['body'])
            case (final int version, final Map<Object?, Object?> body)
            when version > 0)
          RemoteCoachPlan(
            membershipId: r['membership_id']! as String,
            version: version,
            body: body.cast<String, Object?>(),
          ),
  ];

  // --- Shares ---

  @override
  Future<Result<List<NutritionShare>>> myShares() => guard(() async {
    final person = await _me();
    final rows = await (readShares ?? _readShares)(person);
    return parseShares(rows, person);
  }, retries: retries);

  Future<NutritionRows> _readShares(String person) async => _maps(
    await _client
        .from('nutrition_shares')
        .select('membership_id, person_id, since')
        .eq('person_id', person),
  );

  static List<NutritionShare> parseShares(NutritionRows rows, String person) =>
      [
        for (final r in rows)
          if (r['person_id'] == person)
            if ((r['membership_id'], r['since'])
                case (final String id, final String since)
                when _uuid.hasMatch(id) && isNutritionDay(since))
              NutritionShare(membershipId: id, since: since),
      ];

  @override
  Future<Result<String?>> setShare(
    String membershipId, {
    required bool on,
    required String today,
  }) => guard(() async {
    final answer = await _rpc('set_nutrition_share', {
      'p_membership': membershipId,
      'p_on': on,
      'p_today': today,
    });
    if (answer is! Map) throw const FormatException('no answer');
    if (answer['on'] != true) return null;
    final since = answer['since'];
    if (since is! String || !isNutritionDay(since)) {
      throw const FormatException('share without a day');
    }
    return since;
  }, retries: retries);

  // --- Days ---

  /// The JSON of one item of `save_nutrition_days`.
  static Map<String, Object?> toItem(NutritionDay d) => {
    'day': d.day,
    'updated_at': d.updatedAt.toUtc().toIso8601String(),
    if (d.membershipId != null) 'membership_id': d.membershipId,
    if (d.answer != null) 'followed': d.answer!.wire,
    if (d.waterMl != null) 'water_ml': d.waterMl,
    if (d.planVersion != null) 'plan_version': d.planVersion,
    if (d.meals != null) 'meals': d.meals,
    if (d.mealsTotal != null) 'meals_total': d.mealsTotal,
  };

  @override
  Future<Result<List<NutritionDaySaved>>> saveDays(List<NutritionDay> days) =>
      guard(() async {
        if (days.isEmpty) return const <NutritionDaySaved>[];
        if (days.length > maxChunk) {
          throw const FormatException('too many days');
        }
        await _me();
        return parseSaved(
          await _rpc('save_nutrition_days', {
            'p_items': [for (final d in days) toItem(d)],
          }),
        );
      }, retries: retries);

  /// The reply of `save_nutrition_days` (`{results: [...]}`).
  static List<NutritionDaySaved> parseSaved(Object? answer) {
    if (answer is! Map || answer['results'] is! List) {
      throw const FormatException('no answer');
    }
    return [
      for (final item in answer['results'] as List<Object?>)
        if (item is Map)
          NutritionDaySaved(switch (item['result']) {
            'stored' => NutritionDayResult.stored,
            'newer' => NutritionDayResult.newer,
            'refused' => NutritionDayResult.refused,
            _ => null,
          }, reason: item['reason'] is String ? item['reason'] as String : null)
        else
          const NutritionDaySaved(null),
    ];
  }

  @override
  Future<Result<NutritionDayPage>> pullDays(int afterSeq, {int limit = 200}) =>
      guard(() async {
        final person = await _me();
        final rows = await (readDays ?? _readDays)(person, afterSeq, limit);
        return parsePage(rows, afterSeq, person);
      }, retries: retries);

  Future<NutritionRows> _readDays(
    String person,
    int afterSeq,
    int limit,
  ) async => _maps(
    await _client
        .from('nutrition_days')
        .select(
          'person_id, membership_id, day, followed, water_ml, '
          'plan_version, meals, meals_total, updated_at, server_seq',
        )
        .eq('person_id', person)
        .gt('server_seq', afterSeq)
        .order('server_seq')
        .limit(limit),
  );

  /// A page of rows; rows the app can't read (or that aren't the person's)
  /// still move the position on.
  static NutritionDayPage parsePage(
    NutritionRows rows,
    int afterSeq,
    String person,
  ) {
    final parsed = <RemoteNutritionDay>[];
    var last = afterSeq;
    for (final row in rows) {
      final seq = wholeNumber(row['server_seq']);
      if (seq == null) throw const FormatException('row without a position');
      if (seq > last) last = seq;
      if (row['person_id'] != person) continue;
      if (parseDay(row) case final day?) {
        parsed.add(RemoteNutritionDay(day: day, seq: seq));
      }
    }
    return NutritionDayPage(rows: parsed, lastSeq: last, received: rows.length);
  }

  /// One `nutrition_days` row, or null when it breaks the rules.
  static NutritionDay? parseDay(Map<String, Object?> row) {
    final membership = row['membership_id'];
    final day = row['day'];
    final followed = row['followed'];
    final answer = NutritionAnswer.fromWire(followed);
    final water = wholeNumber(row['water_ml']);
    final version = wholeNumber(row['plan_version']);
    final at = row['updated_at'];
    final updatedAt = at is String ? DateTime.tryParse(at) : null;
    if (membership != null &&
        (membership is! String || !_uuid.hasMatch(membership))) {
      return null;
    }
    if (day is! String || !isNutritionDay(day) || updatedAt == null) {
      return null;
    }
    if ((followed != null && answer == null) ||
        (row['water_ml'] != null &&
            (water == null || water < 0 || water > NutritionDay.maxWaterMl)) ||
        (row['plan_version'] != null && (version == null || version < 1))) {
      return null;
    }
    // Ticks the app can't read: the day without them.
    final ticks = membership == null
        ? null
        : SqliteNutritionRepository.readTicks(row['meals'], row['meals_total']);
    return NutritionDay(
      membershipId: membership as String?,
      day: day,
      answer: answer,
      waterMl: water,
      planVersion: version,
      meals: ticks?.meals,
      mealsTotal: ticks?.total,
      updatedAt: updatedAt.toUtc(),
    );
  }

  // --- Own targets ---

  @override
  Future<Result<RemoteOwnTargets?>> ownTargets() => guard(() async {
    final person = await _me();
    final rows = await (readOwn ?? _readOwn)(person);
    return parseOwn(rows, person);
  }, retries: retries);

  Future<NutritionRows> _readOwn(String person) async => _maps(
    await _client
        .from('personal_nutrition')
        .select('person_id, body, version, updated_at')
        .eq('person_id', person),
  );

  /// Null when the account has none; throws for a row the app can't read, so
  /// it is never taken for "none".
  static RemoteOwnTargets? parseOwn(NutritionRows rows, String person) {
    final row = rows.where((r) => r['person_id'] == person).firstOrNull;
    if (row == null) return null;
    final parsed = parseBody(row['body']);
    final version = wholeNumber(row['version']);
    final at = row['updated_at'];
    final updatedAt = at is String ? DateTime.tryParse(at) : null;
    if (parsed == null || version == null || version < 1 || updatedAt == null) {
      throw const FormatException('own targets');
    }
    return RemoteOwnTargets(
      targets: parsed.targets,
      version: version,
      updatedAt: updatedAt.toUtc(),
    );
  }

  @override
  Future<Result<OwnTargetsSaved>> saveOwnTargets(
    int baseVersion,
    NutritionTargets targets,
  ) => guard(() async {
    await _me();
    final Object? answer;
    try {
      answer = await _rpc('save_personal_nutrition', {
        'p_base_version': baseVersion,
        'p_body': targetsBody(targets),
      });
    } on PostgrestException catch (e) {
      if (e.message == 'plan_changed') return const OwnTargetsChanged();
      rethrow;
    }
    final version = answer is Map ? wholeNumber(answer['version']) : null;
    if (version == null || version < 1) {
      throw const FormatException('no answer');
    }
    return OwnTargetsStored(version);
  }, retries: retries);
}

/// No account to talk to (no Supabase configured): everything stays local.
class UnconfiguredNutritionRemote implements NutritionRemote {
  const new();

  static const _no = Failed<Never>(UnauthorizedFailure());

  @override
  Future<Result<String>> personId() async => _no;

  @override
  Future<Result<List<RemoteCoachPlan>>> coachPlans() async => _no;

  @override
  Future<Result<List<NutritionShare>>> myShares() async => _no;

  @override
  Future<Result<List<NutritionDaySaved>>> saveDays(
    List<NutritionDay> days,
  ) async => _no;

  @override
  Future<Result<NutritionDayPage>> pullDays(
    int afterSeq, {
    int limit = 200,
  }) async => _no;

  @override
  Future<Result<RemoteOwnTargets?>> ownTargets() async => _no;

  @override
  Future<Result<OwnTargetsSaved>> saveOwnTargets(
    int baseVersion,
    NutritionTargets targets,
  ) async => _no;

  @override
  Future<Result<String?>> setShare(
    String membershipId, {
    required bool on,
    required String today,
  }) async => _no;
}
