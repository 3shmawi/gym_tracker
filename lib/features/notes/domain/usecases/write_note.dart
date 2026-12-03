import 'package:gym_tracker/core/ids/uuid.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/notes/domain/entities/note.dart';
import 'package:gym_tracker/features/notes/domain/repositories/notes_repository.dart';
import 'package:gym_tracker/features/notes/domain/usecases/note_rules.dart';

/// Writes, edits and deletes notes by the rules of `NoteRules`: the text is
/// cleaned and checked, links are dropped when they aren't a valid id, and
/// a new note is refused once the phone holds [NoteRules.maxNotes].
class WriteNote {
  const new(this._repo, {DateTime Function()? now, String Function()? newId})
    : _now = now ?? DateTime.now,
      _newId = newId ?? Uuid.v4;

  final NotesRepository _repo;
  final DateTime Function() _now;
  final String Function() _newId;

  /// A new note. `ValidationFailure` for text that can't be saved,
  /// `NotesFailure(limitReached)` over the cap.
  Future<Result<Note>> add(
    String raw, {
    String? exerciseId,
    String? dayId,
  }) async {
    if (NoteRules.check(raw) != null) return const Failed(ValidationFailure());
    switch (await _repo.count()) {
      case Failed(:final failure):
        return Failed(failure);
      case Success(:final value) when value >= NoteRules.maxNotes:
        return const Failed(NotesFailure(NotesProblem.limitReached));
      case Success():
    }
    final at = _now().toUtc();
    final note = Note(
      id: _newId(),
      body: NoteRules.clean(raw),
      exerciseId: NoteRules.isId(exerciseId) ? exerciseId : null,
      dayId: NoteRules.isId(dayId) ? dayId : null,
      createdAt: at,
      updatedAt: at,
    );
    return switch (await _repo.add(note)) {
      Success() => Success(note),
      Failed(:final failure) => Failed(failure),
    };
  }

  /// [note] with new text and link ([exerciseId] null unlinks it).
  Future<Result<Note>> edit(
    Note note,
    String raw, {
    required String? exerciseId,
  }) async {
    if (NoteRules.check(raw) != null) return const Failed(ValidationFailure());
    final edited = note.copyWith(
      body: NoteRules.clean(raw),
      exerciseId: () => NoteRules.isId(exerciseId) ? exerciseId : null,
      updatedAt: _now().toUtc(),
    );
    return switch (await _repo.update(edited)) {
      Success() => Success(edited),
      Failed(:final failure) => Failed(failure),
    };
  }

  Future<Result<void>> delete(Note note) => _repo.delete(note.id);
}
