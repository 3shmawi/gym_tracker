import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/notes/domain/entities/note.dart';
import 'package:gym_tracker/features/notes/presentation/notes_view.dart';
import 'package:gym_tracker/features/workout/data/datasources/plan_templates.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';

import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';

final DateTime _now = DateTime(2026, 12, 2, 19);

Note note(String id, String body, {required DateTime at, String? exerciseId}) =>
    Note(
      id: id,
      body: body,
      exerciseId: exerciseId,
      createdAt: at.toUtc(),
      updatedAt: at.toUtc(),
    );

final List<Exercise> _exercises = [
  for (final e in PlanTemplates.fiveDaySplit.days.first.exercises) e,
];
final Map<String, LocalizedName> _names = {
  for (final e in _exercises) e.id: e.name,
};
final Exercise _bench = _exercises.first;

final List<Note> _thread = [
  note('a', 'Slept badly, kept it light.', at: DateTime(2026, 11, 27, 18)),
  note(
    'b',
    'Seat on 4, grip a bit wider.',
    at: DateTime(2026, 12, 1, 18, 5),
    exerciseId: _bench.id,
  ),
  note('c', 'Gym was full, did legs first.', at: DateTime(2026, 12, 2, 18)),
];

class Calls {
  final sent = <(String, String?)>[];
  final edited = <(String, String, String?)>[];
  final deleted = <String>[];
  final copied = <String>[];
  final opened = <String>[];
  int retried = 0;
  bool saveResult = true;
}

Widget view(
  AsyncValue<List<Note>> state, {
  Calls? calls,
  String? locked,
  bool autofocus = false,
}) {
  final c = calls ?? Calls();
  return NotesView(
    title: 'Notes',
    state: state,
    names: _names,
    exercises: _exercises,
    lockedExerciseId: locked,
    autofocus: autofocus,
    now: () => _now,
    onRetry: () => c.retried++,
    onSend: (text, ex) async {
      c.sent.add((text, ex));
      return c.saveResult;
    },
    onEdit: (n, text, ex) async {
      c.edited.add((n.id, text, ex));
      return c.saveResult;
    },
    onDelete: (n) async {
      c.deleted.add(n.id);
      return true;
    },
    onCopy: (n) => c.copied.add(n.id),
    onOpenExercise: c.opened.add,
  );
}

