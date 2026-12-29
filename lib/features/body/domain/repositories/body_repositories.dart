import 'dart:typed_data';

import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';
import 'package:gym_tracker/features/body/domain/entities/body_share.dart';
import 'package:gym_tracker/features/body/domain/entities/body_units.dart';
import 'package:meta/meta.dart';

/// A row of the account's `body_entries`: a live [entry], or a tombstone
/// ([entry] null, [deleted] true).
@immutable
class RemoteBodyRow {
  const new({required this.id, required this.seq, this.entry});

  final String id;

  /// The account's `server_seq` of this row.
  final int seq;
  final BodyEntry? entry;

  bool get deleted => entry == null;

  @override
  String toString() => 'RemoteBodyRow($id, seq: $seq, deleted: $deleted)';
}

/// A page of the account's rows after a cursor. [received] counts every row
/// (also those the app could not read, [skipped]); [lastSeq] is the position
/// after the page.
@immutable
class BodyPage {
  const new({
    required this.rows,
    required this.lastSeq,
    required this.received,
    this.skipped = 0,
  });

  final List<RemoteBodyRow> rows;
  final int lastSeq;
  final int received;
  final int skipped;
}

/// A row of the account's `body_photos`: a live photo ([entryId], [pose] and
/// [createdAt] set), or a tombstone (all null, [deleted] true).
@immutable
class RemoteBodyPhotoRow {
  const new({
    required this.id,
    required this.seq,
    this.entryId,
    this.pose,
    this.createdAt,
  });

  final String id;
  final int seq;
  final String? entryId;
  final BodyPose? pose;
  final DateTime? createdAt;

  bool get deleted => entryId == null;

  @override
  String toString() => 'RemoteBodyPhotoRow($id, seq: $seq)';
}

/// A page of the account's photo rows after a cursor ([received] counts the
/// rows the app could not read too).
@immutable
class BodyPhotoPage {
  const new({
    required this.rows,
    required this.lastSeq,
    required this.received,
  });

  final List<RemoteBodyPhotoRow> rows;
  final int lastSeq;
  final int received;
}

/// What the account did with a batch (`save_body_entries`, and
/// `save_body_photos`: same answer, refused reasons `invalid_body_photo` and
/// `too_many_body_photos`).
@immutable
class BodySaved {
  const new({
    this.stored = const {},
    this.deleted = const {},
    this.refused = const {},
  });

  final Set<String> stored;
  final Set<String> deleted;

  /// Refused ids and why (`invalid_body_entry`, `gym_entry`,
  /// `too_many_body_entries`).
  final Map<String, String> refused;
}

/// The measurements on this phone. Never waits for the network. Errors never
/// carry a value or a note.
abstract interface class BodyRepository {
  /// Fires after every write (the screens read again).
  Stream<void> get changes;

  /// Live entries, newest first.
  Future<Result<List<BodyEntry>>> list();

  Future<Result<BodyEntry?>> get(String id);

  /// Stores a new or edited entry (already checked); it waits to be sent.
  Future<Result<void>> upsert(BodyEntry entry);

  /// Never on the account: the row goes. On the account: a tombstone (values
  /// and note cleared) waits to delete it there too.
  Future<Result<void>> markDeleted(String id);

  /// Takes rows from the account (merge rules in `docs/features/body_progress.md`);
  /// returns how many rows changed.
  Future<Result<int>> applyRemote(List<RemoteBodyRow> rows);

  /// Live entries on the phone (for the cap).
  Future<Result<int>> countLive();

  /// Removes every entry and photo row from the phone.
  Future<Result<void>> clear();

  // --- Progress photos (the files are `BodyPhotoFiles`) ---

  /// Stores a new photo row (its file is already written); it waits to be
  /// sent when photos may leave the phone.
  Future<Result<void>> addPhoto(BodyPhoto photo);

  /// The live photos of one entry.
  Future<Result<List<BodyPhoto>>> photosOf(String entryId);

