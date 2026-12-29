import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';

import 'package:gym_tracker/features/body/domain/entities/body_consent.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';
import 'package:gym_tracker/features/body/domain/entities/body_share.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_consent_repositories.dart';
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
    photos.clear();
    return const Success(null);
  }

  /// The photo rows (live and deleted).
  final Map<String, BodyPhoto> photos = {};

  @override
  Future<Result<void>> addPhoto(BodyPhoto photo) async {
    photos[photo.id] = photo;
    _changes.add(null);
    return const Success(null);
  }

  @override
  Future<Result<List<BodyPhoto>>> photosOf(String entryId) async => Success([
    for (final p in photos.values)
      if (!p.deleted && p.entryId == entryId) p,
  ]);

  @override
  Future<Result<List<BodyPhoto>>> allPhotos() async {
    if (failWith case final f?) return Failed(f);
    return Success(
      [
        for (final p in photos.values)
          if (!p.deleted) p,
      ]..sort((a, b) => b.createdAt.compareTo(a.createdAt)),
    );
  }

  @override
  Future<Result<int>> countLivePhotos() async =>
      Success(photos.values.where((p) => !p.deleted).length);

  @override
  Future<Result<void>> markPhotoDeleted(String id) async {
    photos.remove(id);
    _changes.add(null);
    return const Success(null);
  }

  @override
  Future<Result<List<BodyPhoto>>> photosToSync() async =>
      Success(photos.values.toList());

  @override
  Future<Result<void>> markPhotoSynced(
    String id, {
    bool uploaded = false,
    bool deleted = false,
    int? seq,
  }) async => const Success(null);

  @override
  Future<Result<int>> applyRemotePhotos(List<RemoteBodyPhotoRow> rows) async =>
      const Success(0);

  @override
  Future<Result<void>> markPhotoLocal(String id) async => const Success(null);

  @override
  Future<Result<void>> detachFromAccount({required bool photosOnly}) async =>
      const Success(null);
}

class MemoryBodyQueue implements BodyQueue {
  int waiting = 0;
  List<BodyShare> shares = [];

  @override
  Future<List<BodyEntry>> pending(
    int limit, {
    bool deletesOnly = false,
  }) async => const [];

  @override
  Future<void> clearConsentProblems() async {}

  @override
  Future<void> detachFromAccount({required bool photosOnly}) async {}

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

  @override
  Future<int> photoPullCursor() async => 0;

  @override
  Future<void> setPhotoPullCursor(int? value) async {}

  @override
  Future<Set<String>> photoProblems() async => const {};

  @override
  Future<void> markPhotoProblem(String id) async {}

  @override
  Future<Set<String>> fileDeleteRetries() async => const {};

  @override
  Future<void> addFileDeleteRetry(String id) async {}

  @override
  Future<void> clearFileDeleteRetry(String id) async {}
}

/// The account's side for the share switch: it remembers the shares, or
/// fails with [failWith].
class MemoryBodyRemote implements BodyRemote {
  final List<BodyShare> shares = [];
  AppFailure? failWith;
  final calls = <({String id, bool on, bool photos})>[];

  @override
  Future<Result<BodySaved>> saveEntries(List<BodyEntry> entries) async =>
      Success(BodySaved(stored: {for (final e in entries) e.id}));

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

  /// What the account's storage holds, by photo id.
  final Map<String, Uint8List> files = {};

  @override
  Future<Result<BodySaved>> savePhotoRows(List<BodyPhotoItem> items) async =>
      Success(
        BodySaved(
          stored: {
            for (final i in items)
              if (!i.deleted) i.id,
          },
          deleted: {
            for (final i in items)
              if (i.deleted) i.id,
          },
        ),
      );

  @override
  Future<Result<void>> uploadPhoto(String id, Uint8List bytes) async {
    files[id] = bytes;
    return const Success(null);
  }

  @override
  Future<Result<void>> deletePhotoFile(String id) async {
    files.remove(id);
    return const Success(null);
  }

  @override
  Future<Result<Uint8List?>> downloadPhoto(String id) async {
    if (failWith case final f?) return Failed(f);
    return Success(files[id]);
  }

  @override
  Future<Result<BodyPhotoPage>> pullPhotos(
    int afterSeq, {
    int limit = 200,
  }) async =>
      Success(BodyPhotoPage(rows: const [], lastSeq: afterSeq, received: 0));

  @override
  Future<Result<void>> removeAllPhotoFiles() async {
    files.clear();
    return const Success(null);
  }
}

/// The account's answers on consent. It agrees to both until told otherwise
/// ([MemoryBodyConsentRemote.unanswered] for someone never asked).
class MemoryBodyConsentRemote implements BodyConsentRemote {
  new({BodyConsent? state}) : state = state ?? agreed;

  new unanswered({int entries = 0, int photos = 0})
    : state = BodyConsent(
        version: '2026-12-29',
        serverEntries: entries,
        serverPhotos: photos,
      );

  static final agreed = BodyConsent(
    version: '2026-12-29',
    body: BodyConsentChoice(agreed: true, at: DateTime.utc(2026, 12, 29)),
    photos: BodyConsentChoice(agreed: true, at: DateTime.utc(2026, 12, 29)),
  );

  BodyConsent state;

  /// When set, every call fails with it.
  AppFailure? failWith;

  final given =
      <({Set<BodyConsentKind> kinds, String version, String locale})>[];
  final withdrawn = <Set<BodyConsentKind>>[];
  var _clock = DateTime.utc(2026, 12, 30);

  @override
  Future<Result<BodyConsent>> load() async {
    if (failWith case final f?) return Failed(f);
    return Success(state);
  }

  @override
  Future<Result<BodyConsent>> give(
    Set<BodyConsentKind> kinds, {
    required String version,
    required String locale,
    required bool adultOrGuardian,
  }) async {
    if (failWith case final f?) return Failed(f);
    given.add((kinds: kinds, version: version, locale: locale));
    final at = _clock = _clock.add(const Duration(minutes: 1));
    final yes = BodyConsentChoice(agreed: true, at: at);
    state = BodyConsent(
      version: state.version,
      body: kinds.contains(BodyConsentKind.body) ? yes : state.body,
      photos: kinds.contains(BodyConsentKind.photos) ? yes : state.photos,
      serverEntries: state.serverEntries,
      serverPhotos: state.serverPhotos,
    );
    return Success(state);
  }

  @override
  Future<Result<BodyConsent>> withdraw(Set<BodyConsentKind> kinds) async {
    if (failWith case final f?) return Failed(f);
    withdrawn.add(kinds);
    final at = _clock = _clock.add(const Duration(minutes: 1));
    final no = BodyConsentChoice(at: at);
    final all = kinds.contains(BodyConsentKind.body);
    state = BodyConsent(
      version: state.version,
      body: all ? no : state.body,
      photos: no,
      serverEntries: all ? 0 : state.serverEntries,
    );
    return Success(state);
  }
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
