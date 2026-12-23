import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/notes/domain/entities/note.dart';
import 'package:gym_tracker/features/workout/data/datasources/plan_templates.dart';
import 'package:gym_tracker/features/workout/domain/entities/exercise_history.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/domain/usecases/get_exercise_history.dart';
import 'package:gym_tracker/features/workout/presentation/exercise_history_view.dart';

import '../../../helpers/cardio_samples.dart';
import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';
import 'progress_samples.dart';

/// Abs is on days 1 and 4 (the other exercises of those days differ).
ExerciseHistory _absHistory() =>
    const GetExerciseHistory()(PlanTemplates.fiveDaySplit, [
      WorkoutSession(
        dayId: 'day-1',
        finishedAt: DateTime(2026, 10, 27, 18),
        sets: const [LoggedSet(exerciseId: 'abs', weight: 10, reps: 15)],
      ),
    ], 'abs')!;

Widget view(
  AsyncValue<ExerciseHistory?> state, {
  VoidCallback? onRetry,
  VoidCallback? onHowTo,
  List<Note>? notes,
  VoidCallback? onAddNote,
  VoidCallback? onSeeAllNotes,
}) => ExerciseHistoryView(
  state: state,
  onRetry: onRetry ?? () {},
  now: () => progressNow,
  onHowTo: onHowTo,
  notes: notes,
  onAddNote: onAddNote,
  onSeeAllNotes: onSeeAllNotes,
);

List<Note> _notes() => [
  Note(
    id: 'n2',
    body: 'Last set too heavy: drop 2.5 next time.',
    exerciseId: 'wide_lat_pulldown',
    createdAt: progressNow,
    updatedAt: progressNow,
  ),
  Note(
    id: 'n1',
    body: 'Seat on 4, grip a bit wider.',
    exerciseId: 'wide_lat_pulldown',
    createdAt: progressNow.subtract(const Duration(days: 7)),
    updatedAt: progressNow.subtract(const Duration(days: 7)),
  ),
];

Finder plain(String text) => find.byWidgetPredicate(
  (w) => w is Text && w.data?.replaceAll(RegExp('[\u2066\u2069]'), '') == text,
);

