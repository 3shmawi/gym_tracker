import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_share.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';
import 'package:gym_tracker/features/body/presentation/body_sync.dart';

/// Body measurements in memory, for widget and controller tests (the real
/// store is SQLite).
class MemoryBodyRepository implements BodyRepository {
  final Map<String, BodyEntry> entries = {};
  final _changes = StreamController<void>.broadcast();

  /// When set, every read fails with it.
  AppFailure? failWith;

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<Result<List<BodyEntry>>> list() async {
    if (failWith case final f?) return Failed(f);
    return Success(
      [
        for (final e in entries.values)
          if (!e.deleted) e,
      ]..sort((a, b) => b.measuredAt.compareTo(a.measuredAt)),
    );
  }

  @override
  Future<Result<BodyEntry?>> get(String id) async => Success(entries[id]);

  @override
  Future<Result<void>> upsert(BodyEntry entry) async {
    entries[entry.id] = entry;
    _changes.add(null);
    return const Success(null);
  }

  @override
  Future<Result<void>> markDeleted(String id) async {
    entries.remove(id);
    _changes.add(null);
    return const Success(null);
  }

  @override
  Future<Result<int>> applyRemote(List<RemoteBodyRow> rows) async =>
      const Success(0);

  @override
  Future<Result<int>> countLive() async => Success(entries.length);

  @override
  Future<Result<void>> clear() async {
    entries.clear();
    return const Success(null);
  }
}

class MemoryBodyQueue implements BodyQueue {
  int waiting = 0;
  List<BodyShare> shares = [];

  @override
  Future<List<BodyEntry>> pending(int limit) async => const [];

  @override
  Future<void> markSynced(String id, DateTime updatedAt) async {}

  @override
  Future<void> markProblem(String id, String reason) async {}

  @override
  Future<int> pendingCount() async => waiting;

  @override
  Future<void> resetAll() async {}

  @override
  Future<int> pullCursor() async => 0;

  @override
  Future<void> setPullCursor(int? value) async {}

  @override
  Future<List<BodyShare>> cachedShares() async => shares;

  @override
  Future<void> setCachedShares(List<BodyShare> value) async => shares = value;
}

/// The account's side for the share switch: it remembers the shares, or
/// fails with [failWith].
class MemoryBodyRemote implements BodyRemote {
  final List<BodyShare> shares = [];
  AppFailure? failWith;
  final calls = <({String id, bool on, bool photos})>[];

  @override
  Future<Result<BodySaved>> saveEntries(List<BodyEntry> entries) async =>
      const Success(BodySaved());

  @override
  Future<Result<BodyPage>> pull(int afterSeq, {int limit = 200}) async =>
      Success(BodyPage(rows: const [], lastSeq: afterSeq, received: 0));

  @override
  Future<Result<List<BodyShare>>> myShares() async => Success(List.of(shares));

  @override
  Future<Result<void>> setShare(
    String membershipId, {
    required bool on,
    required bool photos,
  }) async {
    calls.add((id: membershipId, on: on, photos: photos));
    if (failWith case final f?) return Failed(f);
    shares.removeWhere((s) => s.membershipId == membershipId);
    if (on) shares.add(BodyShare(membershipId: membershipId, photos: photos));
    return const Success(null);
  }

  @override
  Future<Result<void>> deleteAll() async => const Success(null);
}

/// Counts the nudges instead of syncing.
class FakeBodySync extends BodySync {
  // The base's parameter is private (`_ref`), so it can't be a super parameter.
  // ignore: use_super_parameters
  new(Ref ref) : super(ref);

  int nudges = 0;

  @override
  void nudge() => nudges++;
}
