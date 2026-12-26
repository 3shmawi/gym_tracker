import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/notes/domain/entities/note.dart';
import 'package:gym_tracker/features/workout/data/datasources/plan_templates.dart';
import 'package:gym_tracker/features/workout/domain/entities/exercise_history.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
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
  bool showEstimate = false,
}) => ExerciseHistoryView(
  state: state,
  onRetry: onRetry ?? () {},
  now: () => progressNow,
  onHowTo: onHowTo,
  notes: notes,
  onAddNote: onAddNote,
  onSeeAllNotes: onSeeAllNotes,
  showEstimate: showEstimate,
);

/// One lat pulldown workout: [warmups] warm-ups, then one set.
WorkoutSession _pulldown(
  DateTime date,
  double weight,
  int reps, {
  int warmups = 0,
  int? rir,
}) => WorkoutSession(
  dayId: legacyDayId(0),
  finishedAt: date,
  sets: [
    for (var i = 0; i < warmups; i++)
      const LoggedSet(
        exerciseId: 'wide_lat_pulldown',
        weight: 20,
        reps: 10,
        warmup: true,
      ),
    LoggedSet(
      exerciseId: 'wide_lat_pulldown',
      weight: weight,
      reps: reps,
      rir: rir,
    ),
  ],
);

ExerciseHistory _pulldownHistory(List<WorkoutSession> sessions) =>
    const GetExerciseHistory()(
      PlanTemplates.fiveDaySplit,
      sessions,
      'wide_lat_pulldown',
    )!;

/// Five weeks with warm-ups and reps left; Oct 20 has no answer. The
/// estimate goes from 53.3 to 63.3 kg.
ExerciseHistory _estimateHistory() => _pulldownHistory([
  _pulldown(DateTime(2026, 10, 6, 19), 40, 10, rir: 3),
  _pulldown(DateTime(2026, 10, 13, 19), 45, 8, warmups: 1, rir: 2),
  _pulldown(DateTime(2026, 10, 20, 19), 47.5, 8, warmups: 2),
  _pulldown(DateTime(2026, 10, 27, 19), 50, 6, warmups: 1, rir: 5),
  _pulldown(progressNow, 50, 8, warmups: 2, rir: 1),
]);

ExerciseHistory _onePointHistory() =>
    _pulldownHistory([_pulldown(progressNow, 100, 5, warmups: 1, rir: 2)]);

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

/// Without the isolates and the no-break marks of the cardio formats.
String? _plainCardio(String? text) => text
    ?.replaceAll(RegExp('[\u2060\u2066-\u2069]'), '')
    .replaceAll('\u00a0', ' ');

