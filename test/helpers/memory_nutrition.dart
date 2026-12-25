import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_plan.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_share.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_targets.dart';
import 'package:gym_tracker/features/nutrition/domain/repositories/nutrition_repositories.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_providers.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_sync.dart';

import '../features/nutrition/helpers.dart' show MemoryNutritionRemote;

export '../features/nutrition/helpers.dart' show MemoryNutritionRemote;

/// Nutrition on the phone, in memory (widget tests can't use the database).
class MemoryNutritionRepository implements NutritionRepository {
  final _changes = StreamController<void>.broadcast();
  final _saves = StreamController<void>.broadcast();

  final Map<String, NutritionPlan> plans = {};
  final Map<String, NutritionDay> stored = {};
  final Map<String, NutritionShare> shared = {};
  final Set<String> asked = {};
  bool hide = false;
  bool adult = false;

  /// Every write fails with it.
  AppFailure? failWrites;

  /// Every read fails with it.
  AppFailure? failReads;

  static String _key(String? membershipId, String day) =>
      '${membershipId ?? ''}|$day';

  void changed() => _changes.add(null);

  Result<T> _read<T>(T value) =>
      failReads == null ? Success(value) : Failed(failReads!);

  Result<void> _write(void Function() action) {
    if (failWrites case final failure?) return Failed(failure);
    action();
    changed();
    return const Success(null);
  }

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Stream<void> get saves => _saves.stream;

  @override
  Future<Result<NutritionPlan?>> plan(String? membershipId) async =>
      _read(plans[membershipId ?? '']);

  @override
  Future<Result<void>> saveOwnTargets(NutritionTargets targets) async {
    if (targets.problem != null) return const Failed(ValidationFailure());
    return _write(
      () => plans[''] = NutritionPlan(targets: targets, version: 0),
    );
  }

  @override
  Future<Result<NutritionDay?>> day(String? membershipId, String day) async =>
      _read(stored[_key(membershipId, day)]);

  @override
  Future<Result<List<NutritionDay>>> days(
    String? membershipId,
    String fromDay,
    String toDay,
  ) async => _read([
    for (final d in stored.values)
      if (d.membershipId == membershipId &&
          d.day.compareTo(fromDay) >= 0 &&
          d.day.compareTo(toDay) <= 0)
        d,
  ]);

  @override
  Future<Result<void>> saveDay(NutritionDay day) async =>
      _write(() => stored[_key(day.membershipId, day.day)] = day);

  @override
  Future<Result<NutritionShare?>> share(String membershipId) async =>
      _read(shared[membershipId]);

  @override
  Future<Result<void>> markPlanSeen(String membershipId) async => _write(() {
    final p = plans[membershipId];
    if (p != null) {
      plans[membershipId] = NutritionPlan(
        membershipId: membershipId,
        targets: p.targets,
        note: p.note,
        version: p.version,
        seenVersion: p.version,
      );
    }
  });

  @override
  Future<Result<bool>> hideCalories() async => _read(hide);

  @override
  Future<Result<void>> setHideCalories({required bool value}) async =>
      _write(() => hide = value);

  @override
  Future<Result<bool>> shareAsked(String membershipId) async =>
      _read(asked.contains(membershipId));

  @override
  Future<Result<void>> setShareAsked(String membershipId) async =>
      _write(() => asked.add(membershipId));

  @override
  Future<Result<bool>> adultConfirmed() async => _read(adult);

  @override
  Future<Result<void>> setAdultConfirmed() async => _write(() => adult = true);

  @override
  Future<Result<void>> clear() async => _write(() {
    plans.clear();
    stored.clear();
    shared.clear();
  });

  @override
  Future<Result<void>> clearAccountData() async => _write(shared.clear);
}

/// The queue's parts the screens use, on the same memory.
class MemoryNutritionQueue extends EmptyNutritionQueue {
  new(this.repo);

  final MemoryNutritionRepository repo;
  bool unsent = false;

  @override
  Future<bool> hasUnsent() async => unsent;

  @override
  Future<List<NutritionShare>> shares() async => repo.shared.values.toList();

  @override
  Future<void> putShare(NutritionShare share) async {
    repo.shared[share.membershipId] = share;
    repo.changed();
  }

  @override
  Future<void> removeShare(String membershipId) async {
    repo.shared.remove(membershipId);
    repo.changed();
  }
}

/// Counts the nudges instead of syncing.
class FakeNutritionSync extends NutritionSync {
  // The base's parameter is private, so it can't be a super parameter.
  // ignore: use_super_parameters
  new(Ref ref) : super(ref);

  static int nudges = 0;

  /// Runs in place of a sync.
  static Future<void> Function()? onRun;

  @override
  void nudge() => nudges++;

  @override
  Future<void> run() async => await onRun?.call();
}

/// The fakes of one test.
class NutritionFakes {
  final repo = MemoryNutritionRepository();
  late final queue = MemoryNutritionQueue(repo);
  final remote = MemoryNutritionRemote();

  List<Override> overrides() => [
    nutritionRepositoryProvider.overrideWithValue(repo),
    nutritionQueueProvider.overrideWithValue(queue),
    nutritionRemoteProvider.overrideWithValue(remote),
    nutritionSyncProvider.overrideWith(FakeNutritionSync.new),
  ];
}
