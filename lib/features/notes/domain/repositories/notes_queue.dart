import 'package:gym_tracker/features/backup/domain/entities/restore.dart';
import 'package:gym_tracker/features/notes/domain/entities/note.dart';
import 'package:meta/meta.dart';

/// One note waiting for the backup: its new version, or a delete
/// ([note] null). [updatedAt] is the version that was read, so an edit made
/// while it uploads stays queued (docs/designs/notes.md §4).
@immutable
class NoteUpload {
  const new({required this.id, required this.updatedAt, this.note});

  final String id;
  final DateTime updatedAt;

  /// Null: the note was deleted on the phone; delete it on the account.
  final Note? note;

  bool get deleted => note == null;

  @override
  String toString() => 'NoteUpload($id, deleted: $deleted)';
}

/// What the account did with a batch (`save_personal_notes`).
@immutable
class NotesSaved {
  const new({
    this.stored = const {},
    this.deleted = const {},
    this.refused = const {},
  });

  final Set<String> stored;
  final Set<String> deleted;

  /// Refused ids and why (`invalid_note`, `too_many_notes`).
  final Map<String, String> refused;
}

/// A page of the account's notes: the ones the app can read (the rest are
/// counted in [skipped]); [next] is null on the last page. The cursor is the
/// note's `created_at` and id, as for workouts.
@immutable
class NotesPage {
  const new({required this.notes, this.skipped = 0, this.next});

  final List<Note> notes;
  final int skipped;
  final RestoreCursor? next;
}

/// The notes waiting on this phone for the backup, and where restored notes
/// go. Only used while backup is on.
abstract interface class NotesQueue {
  /// Notes not on the account yet and not refused, oldest change first.
  Future<List<NoteUpload>> pending(int limit);

  /// The account has [id] as it was at [updatedAt]; a deleted note's row
  /// goes. A newer edit since then keeps it queued.
  Future<void> markSynced(String id, DateTime updatedAt);

  /// The account refused it: kept on the phone, not sent again until edited.
  Future<void> markProblem(String id, String reason);

  Future<int> pendingCount();
  Future<int> problemCount();

  /// Everything waits again (the backup was erased); deleted rows go.
  Future<void> resetAll();

  /// Restored notes, already on the account: added unless the phone has
  /// them (by id). Returns how many were added.
  Future<int> addBackedUp(List<Note> notes);
}

/// No phone database this start: nothing is queued or restored.
class EmptyNotesQueue implements NotesQueue {
  const new();

  @override
  Future<List<NoteUpload>> pending(int limit) async => const [];

  @override
  Future<void> markSynced(String id, DateTime updatedAt) async {}

  @override
  Future<void> markProblem(String id, String reason) async {}

  @override
  Future<int> pendingCount() async => 0;

  @override
  Future<int> problemCount() async => 0;

  @override
  Future<void> resetAll() async {}

  @override
  Future<int> addBackedUp(List<Note> notes) async => 0;
}
