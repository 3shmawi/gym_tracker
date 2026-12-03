import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/notes/domain/entities/note.dart';
import 'package:gym_tracker/features/notes/domain/repositories/notes_repository.dart';

/// Notes in memory, for widget tests (the real store is SQLite).
class MemoryNotesRepository implements NotesRepository {
  final List<Note> notes = [];

  @override
  Future<Result<List<Note>>> load({String? exerciseId}) async => Success([
    for (final n in notes)
      if (exerciseId == null || n.exerciseId == exerciseId) n,
  ]);

  @override
  Future<Result<Map<String, Note>>> latestByExercise() async {
    final latest = <String, Note>{};
    for (final n in notes) {
      final id = n.exerciseId;
      if (id == null) continue;
      final seen = latest[id];
      if (seen == null || !n.createdAt.isBefore(seen.createdAt)) latest[id] = n;
    }
    return Success(latest);
  }

  @override
  Future<Result<int>> count() async => Success(notes.length);

  @override
  Future<Result<void>> add(Note note) async {
    notes.add(note);
    return const Success(null);
  }

  @override
  Future<Result<void>> update(Note note) async {
    final i = notes.indexWhere((n) => n.id == note.id);
    if (i < 0) return const Failed(NotFoundFailure());
    notes[i] = note;
    return const Success(null);
  }

  @override
  Future<Result<void>> delete(String id) async {
    notes.removeWhere((n) => n.id == id);
    return const Success(null);
  }

  @override
  Future<Result<void>> clear() async {
    notes.clear();
    return const Success(null);
  }
}