void main() {
  group('ExerciseHistoryView', () {
    testWidgets('cardio: each round with its pace, "Done", no kg', (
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
        (w) => w is Text && _plainCardio(w.data) == text,
      );
      expect(
        words('5 km · 29:40 · 5:56 /km\n10 km · 1:05:30 · 6:33 /km'),
        findsOneWidget,
      );
      expect(words('Done'), findsOneWidget);
      expect(find.textContaining('kg'), findsNothing);
      expect(find.textContaining('↑'), findsNothing);
      expect(find.textContaining('0×1'), findsNothing);
    });

    ExerciseHistory runs([List<WorkoutSession>? sessions]) =>
        const GetExerciseHistory()(
          cardioPlan,
          sessions ?? runSessions,
          'outdoor_run',
        )!;
    Finder words(String text) => find.byWidgetPredicate(
      (w) => w is Text && _plainCardio(w.data) == text,
    );

    testWidgets('cardio: pace, change badges and the summary', (tester) async {
      await tester.pumpApp(view(AsyncData(runs())));
      expect(words('5 km · 29:40 · 5:56 /km'), findsOneWidget);
      expect(words('0:30 faster'), findsOneWidget);
      expect(words('0:50 faster'), findsOneWidget);
      expect(words('Since Tue, Oct 13'), findsOneWidget);
      expect(words('5 km · 31:00 → 5 km · 29:40'), findsOneWidget);
      expect(words('1:20 faster'), findsOneWidget);
      expect(words('Best round: 5 km · 29:40 · 3 workouts'), findsOneWidget);
      final handle = tester.ensureSemantics();
      expect(
        find.bySemanticsLabel(
          RegExp('5 minutes 56 seconds per kilometre[^]*30 seconds faster'),
        ),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('cardio in Arabic: pace and "faster"', (tester) async {
      await tester.pumpApp(view(AsyncData(runs())), locale: const Locale('ar'));
      expect(words('5 كم · 29:40 · 5:56 /كم'), findsOneWidget);
      expect(words('أسرع بـ 0:30'), findsOneWidget);
    });

    testWidgets('cardio: distance and time changes, with their tones', (
      tester,
    ) async {
      WorkoutSession on(int day, LoggedSet set) => WorkoutSession(
        dayId: 'cardio-day',
        finishedAt: DateTime(2026, 10, day),
        sets: [set],
      );
      await tester.pumpApp(
        view(
          AsyncData(
            runs([
              on(1, cardioSet('outdoor_run', meters: 5000)),
              on(2, cardioSet('outdoor_run', meters: 6000)),
              on(3, cardioSet('outdoor_run', meters: 5500)),
            ]),
          ),
        ),
      );
      expect(words('↑ +1 km'), findsOneWidget);
      expect(words('↓ −0.5 km'), findsOneWidget);
      await tester.pumpApp(
        view(
          AsyncData(
            runs([
              on(1, cardioSet('outdoor_run', secs: 600)),
              on(2, cardioSet('outdoor_run', secs: 900)),
              on(3, cardioSet('outdoor_run', secs: 900)),
            ]),
          ),
        ),
      );
      expect(words('↑ +5:00'), findsNWidgets(2)); // summary + Oct 2
      expect(words('Same'), findsOneWidget);
    });

    testWidgets('cardio with only bare sets: "Done", no summary', (
      tester,
    ) async {
      await tester.pumpApp(
        view(AsyncData(runs(cardioSessions.take(1).toList()))),
      );
      expect(words('Done'), findsOneWidget);
      expect(find.byKey(const Key('progress_summary')), findsNothing);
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

  group('estimated best single and reps left', () {
    Finder inCard(String text) => find.descendant(
      of: find.byKey(const Key('estimate_card')),
      matching: find.text(text),
    );
    String latestText(WidgetTester tester) => tester
        .widget<Text>(find.byKey(const Key('estimate_latest')))
        .textSpan!
        .toPlainText();
    Future<void> pumpEstimate(
      WidgetTester tester,
      ExerciseHistory history, {
      Locale locale = const Locale('en'),
    }) => tester.pumpApp(
      view(AsyncData(history), showEstimate: true),
      locale: locale,
    );
    ExerciseHistory fromTo(double first, double latest) => _pulldownHistory([
      _pulldown(DateTime(2026, 10, 6, 19), first, 1),
      _pulldown(progressNow, latest, 1),
    ]);

    testWidgets('the number, the change, the chart and the formula', (
      tester,
    ) async {
      await pumpEstimate(tester, _estimateHistory());
      expect(latestText(tester), '63.3 kg');
      expect(inCard('Up 10 kg'), findsOneWidget);
      expect(inCard('Estimated best single, last 3 months'), findsOneWidget);
      expect(find.byKey(const Key('estimate_chart')), findsOneWidget);
      expect(find.textContaining('100 kg × 5 gives 116.7 kg'), findsOneWidget);
      final handle = tester.ensureSemantics();
      expect(
        find.bySemanticsLabel(
          'Estimated best single, from 53.3 to 63.3 kg in 3 months',
        ),
        findsOneWidget,
      );
      expect(
        tester.getSemantics(find.text("How it's worked out")),
        isSemantics(isHeader: true),
      );
      handle.dispose();
    });

    testWidgets('above the history, below the summary', (tester) async {
      await pumpEstimate(tester, _estimateHistory());
      double top(Finder f) => tester.getTopLeft(f).dy;
      final card = top(find.byKey(const Key('estimate_card')));
      expect(top(find.byKey(const Key('progress_summary'))), lessThan(card));
      expect(card, lessThan(top(find.byKey(const Key('estimate_how')))));
    });

    testWidgets('down, and no change when it shows the same', (tester) async {
      await pumpEstimate(tester, fromTo(102.5, 100));
      expect(inCard('Down 2.5 kg'), findsOneWidget);
      await pumpEstimate(tester, fromTo(100, 100.04));
      expect(inCard('No change'), findsOneWidget);
    });

    testWidgets('one workout: no change, its own chart sentence', (
      tester,
    ) async {
      await pumpEstimate(tester, _onePointHistory());
      expect(latestText(tester), '116.7 kg');
      expect(find.byKey(const Key('estimate_change')), findsNothing);
      final handle = tester.ensureSemantics();
      expect(
        find.bySemanticsLabel(
          'Estimated best single, 116.7 kg, in the last 3 months',
        ),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('nothing to estimate: no cards', (tester) async {
      await pumpEstimate(
        tester,
        _pulldownHistory([_pulldown(progressNow, 40, 12)]),
      );
      expect(find.byKey(const Key('estimate_card')), findsNothing);
      expect(find.byKey(const Key('estimate_how')), findsNothing);
    });

    testWidgets('flag off: no cards, the rows still say it all', (
      tester,
    ) async {
      await tester.pumpApp(view(AsyncData(_onePointHistory())));
      expect(find.byKey(const Key('estimate_card')), findsNothing);
      expect(find.byKey(const Key('estimate_how')), findsNothing);
      expect(find.text('Today, 1 warm-up set'), findsOneWidget);
      expect(find.text('2 left'), findsOneWidget);
    });

    testWidgets('rows: warm-ups, reps left, "Not logged"', (tester) async {
      tester.view.physicalSize = const Size(1125, 6000);
      await tester.pumpApp(view(AsyncData(_estimateHistory())));
      tester.view.physicalSize = const Size(1125, 6000);
      await tester.pump();
      expect(find.text('Today, 2 warm-up sets'), findsOneWidget);
      expect(find.text('Tue, Oct 27, 1 warm-up set'), findsOneWidget);
      expect(find.text('Tue, Oct 6'), findsOneWidget);
      expect(find.text('1 left'), findsOneWidget);
      expect(find.text('5+ left'), findsOneWidget);
      expect(find.text('Not logged'), findsOneWidget);
      final handle = tester.ensureSemantics();
      expect(find.bySemanticsLabel(RegExp('1 rep left')), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('5 or more reps left')),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('no answers at all: nothing about reps left', (tester) async {
      await tester.pumpApp(
        view(AsyncData(exerciseHistory('wide_lat_pulldown'))),
      );
      expect(find.text('Not logged'), findsNothing);
      expect(find.textContaining('left'), findsNothing);
      expect(find.textContaining('warm-up'), findsNothing);
    });

    testWidgets('Arabic', (tester) async {
      tester.view.physicalSize = const Size(1125, 6000);
      await pumpEstimate(
        tester,
        _estimateHistory(),
        locale: const Locale('ar'),
      );
      tester.view.physicalSize = const Size(1125, 6000);
      await tester.pump();
      expect(latestText(tester), '63.3 كجم');
      expect(inCard('زاد 10 كجم'), findsOneWidget);
      expect(find.text('بتتحسب إزاي'), findsOneWidget);
      expect(find.text('النهارده، مجموعتين تسخين'), findsOneWidget);
      expect(find.text('فاضل 1'), findsOneWidget);
      expect(find.text('مش متسجل'), findsOneWidget);
    });

    testWidgets('large text on a small phone: nothing overflows', (
      tester,
    ) async {
      for (final locale in const [Locale('en'), Locale('ar')]) {
        await tester.pumpVariant(
          view(AsyncData(_estimateHistory()), showEstimate: true),
          UiVariant(device: 'small', locale: locale, textScale: 1.3),
        );
        await tester.drag(
          find.byKey(const Key('history_list')),
          const Offset(0, -450),
        );
        await tester.pumpAndSettle();
        for (var i = 0; i < 4; i++) {
          await tester.drag(
            find.byKey(const Key('history_list')),
            const Offset(0, -450),
          );
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
    });
  });

  screensUiTests({
    'exercise_history_estimate': () =>
        view(AsyncData(_estimateHistory()), showEstimate: true),
    'exercise_history_estimate_one': () =>
        view(AsyncData(_onePointHistory()), showEstimate: true),
    'exercise_history_cardio': () => view(
      AsyncData(
        // Three runs, then a workout with only a bare set.
        const GetExerciseHistory()(cardioPlan, [
          ...runSessions,
          WorkoutSession(
            dayId: 'cardio-day',
            finishedAt: DateTime(2026, 11, 3, 19),
            sets: cardioSessions.first.sets,
          ),
        ], 'outdoor_run'),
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
