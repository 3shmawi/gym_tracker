import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show AsyncNotifierProviderFamily;
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/library/presentation/library_providers.dart';
import 'package:gym_tracker/features/notes/domain/entities/note.dart';
import 'package:gym_tracker/features/notes/domain/usecases/write_note.dart';
import 'package:gym_tracker/features/notes/presentation/notes_providers.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';

/// Where a note was written from (analytics `source`).
enum NoteSource { home, workout, exercise, link }

/// The notes thread: every note, or one exercise's (the family argument),
/// oldest first. Errors carry an `AppFailure` for `ErrorView`.
final AsyncNotifierProviderFamily<NotesController, List<Note>, String?>
notesControllerProvider = AsyncNotifierProvider.autoDispose
    .family<NotesController, List<Note>, String?>(
      NotesController.new,
      retry: (_, _) => null,
    );

class NotesController extends AsyncNotifier<List<Note>> {
  new(this.exerciseId);

  /// Only this exercise's notes (and new notes are linked to it); null: all.
  final String? exerciseId;

  WriteNote get _write => WriteNote(
    ref.read(notesRepositoryProvider),
    now: ref.read(clockProvider),
  );

  @override
  Future<List<Note>> build() async => switch (await ref
      .read(notesRepositoryProvider)
      .load(exerciseId: exerciseId)) {
    Success(:final value) => value,
    Failed(:final failure) => throw failure,
  };

  Future<void> retry() async {
    ref.invalidateSelf();
    await future.catchError((_) => const <Note>[]);
  }

  /// Writes a note; the failure when it couldn't be saved (the text stays
  /// in the composer).
  Future<Result<Note>> add(
    String text, {
    required NoteSource source,
    String? exerciseId,
    String? dayId,
  }) async {
    final result = await _write.add(
      text,
      exerciseId: exerciseId ?? this.exerciseId,
      dayId: dayId,
    );
    if (result case Success(:final value)) {
      _put([...?state.value, value]);
      unawaited(
        Analytics.capture('note_added', {
          'source': source.name,
          'linked': value.exerciseId != null,
        }),
      );
    }
    return result;
  }

  Future<Result<Note>> edit(
    Note note,
    String text, {
    required String? exerciseId,
  }) async {
    final result = await _write.edit(note, text, exerciseId: exerciseId);
    if (result case Success(:final value)) {
      _put([
        for (final n in state.value ?? const <Note>[])
          if (n.id == value.id) value else n,
      ]);
      unawaited(Analytics.capture('note_edited'));
    }
    return result;
  }

  Future<Result<void>> delete(Note note) async {
    final result = await _write.delete(note);
    if (result is Success<void>) {
      _put([
        for (final n in state.value ?? const <Note>[])
          if (n.id != note.id) n,
      ]);
      unawaited(Analytics.capture('note_deleted'));
    }
    return result;
  }

  void _put(List<Note> notes) {
    // The one-line hints elsewhere read the newest note per exercise.
    ref.invalidate(latestNotesProvider);
    // A filtered thread keeps only its exercise's notes after an unlink.
    final id = exerciseId;
    state = AsyncData([
      for (final n in notes)
        if (id == null || n.exerciseId == id) n,
    ]);
  }
}

/// Each exercise's newest note, by id, for the one-line hints. Empty when
/// notes are off or unavailable: a hint is never an error.
final FutureProvider<Map<String, Note>> latestNotesProvider =
    FutureProvider.autoDispose<Map<String, Note>>((ref) async {
      if (!ref.watch(notesEnabledProvider)) return const {};
      return switch (await ref
          .watch(notesRepositoryProvider)
          .latestByExercise()) {
        Success(:final value) => value,
        Failed() => const {},
      };
    });

/// The exercises a note can be linked to, in the order the member most
/// likely wants: the day of the workout in progress (or the next day) in
/// plan order, then the following days; each exercise once. Empty without
/// a plan.
final FutureProvider<List<Exercise>> noteExercisesProvider =
    FutureProvider.autoDispose<List<Exercise>>((ref) async {
      final next = await ref.watch(nextWorkoutControllerProvider.future);
      if (next == null) return const [];
      final days = next.days;
      final seen = <String>{};
      return [
        for (var i = 0; i < days.length; i++)
          for (final e in days[(next.dayIndex + i) % days.length].exercises)
            if (seen.add(e.id)) e,
      ];
    });

/// Names for the exercise chips on notes: the plan's, then the library's
/// (a note can outlive its plan exercise).
final Provider<Map<String, LocalizedName>> noteExerciseNamesProvider =
    Provider.autoDispose<Map<String, LocalizedName>>((ref) {
      final library = ref.watch(exerciseLibraryProvider);
      final plan = ref.watch(noteExercisesProvider).value ?? const [];
      return {
        for (final e in library.all) e.id: e.defaults.name,
        for (final e in plan) e.id: e.name,
      };
    });
