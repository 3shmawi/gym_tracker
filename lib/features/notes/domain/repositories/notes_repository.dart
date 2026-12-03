import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/notes/domain/entities/note.dart';

/// The notes on this phone. Never waits for the network. Errors never carry
/// a note's text.
abstract interface class NotesRepository {
  /// Every note (or only [exerciseId]'s), oldest first.
  Future<Result<List<Note>>> load({String? exerciseId});

  /// Each exercise's newest note, by exercise id (the one-line hint on the
  /// workout card and the home list).
  Future<Result<Map<String, Note>>> latestByExercise();

  /// How many rows the phone holds (for the cap).
  Future<Result<int>> count();

  /// Stores a new note (already checked).
  Future<Result<void>> add(Note note);

  /// Replaces a note's text and link (already checked).
  Future<Result<void>> update(Note note);

  /// Removes a note (kept as a deleted row only while the backup must still
  /// delete it).
  Future<Result<void>> delete(String id);

  /// Removes every note from the phone (sign-out "remove", delete account
  /// "erase").
  Future<Result<void>> clear();
}