void main() {
  group('ExerciseHistoryView', () {
    testWidgets('cardio: results and "Done", no kg and no change', (
      tester,
    ) async {
      await tester.pumpApp(
        view(
          AsyncData(
            const GetExerciseHistory()(
              cardioPlan,
              cardioSessions,
              'outdoor_run',
            ),
          ),
        ),
      );
      Finder words(String text) => find.byWidgetPredicate(
        (w) =>
            w is Text &&
            w.data?.replaceAll(RegExp('[\u2066-\u2069]'), '') == text,
      );
      expect(words('5 km · 29:40, 10 km · 1:05:30'), findsOneWidget);
      expect(words('Done'), findsOneWidget);
      expect(find.textContaining('kg'), findsNothing);
      expect(find.textContaining('↑'), findsNothing);
      expect(find.textContaining('0×1'), findsNothing);
    });

    testWidgets('summary: since the first time, first → latest, best', (
      tester,
    ) async {
      await tester.pumpApp(
        view(AsyncData(exerciseHistory('wide_lat_pulldown'))),
      );
      expect(find.text('Wide Lat Pulldown'), findsOneWidget);
      expect(find.text('سحب عالي واسع'), findsOneWidget);
      expect(find.text('Since Tue, Oct 13'), findsOneWidget);
      expect(plain('45 kg → 52.5 kg'), findsOneWidget);
      expect(plain('↑ +7.5'), findsOneWidget);
      expect(plain('Best: 52.5×12 · 4 workouts'), findsOneWidget);
    });

    testWidgets('shows the workout it belongs to, a repeated day once', (
      tester,
    ) async {
      await tester.pumpApp(view(AsyncData(_absHistory())));
      expect(find.text('Chest & Back · Days 1, 4'), findsOneWidget);
    });

    testWidgets('the workout it belongs to, in Arabic', (tester) async {
      await tester.pumpApp(
        view(AsyncData(_absHistory())),
        locale: const Locale('ar'),
      );
      // Arabic comma, so the day numbers read in order right to left.
      expect(find.text('بنش وضهر · الأيام 1، 4'), findsOneWidget);
    });

    testWidgets('every time, newest first, with the change (design 3.3b)', (
      tester,
    ) async {
      await tester.pumpApp(
        view(AsyncData(exerciseHistory('wide_lat_pulldown'))),
      );
      expect(find.text('History'), findsOneWidget);
      expect(find.text('Today'), findsOneWidget);
      expect(plain('52.5×12 · 52.5×12 · 52.5×12'), findsOneWidget);
      expect(find.text('Tue, Oct 27'), findsOneWidget);
      expect(plain('↑ +2.5'), findsNWidgets(3));
    });

    testWidgets('a lighter time shows ↓ and a same one "Same"', (tester) async {
      await tester.pumpApp(view(AsyncData(exerciseHistory('close_grip_row'))));
      expect(plain('↓ −2.5'), findsOneWidget);
      expect(find.text('Same'), findsNWidgets(2)); // summary + Oct 20
    });

    testWidgets('never done: what it is, how to do it, history later', (
      tester,
    ) async {
      final h = const GetExerciseHistory()(
        PlanTemplates.fiveDaySplit,
        const [],
        'pec_deck',
      );
      var opened = 0;
      await tester.pumpApp(view(AsyncData(h), onHowTo: () => opened++));
      expect(find.byType(EmptyView), findsNothing);
      expect(find.text('Pec Deck'), findsOneWidget);
      expect(find.byKey(const Key('exercise_about')), findsOneWidget);
      expect(find.byKey(const Key('history_empty')), findsOneWidget);
      final e = h!.exercise;
      expect(find.textContaining('Rest ${e.restSeconds} s'), findsOneWidget);
      await tester.tap(find.byKey(const Key('exercise_how_to')));
      expect(opened, 1);
    });

    testWidgets('no guide (custom exercise): no how-to button', (tester) async {
      await tester.pumpApp(
        view(AsyncData(exerciseHistory('wide_lat_pulldown'))),
      );
      expect(find.byKey(const Key('exercise_how_to')), findsNothing);
    });

    testWidgets('done before: the how-to stays on top of the history', (
      tester,
    ) async {
      var opened = 0;
      await tester.pumpApp(
        view(
          AsyncData(exerciseHistory('wide_lat_pulldown')),
          onHowTo: () => opened++,
        ),
      );
      await tester.tap(find.byKey(const Key('exercise_how_to')));
      expect(opened, 1);
    });

    testWidgets('notes flag off: no notes card', (tester) async {
      await tester.pumpApp(
        view(AsyncData(exerciseHistory('wide_lat_pulldown'))),
      );
      expect(find.byKey(const Key('exercise_notes_card')), findsNothing);
    });

    testWidgets('notes card: newest first, add and see all', (tester) async {
      var added = 0;
      var all = 0;
      await tester.pumpApp(
        view(
          AsyncData(exerciseHistory('wide_lat_pulldown')),
          notes: _notes(),
          onAddNote: () => added++,
          onSeeAllNotes: () => all++,
        ),
      );
      final newest = tester.getRect(
        find.text('Last set too heavy: drop 2.5 next time.'),
      );
      final older = tester.getRect(find.text('Seat on 4, grip a bit wider.'));
      expect(newest.top, lessThan(older.top));
      await tester.tap(find.byKey(const Key('exercise_notes_add')));
      await tester.tap(find.byKey(const Key('exercise_notes_see_all')));
      expect((added, all), (1, 1));
    });

    testWidgets('no notes yet: says what helps, can add one', (tester) async {
      await tester.pumpApp(
        view(
          AsyncData(exerciseHistory('wide_lat_pulldown')),
          notes: const [],
          onAddNote: () {},
          onSeeAllNotes: () {},
        ),
      );
      expect(
        find.textContaining('No notes on this exercise yet'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('exercise_notes_see_all')), findsNothing);
      expect(find.byKey(const Key('exercise_notes_add')), findsOneWidget);
    });

    testWidgets('not in the plan (old or crafted link): empty state', (
      tester,
    ) async {
      await tester.pumpApp(view(const AsyncData(null)));
      expect(find.text("This exercise isn't in your plan."), findsOneWidget);
    });

    testWidgets('error: retry', (tester) async {
      var retried = 0;
      await tester.pumpApp(
        view(
          const AsyncError(NetworkFailure(), StackTrace.empty),
          onRetry: () => retried++,
        ),
      );
      await tester.tap(find.text('Try again'));
      expect(retried, 1);
    });

    testWidgets('Arabic dates keep Western digits', (tester) async {
      await tester.pumpApp(
        view(AsyncData(exerciseHistory('wide_lat_pulldown'))),
        locale: const Locale('ar'),
      );
      expect(find.text('النهارده'), findsOneWidget);
      expect(find.textContaining('27'), findsWidgets);
      expect(find.textContaining('٢٧'), findsNothing);
    });
  });

  screensUiTests({
    'exercise_history_cardio': () => view(
      AsyncData(
        const GetExerciseHistory()(cardioPlan, cardioSessions, 'outdoor_run'),
      ),
    ),
    'exercise_history': () =>
        view(AsyncData(exerciseHistory('wide_lat_pulldown')), onHowTo: () {}),
    'exercise_history_never_done': () => view(
      AsyncData(
        const GetExerciseHistory()(
          PlanTemplates.fiveDaySplit,
          const [],
          'pec_deck',
        ),
      ),
      onHowTo: () {},
    ),
    'exercise_history_not_in_plan': () => view(const AsyncData(null)),
  });
}
