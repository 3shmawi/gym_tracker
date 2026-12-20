import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/notes/presentation/notes_view.dart';

import '../helpers/demo.dart';

/// Notes (docs/designs/notes.md): home → the note button → the keyboard is
/// up → "Gym was full, did legs first." → send → link the bench press →
/// "Seat on 4, grip a bit wider." → send (the bubble shows the exercise) →
/// long press the first note → edit → save → back home: the bench press
/// shows its note → start the workout → the note is on the card → Notes on
/// it → "Drop 2.5 next time." → the card shows the new note → log a set →
/// finish → back home: "Done today" lists the bench press → tap it → write
/// "Felt heavy today." → send → it shows under the row.
/// Starts on the home screen with the 5-day plan and the `notes` flag on.
Future<void> notesFlow(WidgetTester tester) async {
  Future<void> tap(Finder finder, [int pause = 900]) async {
    await tester.ensureVisible(finder.first);
    await tester.pumpAndSettle();
    await tester.tap(finder.hitTestable().first);
    await tester.pumpAndSettle();
    await beat(tester, pause);
  }

  Future<void> type(String text) async {
    await tester.enterText(find.byKey(const Key('note_field')), text);
    await tester.pump();
    await beat(tester, 1200);
  }

  await tap(find.byKey(const Key('home_notes_button')), 1200);
  expect(find.byType(NotesView), findsOneWidget);

  // A quick note about the day.
  await type('Gym was full, did legs first.');
  await tap(find.byKey(const Key('note_send')), 1200);
  expect(find.text('Gym was full, did legs first.'), findsOneWidget);

  // A note about one exercise: link it, write, send.
  await tap(find.byKey(const Key('note_link_button')), 1200);
  await tap(find.byKey(const Key('note_link_flat_db_press')));
  expect(find.byKey(const Key('note_linked_chip')), findsOneWidget);
  await type('Seat on 4, grip a bit wider.');
  await tap(find.byKey(const Key('note_send')), 1500);
  expect(find.text('Seat on 4, grip a bit wider.'), findsOneWidget);
  expect(find.text('Flat Dumbbell Press'), findsOneWidget);

  // Fix the first note: long press → Edit → save.
  await tester.longPress(find.text('Gym was full, did legs first.'));
  await tester.pumpAndSettle();
  await beat(tester);
  await tap(find.byKey(const Key('note_action_edit')));
  await type('Gym was full, did legs first. Felt strong.');
  await tap(find.byKey(const Key('note_send')), 1500);
  expect(
    find.text('Gym was full, did legs first. Felt strong.'),
    findsOneWidget,
  );

  // Back home: the notes stay on the phone, and the bench press shows its
  // note under it.
  await tester.pageBack();
  await tester.pumpAndSettle();
  await beat(tester, 1500);
  expect(find.byKey(const Key('home_note_line_flat_db_press')), findsOneWidget);

  // In the workout, the note is read at the moment it matters.
  await tap(find.byKey(const Key('home_start_button')), 1500);
  expect(find.byKey(const Key('note_line_flat_db_press')), findsOneWidget);
  expect(find.text('Seat on 4, grip a bit wider.'), findsOneWidget);

  // A new note on this exercise, without leaving the workout.
  await tap(find.byKey(const Key('note_current_flat_db_press')), 1200);
  await type('Drop 2.5 next time.');
  await tap(find.byKey(const Key('note_send')), 1500);
  // Close the sheet: the card shows the newest note.
  await tester.tapAt(const Offset(20, 80));
  await tester.pumpAndSettle();
  await beat(tester, 1500);
  expect(find.text('Drop 2.5 next time.'), findsOneWidget);

  // Finish the workout (one set is enough): the note can still be written
  // from home, under "Done today".
  await tap(find.byKey(const Key('log_set_button')), 1200);
  await tap(find.byKey(const Key('workout_finish_menu')), 1200);
  await tap(find.byKey(const Key('finish_confirm')), 1500);
  expect(find.byKey(const Key('done_today')), findsOneWidget);
  await tap(find.byKey(const Key('done_today_flat_db_press')), 1200);
  await type('Felt heavy today.');
  await tap(find.byKey(const Key('note_send')), 1500);
  await tester.tapAt(const Offset(20, 80));
  await tester.pumpAndSettle();
  await beat(tester, 1500);
  expect(find.text('Felt heavy today.'), findsOneWidget);
}