  /// Every live photo, newest first.
  Future<Result<List<BodyPhoto>>> allPhotos();

  /// Live photos on the phone (for the cap).
  Future<Result<int>> countLivePhotos();

  /// Never on the account: the row goes. On the account: a tombstone waits
  /// to delete it there too.
  Future<Result<void>> markPhotoDeleted(String id);

  /// Photos that wait for the account: rows to send (their entry is on the
  /// account), files to upload, and tombstones.
  Future<Result<List<BodyPhoto>>> photosToSync();

  /// The account has the row; with [uploaded] the file too. With [deleted]
  /// the account confirmed the delete: the tombstone's row goes. A photo
  /// deleted since it was sent keeps its tombstone.
  Future<Result<void>> markPhotoSynced(
    String id, {
    bool uploaded = false,
    bool deleted = false,
    int? seq,
  });

  /// Takes photo rows from the account; returns how many rows changed.
  Future<Result<int>> applyRemotePhotos(List<RemoteBodyPhotoRow> rows);

  /// The picture of [id] is now a file on this phone.
  Future<Result<void>> markPhotoLocal(String id);

  /// The account's copy is deleted (consent withdrawn), in one transaction:
  /// every live entry stays (the gym's become the member's own), nothing is
  /// marked as sent, waiting deletes and photo rows without a file go, and
  /// the pull starts from 0. With [photosOnly] the photo part only. Never
  /// removes a live entry or a photo file.
  Future<Result<void>> detachFromAccount({required bool photosOnly});
}

/// The picture files on this phone (`<support dir>/body_photos/<id>.jpg`),
/// and the copies downloaded from the account (a temporary folder, emptied
/// on sign-out). Never logs a path.
abstract interface class BodyPhotoFiles {
  Future<void> write(String id, Uint8List bytes);

  /// The picture from this phone, else a downloaded copy; null when neither.
  Future<Uint8List?> read(String id);

  /// A downloaded copy (the file is not on this phone).
  Future<void> writeCache(String id, Uint8List bytes);

  /// Removes the file and any downloaded copy.
  Future<void> delete(String id);

  /// Removes every file and every downloaded copy.
  Future<void> deleteAll();

  /// Removes the downloaded copies only (sign-out).
  Future<void> clearCache();
}

/// The member's choice about photo backup (off by default).
abstract interface class BodyPhotoPrefs {
  bool get backupOn;
  Future<void> setBackupOn({required bool value});
}

/// What waits to be sent, and where the pull stopped.
abstract interface class BodyQueue {
  /// Entries (and deletes) not on the account yet and not refused, oldest
  /// change first. Gym entries are never sent, only their deletes. With
  /// [deletesOnly] (no consent) only the deletes.
  Future<List<BodyEntry>> pending(int limit, {bool deletesOnly = false});

  /// What was refused for want of consent waits again, and so do the photos
  /// the account refused.
  Future<void> clearConsentProblems();

  /// The preferences' part of [BodyRepository.detachFromAccount]: no cached
  /// share (with [photosOnly], none with photos), no photo marks.
  Future<void> detachFromAccount({required bool photosOnly});

  /// The account has [id] as it was at [updatedAt]; a confirmed delete
  /// removes the row. A newer edit since then keeps it queued.
  Future<void> markSynced(String id, DateTime updatedAt);

  /// The account refused it: kept on the phone, not sent again until edited.
  Future<void> markProblem(String id, String reason);

  Future<int> pendingCount();

  /// Everything waits again (the account's data was erased); deleted rows and
  /// the gym's entries go; the pull starts from 0.
  Future<void> resetAll();

  /// The last `server_seq` taken (0 = from the start).
  Future<int> pullCursor();
  Future<void> setPullCursor(int? value);

  /// The shares last read from the account.
  Future<List<BodyShare>> cachedShares();
  Future<void> setCachedShares(List<BodyShare> shares);

