import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/storage/private_database.dart';
import 'package:gym_tracker/features/nutrition/data/sqlite_nutrition_queue.dart';
import 'package:gym_tracker/features/nutrition/data/sqlite_nutrition_repository.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_share.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_targets.dart';
import 'package:gym_tracker/features/nutrition/domain/repositories/nutrition_repositories.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const coachA = '00000000-0000-4000-8000-00000000000a';
const coachB = '00000000-0000-4000-8000-00000000000b';

/// 2,100 kcal.
const targets = NutritionTargets(
  protein: 160,
  carbs: 210,
  fat: 69,
  waterMl: 3000,
);
const otherTargets = NutritionTargets(protein: 150, carbs: 200, fat: 60);

Map<String, Object?> planBody({int protein = 160, String? note}) => {
  'targets': {'protein_g': protein, 'carbs_g': 210, 'fat_g': 69},
  'note': ?note,
};

NutritionDay day(
  String date, {
  String? membershipId,
  NutritionAnswer? answer = NutritionAnswer.followed,
  int? waterMl,
  DateTime? at,
}) => NutritionDay(
  membershipId: membershipId,
  day: date,
  answer: answer,
  waterMl: waterMl,
  updatedAt: at ?? DateTime.utc(2026, 12, 20, 10),
);

/// The private database in memory with its repository and queue. [now] moves
/// the clock.
class NutritionStore {
  new _(this.private);

  static Future<NutritionStore> open() async {
    sqfliteFfiInit();
    return NutritionStore._(
      await PrivateDatabase.open(
        factory: databaseFactoryFfi,
        path: inMemoryDatabasePath,
      ),
    );
  }

  final PrivateDatabase private;
  DateTime now = DateTime.utc(2026, 12, 20, 12);

  Database get db => private.database;
  late final repo = SqliteNutritionRepository(db, now: () => now);
  late final queue = SqliteNutritionQueue(
    db,
    onChanged: repo.notifyChanged,
    now: () => now,
  );

  Future<void> close() => private.close();
}

T ok<T>(Result<T> r) => switch (r) {
  Success(:final value) => value,
  Failed(:final failure) => throw StateError('expected success, got $failure'),
};

/// The account in memory. It records what it was sent.
class MemoryNutritionRemote implements NutritionRemote {
  /// Who the account says is signed in.
  String person = 'person-1';
  List<RemoteCoachPlan> plans = [];

  /// Runs while the shares are being read.
  Future<void> Function()? onMyShares;

  /// Runs after each batch is taken.
  Future<void> Function()? onSaveDays;
  List<NutritionShare> shares = [];
  RemoteOwnTargets? account;

  /// Every call fails with it.
  AppFailure? failWith;
  AppFailure? ownFailure;
  AppFailure? saveDaysFailure;
  AppFailure? pullFailure;

  /// What the account answers for a day (default: stored).
  NutritionDaySaved Function(NutritionDay day)? answer;

  /// Answers cut to this many.
  int? answers;

  final List<List<NutritionDay>> savedDays = [];
  final List<(int, NutritionTargets)> savedOwn = [];
  final List<int> pulls = [];
  List<List<RemoteNutritionDay>> pages = [];

  /// The next saves of own targets answer `plan_changed`.
  int changed = 0;

  final List<(String, bool, String)> shareCalls = [];

  List<String> get sentKeys => [
    for (final batch in savedDays)
      for (final d in batch) '${d.membershipId ?? 'own'} ${d.day}',
  ];

  @override
  Future<Result<List<RemoteCoachPlan>>> coachPlans() async =>
      failWith == null ? Success(plans) : Failed(failWith!);

  @override
  Future<Result<List<NutritionShare>>> myShares() async {
    final read = [...shares];
    await onMyShares?.call();
    return failWith == null ? Success(read) : Failed(failWith!);
  }

  @override
  Future<Result<String>> personId() async =>
      failWith == null ? Success(person) : Failed(failWith!);

  @override
  Future<Result<List<NutritionDaySaved>>> saveDays(
    List<NutritionDay> days,
  ) async {
    if (failWith ?? saveDaysFailure case final f?) return Failed(f);
    savedDays.add(days);
    await onSaveDays?.call();
    final all = [
      for (final d in days)
        answer?.call(d) ?? const NutritionDaySaved(NutritionDayResult.stored),
    ];
    return Success(all.take(answers ?? all.length).toList());
  }

  @override
  Future<Result<NutritionDayPage>> pullDays(
    int afterSeq, {
    int limit = 200,
  }) async {
    if (failWith ?? pullFailure case final f?) return Failed(f);
    pulls.add(afterSeq);
    final rows = pages.isEmpty ? <RemoteNutritionDay>[] : pages.removeAt(0);
    return Success(
      NutritionDayPage(
        rows: rows,
        lastSeq: rows.isEmpty ? afterSeq : rows.last.seq,
        received: rows.length,
      ),
    );
  }

  @override
  Future<Result<RemoteOwnTargets?>> ownTargets() async {
    if (failWith ?? ownFailure case final f?) return Failed(f);
    return Success(account);
  }

  @override
  Future<Result<OwnTargetsSaved>> saveOwnTargets(
    int baseVersion,
    NutritionTargets targets,
  ) async {
    if (failWith ?? ownFailure case final f?) return Failed(f);
    savedOwn.add((baseVersion, targets));
    if (changed > 0) {
      changed--;
      return const Success(OwnTargetsChanged());
    }
    return Success(OwnTargetsStored(baseVersion + 1));
  }

  @override
  Future<Result<String?>> setShare(
    String membershipId, {
    required bool on,
    required String today,
  }) async {
    if (failWith case final f?) return Failed(f);
    shareCalls.add((membershipId, on, today));
    return Success(on ? today : null);
  }
}
