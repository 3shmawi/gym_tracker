import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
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

/// What the account did with a batch (`save_body_entries`).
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

  /// Removes every entry from the phone.
  Future<Result<void>> clear();
}

/// What waits to be sent, and where the pull stopped.
abstract interface class BodyQueue {
  /// Entries (and deletes) not on the account yet and not refused, oldest
  /// change first. Gym entries are never sent, only their deletes.
  Future<List<BodyEntry>> pending(int limit);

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

  /// Erases the account's body data (`delete_my_body_data`).
  Future<Result<void>> deleteAll();
}

abstract interface class BodyUnitsStore {
  BodyUnitSystem get system;
  Future<void> setSystem(BodyUnitSystem value);
}

/// No phone database this start.
class EmptyBodyQueue implements BodyQueue {
  const new();

  @override
  Future<List<BodyEntry>> pending(int limit) async => const [];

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
}