  /// The last photo row `server_seq` taken (0 = from the start).
  Future<int> photoPullCursor();
  Future<void> setPhotoPullCursor(int? value);

  /// Photos the account refused (too many, invalid): kept on the phone, not
  /// sent again.
  Future<Set<String>> photoProblems();
  Future<void> markPhotoProblem(String id);

  /// Ids whose file could not be removed from the account when the photo was
  /// deleted; tried again on the next sync.
  Future<Set<String>> fileDeleteRetries();
  Future<void> addFileDeleteRetry(String id);
  Future<void> clearFileDeleteRetry(String id);
}

/// The account's side (migration 0055).
abstract interface class BodyRemote {
  /// Up to 100 entries (or deletes: [BodyEntry.deleted]).
  Future<Result<BodySaved>> saveEntries(List<BodyEntry> entries);

  /// Rows with `server_seq` after [afterSeq], oldest first.
  Future<Result<BodyPage>> pull(int afterSeq, {int limit = 200});

  /// The member's shares with their gyms. `UnauthorizedFailure` when there is
  /// no person (signed out, no account).
  Future<Result<List<BodyShare>>> myShares();

  Future<Result<void>> setShare(
    String membershipId, {
    required bool on,
    required bool photos,
  });

  /// Erases the account's body data: the photo files first (Storage API),
  /// then `delete_my_body_data`.
  Future<Result<void>> deleteAll();

  // --- Progress photos (private bucket `body-photos`) ---

  /// Up to 100 photo rows (or deletes) of the member's own entries
  /// (`save_body_photos`).
  Future<Result<BodySaved>> savePhotoRows(List<BodyPhotoItem> items);

  /// `<person id>/<id>.jpg`; the row is sent first.
  Future<Result<void>> uploadPhoto(String id, Uint8List bytes);

  /// Removes the file through the Storage API (never SQL). A missing file is
  /// not an error.
  Future<Result<void>> deletePhotoFile(String id);

  /// The member's own file (null when the account has none).
  Future<Result<Uint8List?>> downloadPhoto(String id);

  /// Photo rows with `server_seq` after [afterSeq], oldest first.
  Future<Result<BodyPhotoPage>> pullPhotos(int afterSeq, {int limit = 200});

  /// Removes every file in the member's folder (pages of 100), before the
  /// account's body data is erased.
  Future<Result<void>> removeAllPhotoFiles();
}

/// One item of `save_body_photos`: a photo, or its delete.
@immutable
class BodyPhotoItem {
  const new({
    required this.id,
    this.entryId,
    this.pose,
    this.createdAt,
    this.deleted = false,
  });

  // Named after what it makes; the class's one constructor is primary.
  // ignore: prefer_constructors_over_static_methods
  static BodyPhotoItem of(BodyPhoto photo) => BodyPhotoItem(
    id: photo.id,
    entryId: photo.entryId,
    pose: photo.pose,
    createdAt: photo.createdAt,
  );

  // Same as [of].
  // ignore: prefer_constructors_over_static_methods
  static BodyPhotoItem delete(String id) =>
      BodyPhotoItem(id: id, deleted: true);

  final String id;
  final String? entryId;
  final BodyPose? pose;
  final DateTime? createdAt;
  final bool deleted;
}

abstract interface class BodyUnitsStore {
  BodyUnitSystem get system;
  Future<void> setSystem(BodyUnitSystem value);
}

/// No phone database this start.
class EmptyBodyQueue implements BodyQueue {
  const new();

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
  Future<int> pendingCount() async => 0;

  @override
  Future<void> resetAll() async {}

  @override
  Future<int> pullCursor() async => 0;

  @override
  Future<void> setPullCursor(int? value) async {}

  @override
  Future<List<BodyShare>> cachedShares() async => const [];

  @override
  Future<void> setCachedShares(List<BodyShare> shares) async {}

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
