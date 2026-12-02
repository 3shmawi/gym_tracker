import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/notes/domain/entities/note.dart';
import 'package:gym_tracker/features/notes/presentation/notes_controller.dart';
import 'package:gym_tracker/features/notes/presentation/notes_providers.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';

import '../../../helpers/memory_notes.dart';

void main() {
  late MemoryNotesRepository repo;

  setUp(() => repo = MemoryNotesRepository());

  ProviderContainer app() {
    final c = ProviderContainer(
      overrides: [
        notesRepositoryProvider.overrideWithValue(repo),
        clockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 2, 18)),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  Note ok(Result<Note> r) => (r as Success<Note>).value;

  test('add, edit, delete keep the thread and the phone in step', () async {
    final c = app();
    final provider = notesControllerProvider(null);
    c.listen(provider, (_, _) {});
    await c.read(provider.future);
    final ctrl = c.read(provider.notifier);

    final a = ok(await ctrl.add('Gym was full', source: NoteSource.home));
    final b = ok(
      await ctrl.add(
        'Seat on 4',
        exerciseId: 'flat_db_press',
        source: NoteSource.home,
      ),
    );
    expect(c.read(provider).value, [a, b]);

    final edited = ok(await ctrl.edit(b, 'Seat on 5', exerciseId: null));
    expect(c.read(provider).value!.last.body, 'Seat on 5');
    expect(repo.notes.last, edited);

    await ctrl.delete(a);
    expect(c.read(provider).value, [edited]);
    expect(repo.notes, [edited]);
  });

  test(
    "one exercise's thread links new notes and drops unlinked ones",
    () async {
      final c = app();
      final provider = notesControllerProvider('squat');
      c.listen(provider, (_, _) {});
      await c.read(provider.future);
      final ctrl = c.read(provider.notifier);
      final n = ok(await ctrl.add('Knees out', source: NoteSource.exercise));
      expect(n.exerciseId, 'squat');
      await ctrl.edit(n, 'Knees out', exerciseId: null);
      expect(c.read(provider).value, isEmpty);
      expect(repo.notes.single.exerciseId, isNull);
    },
  );

  test('invalid text: refused, nothing stored, no event', () async {
    final c = app();
    final provider = notesControllerProvider(null);
    c.listen(provider, (_, _) {});
    await c.read(provider.future);
    final r = await c
        .read(provider.notifier)
        .add('   ', source: NoteSource.home);
    expect(r, isA<Failed<Note>>());
    expect(repo.notes, isEmpty);
  });
}