void main() {
  group('NotesView', () {
    testWidgets('empty: says what notes are for, the composer is ready', (
      tester,
    ) async {
      await tester.pumpApp(view(const AsyncData([])));
      expect(find.byType(EmptyView), findsOneWidget);
      expect(find.byKey(const Key('note_field')), findsOneWidget);
    });

    testWidgets('the thread: day headers, newest at the bottom, a chip', (
      tester,
    ) async {
      await tester.pumpApp(view(AsyncData(_thread)));
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Yesterday'), findsOneWidget);
      expect(find.text('Fri, Nov 27'), findsOneWidget);
      final newest = tester.getRect(find.text('Gym was full, did legs first.'));
      final older = tester.getRect(find.text('Seat on 4, grip a bit wider.'));
      expect(newest.top, greaterThan(older.top));
      expect(find.text(_bench.name.en), findsOneWidget);
    });

    testWidgets('the chip opens the exercise', (tester) async {
      final calls = Calls();
      await tester.pumpApp(view(AsyncData(_thread), calls: calls));
      await tester.tap(find.text(_bench.name.en));
      expect(calls.opened, [_bench.id]);
    });

    testWidgets('send: the text goes out and the field clears', (tester) async {
      final calls = Calls();
      await tester.pumpApp(view(const AsyncData([]), calls: calls));
      await tester.enterText(find.byKey(const Key('note_field')), 'Seat on 4');
      await tester.pump();
      await tester.tap(find.byKey(const Key('note_send')));
      await tester.pumpAndSettle();
      expect(calls.sent, [('Seat on 4', null)]);
      expect(find.text('Seat on 4'), findsNothing);
    });

    testWidgets('a failed save keeps the text', (tester) async {
      final calls = Calls()..saveResult = false;
      await tester.pumpApp(view(const AsyncData([]), calls: calls));
      await tester.enterText(find.byKey(const Key('note_field')), 'Keep me');
      await tester.pump();
      await tester.tap(find.byKey(const Key('note_send')));
      await tester.pumpAndSettle();
      expect(find.text('Keep me'), findsOneWidget);
    });

    testWidgets('empty or too long: send does nothing; the counter warns', (
      tester,
    ) async {
      final calls = Calls();
      await tester.pumpApp(view(const AsyncData([]), calls: calls));
      await tester.enterText(find.byKey(const Key('note_field')), '   ');
      await tester.pump();
      await tester.tap(find.byKey(const Key('note_send')));
      await tester.enterText(find.byKey(const Key('note_field')), 'x' * 1001);
      await tester.pump();
      expect(find.text('1001/1000'), findsOneWidget);
      await tester.tap(find.byKey(const Key('note_send')));
      await tester.pumpAndSettle();
      expect(calls.sent, isEmpty);
    });

    testWidgets('link an exercise, then remove the link', (tester) async {
      final calls = Calls();
      await tester.pumpApp(view(const AsyncData([]), calls: calls));
      await tester.tap(find.byKey(const Key('note_link_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('note_link_${_bench.id}')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('note_linked_chip')), findsOneWidget);
      await tester.enterText(find.byKey(const Key('note_field')), 'Seat on 4');
      await tester.pump();
      await tester.tap(find.byKey(const Key('note_send')));
      await tester.pumpAndSettle();
      expect(calls.sent, [('Seat on 4', _bench.id)]);
      // After sending, the next note starts unlinked.
      expect(find.byKey(const Key('note_linked_chip')), findsNothing);
    });

    testWidgets("one exercise's thread: linked, no link button", (
      tester,
    ) async {
      final calls = Calls();
      await tester.pumpApp(
        view(const AsyncData([]), calls: calls, locked: _bench.id),
      );
      expect(find.byKey(const Key('note_link_button')), findsNothing);
      await tester.enterText(find.byKey(const Key('note_field')), 'Grip wider');
      await tester.pump();
      await tester.tap(find.byKey(const Key('note_send')));
      await tester.pumpAndSettle();
      expect(calls.sent, [('Grip wider', _bench.id)]);
    });

    testWidgets('long press: copy, edit (then save), delete (asks first)', (
      tester,
    ) async {
      final calls = Calls();
      await tester.pumpApp(view(AsyncData(_thread), calls: calls));

      await tester.longPress(find.text('Gym was full, did legs first.'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('note_action_copy')));
      await tester.pumpAndSettle();
      expect(calls.copied, ['c']);

      await tester.longPress(find.text('Gym was full, did legs first.'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('note_action_edit')));
      await tester.pumpAndSettle();
      expect(find.text('Editing note'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('note_field')),
        'Gym was full, legs first.',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('note_send')));
      await tester.pumpAndSettle();
      expect(calls.edited, [('c', 'Gym was full, legs first.', null)]);
      expect(find.text('Editing note'), findsNothing);

      await tester.longPress(find.text('Slept badly, kept it light.'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('note_action_delete')));
      await tester.pumpAndSettle();
      expect(calls.deleted, isEmpty, reason: 'asks first');
      await tester.tap(find.byKey(const Key('plan_delete_confirm')));
      await tester.pumpAndSettle();
      expect(calls.deleted, ['a']);
    });

    testWidgets('editing can be cancelled', (tester) async {
      await tester.pumpApp(view(AsyncData(_thread)));
      await tester.longPress(find.text('Gym was full, did legs first.'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('note_action_edit')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('note_cancel_edit')));
      await tester.pump();
      expect(find.text('Editing note'), findsNothing);
      final field = tester.widget<TextField>(
        find.byKey(const Key('note_field')),
      );
      expect(field.controller!.text, isEmpty);
    });

    testWidgets('hostile text is shown as plain text', (tester) async {
      await tester.pumpApp(
        view(
          AsyncData([
            note('x', '<script>alert(1)</script>', at: _now),
            note('y', "'; DROP TABLE notes; --", at: _now),
          ]),
        ),
      );
      expect(find.text('<script>alert(1)</script>'), findsOneWidget);
      expect(find.text("'; DROP TABLE notes; --"), findsOneWidget);
    });

    testWidgets('loading', (tester) async {
      await tester.pumpApp(view(const AsyncLoading()));
      expect(find.byType(LoadingView), findsOneWidget);
      expect(find.byKey(const Key('note_field')), findsNothing);
    });

    testWidgets('unavailable: says so with retry, no composer', (tester) async {
      final calls = Calls();
      await tester.pumpApp(
        view(
          const AsyncError(
            NotesFailure(NotesProblem.unavailable),
            StackTrace.empty,
          ),
          calls: calls,
        ),
      );
      expect(
        find.text(
          "Notes aren't available right now. They'll be back when you reopen "
          'the app.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('note_field')), findsNothing);
      await tester.tap(find.text('Try again'));
      expect(calls.retried, 1);
    });

    testWidgets('a note reads as one sentence with a long-press hint', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpApp(view(AsyncData(_thread)));
      expect(
        find.bySemanticsLabel(RegExp('^Note at .*: Gym was full')),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('Arabic: the thread and composer work right to left', (
      tester,
    ) async {
      await tester.pumpApp(
        view(AsyncData(_thread)),
        locale: const Locale('ar'),
      );
      expect(find.text('النهارده'), findsOneWidget);
      expect(find.text('امبارح'), findsOneWidget);
    });
  });

  screensUiTests({
    'notes_empty': () => view(const AsyncData([])),
    'notes_thread': () => view(AsyncData(_thread)),
    'notes_unavailable': () => view(
      const AsyncError(
        NotesFailure(NotesProblem.unavailable),
        StackTrace.empty,
      ),
    ),
  });
}
