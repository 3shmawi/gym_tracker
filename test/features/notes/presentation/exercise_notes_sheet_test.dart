import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/notes/domain/entities/note.dart';
import 'package:gym_tracker/features/notes/presentation/exercise_notes_sheet.dart';
import 'package:gym_tracker/features/notes/presentation/notes_controller.dart';
import 'package:gym_tracker/features/notes/presentation/notes_providers.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';

import '../../../helpers/memory_notes.dart';
import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';

final DateTime _at = DateTime.utc(2026, 12, 2, 17);

Note note(String id, String body, {String exerciseId = 'squat', int min = 0}) =>
    Note(
      id: id,
      body: body,
      exerciseId: exerciseId,
      createdAt: _at.add(Duration(minutes: min)),
      updatedAt: _at.add(Duration(minutes: min)),
    );

Widget sheet(
  MemoryNotesRepository repo, {
  VoidCallback? onSeeAll,
  String? dayId,
}) => ProviderScope(
  overrides: [
    notesRepositoryProvider.overrideWithValue(repo),
    clockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 2, 18)),
  ],
  child: AppScaffold(
    body: Align(
      alignment: Alignment.bottomCenter,
      child: ExerciseNotesSheet(
        exerciseId: 'squat',
        title: 'Notes for Squat',
        source: NoteSource.workout,
        dayId: dayId,
        onSeeAll: onSeeAll,
      ),
    ),
  ),
);

void main() {
  group(ExerciseNotesSheet, () {
    testWidgets("only this exercise's notes, newest at the bottom", (
      tester,
    ) async {
      final repo = MemoryNotesRepository()
        ..notes.addAll([
          note('a', 'Seat on 4', min: 1),
          note('b', 'Bench note', exerciseId: 'bench', min: 2),
          note('c', 'Knees out', min: 3),
        ]);
      await tester.pumpApp(sheet(repo));
      await tester.pumpAndSettle();
      expect(find.text('Bench note'), findsNothing);
      expect(
        tester.getRect(find.text('Knees out')).top,
        greaterThan(tester.getRect(find.text('Seat on 4')).top),
      );
    });

    testWidgets(
      'empty: says what helps; a note is linked to the exercise and day',
      (tester) async {
        final repo = MemoryNotesRepository();
        await tester.pumpApp(sheet(repo, dayId: 'day-2'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('notes_sheet_empty')), findsOneWidget);
        await tester.enterText(
          find.byKey(const Key('note_field')),
          'Seat on 4',
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('note_send')));
        await tester.pumpAndSettle();
        expect(repo.notes.single.exerciseId, 'squat');
        expect(repo.notes.single.dayId, 'day-2');
        expect(find.text('Seat on 4'), findsOneWidget);
        // No link button: it is already this exercise's.
        expect(find.byKey(const Key('note_link_button')), findsNothing);
      },
    );

    testWidgets('see all opens the whole thread', (tester) async {
      var opened = 0;
      await tester.pumpApp(
        sheet(MemoryNotesRepository(), onSeeAll: () => opened++),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('notes_sheet_see_all')));
      expect(opened, 1);
    });

    testWidgets('shows only the latest ${ExerciseNotesSheet.shown}', (
      tester,
    ) async {
      final repo = MemoryNotesRepository()
        ..notes.addAll([
          for (var i = 0; i < 25; i++) note('n$i', 'note $i', min: i),
        ]);
      await tester.pumpApp(sheet(repo));
      await tester.pumpAndSettle();
      final list = tester.widget<ListView>(
        find.byKey(const Key('notes_sheet_list')),
      );
      expect(
        (list.childrenDelegate as SliverChildBuilderDelegate).childCount,
        ExerciseNotesSheet.shown,
      );
    });
  });

  screensUiTests({
    'exercise_notes_sheet_empty': () => sheet(MemoryNotesRepository()),
    'exercise_notes_sheet': () => sheet(
      MemoryNotesRepository()
        ..notes.addAll([
          note('a', 'Seat on 4, grip a bit wider.', min: 1),
          note('b', 'Last set too heavy: drop 2.5 next time.', min: 3),
        ]),
      onSeeAll: () {},
    ),
  });
}
