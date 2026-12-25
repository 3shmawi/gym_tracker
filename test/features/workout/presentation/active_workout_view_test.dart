import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_theme.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/workout/data/datasources/plan_templates.dart';
import 'package:gym_tracker/features/workout/domain/entities/chosen_day.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_draft.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/domain/usecases/get_next_workout.dart';
import 'package:gym_tracker/features/workout/domain/usecases/summarize_workout.dart';
import 'package:gym_tracker/features/workout/domain/usecases/workout_flow.dart';
import 'package:gym_tracker/features/workout/presentation/active_workout_controller.dart';
import 'package:gym_tracker/features/workout/presentation/active_workout_view.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/cardio_value_sheet.dart';
import 'package:gym_tracker/l10n/l10n.dart';

import '../../../helpers/cardio_samples.dart';
import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';
import 'coach_samples.dart';
import 'plan_samples.dart' show SheetHost;

final _now = DateTime(2026, 11, 2, 18, 30);

/// Last time: Wide Lat Pulldown 50×12 ×3, Flat DB Press 22.5×12, 12, 11.
final _history = [
  WorkoutSession(
    dayId: legacyDayId(4),
    finishedAt: DateTime(2026, 10, 30),
    sets: [
      for (final r in [12, 12, 11])
        LoggedSet(exerciseId: 'flat_db_press', weight: 22.5, reps: r),
      for (var i = 0; i < 3; i++)
        const LoggedSet(exerciseId: 'wide_lat_pulldown', weight: 50, reps: 12),
    ],
  ),
];

/// Builds the screen state like the controller does.
ActiveWorkout workout(
  int day,
  List<LoggedSet> sets, {
  DateTime? restEndsAt,
  WorkoutPlan plan = PlanTemplates.fiveDaySplit,
}) {
  final next = const GetNextWorkout()(
    plan,
    _history,
    now: _now,
    chosenDay: ChosenDay(legacyDayId(day)),
    workspace: null,
  );
  final draft = WorkoutDraft(
    dayId: legacyDayId(day),
    startedAt: _now.subtract(const Duration(minutes: 17)),
    sets: sets,
    restEndsAt: restEndsAt,
  );
  return ActiveWorkout(
    day: next.day,
    dayIndex: day,
    totalDays: next.totalDays,
    draft: draft,
    previews: next.exercises,
    cursor: const WorkoutFlow().next(
      next.day,
      sets,
      {for (final p in next.exercises) p.exercise.id: p.lastSets},
      suggestions: {
        for (final p in next.exercises) p.exercise.id: p.suggestion,
      },
    ),
    summary: const SummarizeWorkout()(
      sets,
      _history,
      startedAt: draft.startedAt,
      now: _now,
    ),
  );
}

LoggedSet s(String id, double w, int r) =>
    LoggedSet(exerciseId: id, weight: w, reps: r);

final List<LoggedSet> press3 = [
  for (var i = 0; i < 3; i++) s('flat_db_press', 22.5, 12),
];

/// Set 2 of the pulldown, after set 1 at the suggested 52.5.
ActiveWorkout logging() =>
    workout(0, [...press3, s('wide_lat_pulldown', 52.5, 12)]);

ActiveWorkout resting() => workout(0, [
  ...press3,
  s('wide_lat_pulldown', 52.5, 12),
  s('wide_lat_pulldown', 52.5, 11),
], restEndsAt: _now.add(const Duration(seconds: 72)));

/// Day 2, first superset, set 1 of the curl (A), straight to kickback (B).
ActiveWorkout superset() => workout(1, [
  for (final id in [
    'db_shoulder_press',
    'db_front_raise',
    'reverse_pec_deck',
    'db_shrug',
  ])
    for (var i = 0; i < 3; i++) s(id, 10, 12),
]);

ActiveWorkout allDone() {
  final day = PlanTemplates.fiveDaySplit.days[0];
  return workout(0, [
    for (final (i, _) in const WorkoutFlow().order(day))
      s(day.exercises[i].id, i == 1 ? 52.5 : 20, day.exercises[i].targetReps),
  ]);
}

/// Set 1 of the pulldown, with a coach's note and target.
ActiveWorkout coachLogging(String note) =>
    workout(0, press3, plan: coachedPlan(note: note));

/// The superset, both partners with the coach's note.
ActiveWorkout coachSuperset(String note) => workout(1, [
  for (final id in [
    'db_shoulder_press',
    'db_front_raise',
    'reverse_pec_deck',
    'db_shrug',
  ])
    for (var i = 0; i < 3; i++) s(id, 10, 12),
], plan: coachedPlan(note: note));

/// The cardio day at exercise [at], like the controller builds it.
ActiveWorkout cardio({
  int at = 0,
  List<LoggedSet> sets = const [],
  CardioTimer? timer,
  List<WorkoutSession> history = const [],
}) {
  final next = const GetNextWorkout()(
    cardioPlan,
    history,
    now: _now,
    workspace: null,
  );
  final draft = WorkoutDraft(
    dayId: 'cardio-day',
    startedAt: _now.subtract(const Duration(minutes: 17)),
    sets: sets,
    focusId: next.day.exercises[at].id,
    cardioTimer: timer,
  );
  return ActiveWorkout(
    day: next.day,
    dayIndex: 0,
    totalDays: 1,
    draft: draft,
    previews: next.exercises,
    cursor: const WorkoutFlow().next(next.day, sets, {
      for (final p in next.exercises) p.exercise.id: p.lastSets,
    }, focus: draft.focusId),
    summary: const SummarizeWorkout()(
      sets,
      history,
      startedAt: draft.startedAt,
      now: _now,
      units: {for (final e in next.day.exercises) e.id: e.unit},
    ),
  );
}

/// A run logged with time and distance last week.
final _runs = [
  WorkoutSession(
    dayId: 'cardio-day',
    finishedAt: DateTime(2026, 10, 30),
    sets: [cardioSet('outdoor_run', secs: 1780, meters: 5000)],
  ),
];

/// Today's 5 km is quicker than last week's: a record on the finish sheet.
ActiveWorkout cardioRecord() => cardio(
  at: 1,
  history: [
    WorkoutSession(
      dayId: 'cardio-day',
      finishedAt: DateTime(2026, 10, 30),
      sets: [cardioSet('outdoor_run', secs: 1810, meters: 5000)],
    ),
  ],
  sets: [cardioSet('outdoor_run', secs: 1780, meters: 5000)],
);

class Calls {
  final cardioLogs = <(int?, int?)>[];
  final cardioEdits = <(int, int?, int?)>[];
  int timerStarts = 0;
  int timerStops = 0;
  int timerResets = 0;
  final logs = <(double, int)>[];
  final picks = <int>[];
  final edits = <(int, double, int)>[];
  final deletes = <int>[];
  int add15 = 0;
  int endRest = 0;
  int finish = 0;
  int close = 0;
  int retry = 0;
  final howTo = <String>[];
  final notes = <String>[];
  bool notesOn = false;

  ActiveWorkoutActions get actions => ActiveWorkoutActions(
    onLog: (w, r) => logs.add((w, r)),
    onLogCardio: (secs, meters) => cardioLogs.add((secs, meters)),
    onEditCardio: (i, secs, meters) => cardioEdits.add((i, secs, meters)),
    onTimerStart: () => timerStarts++,
    onTimerStop: () => timerStops++,
    onTimerReset: () => timerResets++,
    onPick: picks.add,
    onEditSet: (i, w, r) => edits.add((i, w, r)),
    onDeleteSet: deletes.add,
    onAdd15: () => add15++,
    onEndRest: () => endRest++,
    onFinish: () async => finish++,
    onClose: () => close++,
    onRetry: () => retry++,
    onHowTo: howTo.add,
    onNotes: notesOn ? notes.add : null,
  );
}

/// Scrolls the list until the widget with [key] is on screen (the current
/// exercise's card is tall: the others can be below the fold).
Future<Finder> _show(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key, skipOffstage: false));
  await tester.pumpAndSettle();
  return find.byKey(key);
}

Widget view(
  AsyncValue<ActiveWorkout?> state, {
  Calls? calls,
  DateTime Function()? now,
  Map<String, String> latestNotes = const {},
  bool isCoachSpace = true,
}) => ActiveWorkoutView(
  state: state,
  isCoachSpace: isCoachSpace,
  actions: (calls ?? Calls()).actions,
  now: now ?? () => _now,
  latestNotes: latestNotes,
);

void main() {
  // The notes sheet opens the keyboard over this screen. On the real (glass)
  // scaffold the body shrank behind it and the dock ran off the screen.
  testWidgets('a tall keyboard over the screen does not squeeze it', (
    tester,
  ) async {
    await tester.pumpWidget(
      AppScreenScale(
        builder: (_) => MaterialApp(
          theme: AppTheme.light,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: view(AsyncData(logging())),
        ),
      ),
    );
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(402, 874)
      ..padding = const FakeViewPadding(top: 62, bottom: 34)
      ..viewPadding = const FakeViewPadding(top: 62, bottom: 34);
    addTearDown(tester.view.reset);
    await tester.pump();
    final before = tester.getTopLeft(find.byKey(const Key('log_set_button')));

    tester.view
      ..padding = const FakeViewPadding(top: 62)
      ..viewInsets = const FakeViewPadding(bottom: 530);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(tester.takeException(), isNull);
    // Only the home indicator's space goes; the dock doesn't jump up.
    expect(
      tester.getTopLeft(find.byKey(const Key('log_set_button'))).dy,
      greaterThanOrEqualTo(before.dy),
    );
  });

  group('notes (notes flag)', () {
    testWidgets('off: no note buttons and no note line', (tester) async {
      await tester.pumpApp(view(AsyncData(logging())));
      expect(
        find.byKey(const Key('note_current_wide_lat_pulldown')),
        findsNothing,
      );
      expect(
        find.byKey(const Key('note_line_wide_lat_pulldown')),
        findsNothing,
      );
    });

    testWidgets('on: the exercise being done opens its notes', (tester) async {
      final calls = Calls()..notesOn = true;
      await tester.pumpApp(view(AsyncData(logging()), calls: calls));
      // Above the log panel, which covers the bottom of the list.
      const current = Key('note_current_wide_lat_pulldown');
      await Scrollable.ensureVisible(
        tester.element(find.byKey(current)),
        alignment: 0.2,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(current));
      expect(calls.notes, ['wide_lat_pulldown']);
      // Not on the other lines: no room on a small phone with large text.
      expect(
        find.byKey(const Key('note_flat_db_press'), skipOffstage: false),
        findsNothing,
      );
    });

    testWidgets('the latest note shows under the exercise being done', (
      tester,
    ) async {
      await tester.pumpApp(
        view(
          AsyncData(logging()),
          calls: Calls()..notesOn = true,
          latestNotes: const {'wide_lat_pulldown': 'Seat on 4\ngrip wide'},
        ),
      );
      expect(
        find.byKey(const Key('note_line_wide_lat_pulldown')),
        findsOneWidget,
      );
      // One line: the new line becomes a space.
      expect(find.text('Seat on 4 grip wide'), findsOneWidget);
    });
  });

  group(ActiveWorkoutView, () {
    testWidgets('every exercise has a picture and a "how to" button', (
      tester,
    ) async {
      final calls = Calls();
      final w = logging();
      await tester.pumpApp(view(AsyncData(w), calls: calls));
      // The current exercise: a large picture and the labelled button.
      expect(find.text('Exercise 2 of 7'), findsOneWidget);
      await tester.tap(
        find.byKey(const Key('how_to_current_wide_lat_pulldown')),
      );
      // Another exercise: its own button, named for screen readers.
      final upcoming = w.day.exercises[2];
      await _show(tester, Key('how_to_${upcoming.id}'));
      expect(
        find.bySemanticsLabel('How to do ${upcoming.name.en}'),
        findsOneWidget,
      );
      await tester.tap(await _show(tester, Key('how_to_${upcoming.id}')));
      expect(calls.howTo, ['wide_lat_pulldown', upcoming.id]);
      // Tapping the button does not pick the exercise.
      expect(calls.picks, isEmpty);
    });

    testWidgets('no how-to callback: no how-to buttons', (tester) async {
      final calls = Calls();
      await tester.pumpApp(
        ActiveWorkoutView(
          state: AsyncData(logging()),
          actions: ActiveWorkoutActions(
            onLog: (_, _) {},
            onPick: (_) {},
            onEditSet: (_, _, _) {},
            onDeleteSet: (_) {},
            onAdd15: () {},
            onEndRest: () {},
            onFinish: () async {},
            onClose: () {},
            onRetry: () {},
          ),
          now: () => _now,
        ),
      );
      expect(find.byIcon(Icons.play_circle_outline), findsNothing);
      expect(calls.howTo, isEmpty);
    });

    testWidgets('one tap logs the prefilled set', (tester) async {
      final calls = Calls();
      await tester.pumpApp(view(AsyncData(logging()), calls: calls));
      expect(find.text('Wide Lat Pulldown'), findsOneWidget);
      expect(find.text('Set 2 of 3'), findsOneWidget);
      await tester.tap(find.byKey(const Key('log_set_button')));
      expect(calls.logs, [(52.5, 12)]);
    });

    testWidgets('tap an upcoming exercise to do it now', (tester) async {
      final calls = Calls();
      final w = logging();
      await tester.pumpApp(view(AsyncData(w), calls: calls));
      expect(find.text('Tap any exercise to do it now'), findsOneWidget);
      final upcoming = w.day.exercises[2].id;
      await tester.tap(await _show(tester, Key('exercise_line_$upcoming')));
      expect(calls.picks, [2]);
      // A finished exercise is not a button.
      final done = w.day.exercises[0].id;
      await tester.tap(await _show(tester, Key('exercise_line_$done')));
      expect(calls.picks, [2]);
    });

    testWidgets('steppers adjust weight by the exercise step', (tester) async {
      final calls = Calls();
      await tester.pumpApp(view(AsyncData(logging()), calls: calls));
      await tester.tap(find.bySemanticsLabel('Add 2.5 kg'));
      await tester.tap(find.bySemanticsLabel('One rep less'));
      await tester.pump();
      await tester.tap(find.byKey(const Key('log_set_button')));
      expect(calls.logs, [(55.0, 11)]);
    });

    testWidgets('rest: countdown, +15 s, skip, and what is next', (
      tester,
    ) async {
      final calls = Calls();
      await tester.pumpApp(view(AsyncData(resting()), calls: calls));
      expect(find.text('1:12'), findsOneWidget);
      expect(
        find.text('Next: Wide Lat Pulldown · \u206652.5 × 11\u2069'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('log_set_button')), findsNothing);
      await tester.tap(find.byKey(const Key('rest_add_15')));
      await tester.tap(find.byKey(const Key('rest_skip')));
      expect((calls.add15, calls.endRest), (1, 1));
    });

    testWidgets('rest over: ends the rest by itself', (tester) async {
      final calls = Calls();
      var now = _now;
      await tester.pumpApp(
        view(AsyncData(resting()), calls: calls, now: () => now),
      );
      now = now.add(const Duration(seconds: 73));
      await tester.pump(const Duration(milliseconds: 300));
      expect(calls.endRest, 1);
      await tester.pump(const Duration(seconds: 2));
      expect(calls.endRest, 1, reason: 'only once');
    });

    testWidgets('superset: shows both and says no rest', (tester) async {
      await tester.pumpApp(view(AsyncData(superset())));
      await tester.pumpAndSettle(); // scrolls the current exercise to the top
      expect(find.text('Alternating Dumbbell Curl'), findsOneWidget);
      expect(find.text('Cable Kickback'), findsOneWidget);
      expect(
        find.text('Then straight to Cable Kickback, no rest'),
        findsOneWidget,
      );
    });

    testWidgets('tap a logged set to edit it', (tester) async {
      final calls = Calls();
      await tester.pumpApp(view(AsyncData(logging()), calls: calls));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('set_chip_wide_lat_pulldown_1')));
      await tester.pumpAndSettle();
      expect(find.text('Edit set 1'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(BottomSheet),
          matching: find.bySemanticsLabel('One rep less'),
        ),
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('edit_save')));
      await tester.pumpAndSettle();
      expect(calls.edits, [(3, 52.5, 11)]);
    });

    testWidgets('delete needs a second tap', (tester) async {
      final calls = Calls();
      await tester.pumpApp(view(AsyncData(logging()), calls: calls));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('set_chip_wide_lat_pulldown_1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('edit_delete')));
      await tester.pump();
      expect(calls.deletes, isEmpty);
      expect(find.text('Tap again to delete'), findsOneWidget);
      await tester.tap(find.byKey(const Key('edit_delete')));
      await tester.pumpAndSettle();
      expect(calls.deletes, [3]);
    });

    testWidgets('all done: finish sheet with summary, then finish', (
      tester,
    ) async {
      final calls = Calls();
      await tester.pumpApp(view(AsyncData(allDone()), calls: calls));
      expect(find.text('All sets done'), findsOneWidget);
      await tester.tap(find.byKey(const Key('finish_button')));
      await tester.pumpAndSettle();
      expect(find.text('Done: Chest & Back'), findsOneWidget);
      expect(find.text('21/21'), findsOneWidget);
      expect(find.text('New record'), findsOneWidget);
      await tester.tap(find.byKey(const Key('finish_confirm')));
      await tester.pumpAndSettle();
      expect(calls.finish, 1);
    });

    testWidgets('finishing early says how many sets are left', (tester) async {
      final calls = Calls();
      await tester.pumpApp(view(AsyncData(logging()), calls: calls));
      await tester.tap(find.byKey(const Key('workout_finish_menu')));
      await tester.pumpAndSettle();
      expect(find.text('17 sets left'), findsOneWidget);
      await tester.tap(find.byKey(const Key('finish_keep_going')));
      await tester.pumpAndSettle();
      expect(calls.finish, 0);
    });

    testWidgets('no workout: a way home', (tester) async {
      final calls = Calls();
      await tester.pumpApp(view(const AsyncData(null), calls: calls));
      await tester.tap(find.byKey(const Key('workout_go_home')));
      expect(calls.close, 1);
    });

    testWidgets('error: retry', (tester) async {
      final calls = Calls();
      await tester.pumpApp(
        view(
          const AsyncError(ValidationFailure(), StackTrace.empty),
          calls: calls,
        ),
        locale: const Locale('ar'),
      );
      await tester.tap(find.byType(FilledButton));
      expect(calls.retry, 1);
    });

    testWidgets('Arabic: numbers stay in order', (tester) async {
      await tester.pumpApp(
        view(AsyncData(logging())),
        locale: const Locale('ar'),
      );
      expect(find.text('مجموعة 2 من 3'), findsOneWidget);
      expect(find.text('سجّل \u206652.5 × 12\u2069'), findsOneWidget);
    });
  });

  group("the coach's note and target", () {
    testWidgets('prefills the weight and shows above my own note', (
      tester,
    ) async {
      final calls = Calls();
      await tester.pumpApp(
        view(
          AsyncData(coachLogging('Knees out')),
          calls: calls,
          latestNotes: const {'wide_lat_pulldown': 'Seat on 4'},
        ),
      );
      expect(find.text("Coach's weight"), findsOneWidget);
      expect(find.text('From your coach'), findsOneWidget);
      expect(find.text('Target: 100 kg'), findsOneWidget);
      final note = tester.getTopLeft(find.text('Knees out'));
      final mine = tester.getTopLeft(
        find.byKey(const Key('note_line_wide_lat_pulldown')),
      );
      expect(note.dy, lessThan(mine.dy));
      await tester.tap(find.byKey(const Key('log_set_button')));
      expect(calls.logs, [(100.0, 12)]);
    });

    testWidgets('superset: both show theirs, in a gym the captain', (
      tester,
    ) async {
      await tester.pumpApp(
        view(AsyncData(coachSuperset('Slow')), isCoachSpace: false),
      );
      for (final id in ['alternating_db_curl', 'cable_kickback']) {
        expect(
          find.byKey(Key('coach_block_$id'), skipOffstage: false),
          findsOneWidget,
        );
      }
      expect(
        find.text('From your captain', skipOffstage: false),
        findsNWidgets(2),
      );
      expect(
        find.text("Captain's weight", skipOffstage: false),
        findsNWidgets(2),
      );
    });

    testWidgets('none: nothing of the coach on screen', (tester) async {
      await tester.pumpApp(view(AsyncData(logging())));
      expect(find.text('From your coach'), findsNothing);
      expect(find.text("Coach's weight"), findsNothing);
    });
  });

  group('cardio', () {
    String logText(WidgetTester tester) => tester
        .widgetList<Text>(
          find.descendant(
            of: find.byKey(const Key('log_set_button')),
            matching: find.byType(Text),
          ),
        )
        .map((t) => t.data ?? '')
        .join()
        .replaceAll(RegExp('[\u2066-\u2069]'), '');

    testWidgets('empty distance: the time target is filled in and logged', (
      tester,
    ) async {
      final calls = Calls();
      await tester.pumpApp(view(AsyncData(cardio()), calls: calls));
      expect(find.byKey(const Key('cardio_time_tile')), findsOneWidget);
      expect(logText(tester), 'Log 20:00');
      expect(find.byKey(const Key('cardio_too_fast')), findsNothing);
      await tester.tap(find.byKey(const Key('log_set_button')));
      expect(calls.cardioLogs, [(1200, null)]);
      expect(calls.logs, isEmpty);
    });

    testWidgets('last time fills both, and Start starts the stopwatch', (
      tester,
    ) async {
      final calls = Calls();
      await tester.pumpApp(
        view(AsyncData(cardio(at: 1, history: _runs)), calls: calls),
      );
      expect(logText(tester), 'Log 29:40 · 5 km');
      await tester.tap(find.byKey(const Key('cardio_timer_button')));
      expect(calls.timerStarts, 1);
    });

    testWidgets('a running stopwatch ticks and can be stopped', (tester) async {
      final calls = Calls();
      var now = _now;
      await tester.pumpApp(
        view(
          AsyncData(
            cardio(
              timer: CardioTimer(exerciseId: 'treadmill', startedAt: _now),
            ),
          ),
          calls: calls,
          now: () => now,
        ),
      );
      // Under a second is no time.
      expect(
        tester
            .widget<AppPrimaryButton>(find.byKey(const Key('log_set_button')))
            .onPressed,
        isNull,
      );
      now = now.add(const Duration(seconds: 65));
      await tester.pump(const Duration(milliseconds: 300));
      expect(logText(tester), 'Log 1:05');
      expect(find.byKey(const Key('cardio_timer_reset')), findsNothing);
      await tester.tap(find.byKey(const Key('cardio_timer_button')));
      expect(calls.timerStops, 1);
    });

    testWidgets('a stopped stopwatch can be reset; its time is logged', (
      tester,
    ) async {
      final calls = Calls();
      await tester.pumpApp(
        view(
          AsyncData(
            cardio(
              timer: const CardioTimer(
                exerciseId: 'treadmill',
                collectedMs: 90000,
              ),
            ),
          ),
          calls: calls,
        ),
      );
      await tester.tap(find.byKey(const Key('cardio_timer_reset')));
      await tester.tap(find.byKey(const Key('log_set_button')));
      expect(calls.timerResets, 1);
      expect(calls.cardioLogs, [(90, null)]);
    });

    testWidgets('in use on another exercise: Start is off', (tester) async {
      final calls = Calls();
      await tester.pumpApp(
        view(
          AsyncData(
            cardio(at: 1, timer: const CardioTimer(exerciseId: 'treadmill')),
          ),
          calls: calls,
        ),
      );
      expect(find.textContaining('In use on Treadmill'), findsOneWidget);
      await tester.tap(find.byKey(const Key('cardio_timer_button')));
      expect(calls.timerStarts, 0);
    });

    testWidgets('typing: bad input keeps Save off; too fast warns', (
      tester,
    ) async {
      final calls = Calls();
      await tester.pumpApp(view(AsyncData(cardio(at: 1)), calls: calls));
      await tester.tap(find.byKey(const Key('cardio_distance_tile')));
      await tester.pumpAndSettle();
      for (final bad in ['abc', '-1', '1,000', '301', '5.123', '']) {
        await tester.enterText(find.byType(EditableText), bad);
        await tester.pump();
        expect(
          tester
              .widget<AppPrimaryButton>(
                find.byKey(const Key('cardio_value_save')),
              )
              .onPressed,
          isNull,
          reason: bad,
        );
      }
      await tester.enterText(find.byType(EditableText), '10');
      await tester.pump();
      await tester.tap(find.byKey(const Key('cardio_value_save')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('cardio_time_tile')));
      await tester.pumpAndSettle();
      Finder field(String key) => find.descendant(
        of: find.byKey(Key(key)),
        matching: find.byType(EditableText),
      );
      await tester.enterText(field('cardio_s'), '75');
      await tester.pump();
      expect(find.byKey(const Key('cardio_value_error')), findsOneWidget);
      await tester.enterText(field('cardio_m'), '5');
      await tester.enterText(field('cardio_s'), '0');
      await tester.pump();
      await tester.tap(find.byKey(const Key('cardio_value_save')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cardio_too_fast')), findsOneWidget);
      await tester.tap(find.byKey(const Key('log_set_button')));
      expect(calls.cardioLogs, [(300, 10000)]);
    });

    testWidgets('a logged round opens its own edit sheet', (tester) async {
      final calls = Calls();
      await tester.pumpApp(
        view(
          AsyncData(cardio(at: 1, sets: [cardioSet('outdoor_run', secs: 600)])),
          calls: calls,
        ),
      );
      final chip = find.byKey(const Key('set_chip_outdoor_run_1'));
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('edit_save')));
      await tester.pumpAndSettle();
      expect(calls.cardioEdits, [(0, 600, null)]);
    });

    testWidgets('finish: cardio only shows the total, no volume', (
      tester,
    ) async {
      await tester.pumpApp(
        view(
          AsyncData(
            cardio(
              at: 1,
              sets: [cardioSet('treadmill', secs: 1200, meters: 3000)],
              timer: const CardioTimer(exerciseId: 'outdoor_run'),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('workout_finish_menu')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('finish_timer_not_logged')), findsOneWidget);
      expect(find.byKey(const Key('finish_cardio_total')), findsNothing);
      expect(find.text('Cardio'), findsWidgets);
      expect(find.text('Volume (kg)'), findsNothing);
    });

    testWidgets('finish: a cardio record, with its kind for a screen reader', (
      tester,
    ) async {
      await tester.pumpApp(view(AsyncData(cardioRecord())));
      await tester.tap(find.byKey(const Key('workout_finish_menu')));
      await tester.pumpAndSettle();
      expect(find.text('New record'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Text &&
              w.data?.replaceAll(RegExp('[\u2066-\u2069]'), '') ==
                  '5 km · 29:40',
        ),
        findsWidgets,
      );
      final handle = tester.ensureSemantics();
      expect(
        find.bySemanticsLabel(
          RegExp('Fastest time, 29 minutes 40 seconds, 5 kilometres'),
        ),
        findsOneWidget,
      );
      handle.dispose();
    });

    testWidgets('finish: a cardio record wraps at large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpApp(
        view(AsyncData(cardioRecord())),
        locale: const Locale('ar'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('workout_finish_menu')));
      await tester.pumpAndSettle();
      expect(find.text('رقم جديد'), findsOneWidget);
      expect(tester.takeException(), isNull);
      // The value moved under the exercise's name instead of squeezing it.
      final sheet = find.ancestor(
        of: find.text('رقم جديد'),
        matching: find.byType(Row),
      );
      final name = tester.getRect(
        find.descendant(of: sheet, matching: find.text('جري في الشارع')),
      );
      final value = tester.getRect(
        find.descendant(of: sheet, matching: find.textContaining('29:40')),
      );
      expect(value.top, greaterThanOrEqualTo(name.bottom));
    });

    testWidgets('finish: weights and cardio show both', (tester) async {
      await tester.pumpApp(
        view(
          AsyncData(
            cardio(
              sets: [
                const LoggedSet(exerciseId: 'press', weight: 20, reps: 10),
                cardioSet('treadmill', secs: 2700, meters: 7200),
              ],
              at: 1,
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const Key('workout_finish_menu')));
      await tester.pumpAndSettle();
      expect(find.text('Volume (kg)'), findsOneWidget);
      expect(find.byKey(const Key('finish_cardio_total')), findsOneWidget);
    });
  });

  screensUiTests({
    'active_workout_cardio': () => view(AsyncData(cardio())),
    'active_workout_cardio_running': () => view(
      AsyncData(
        cardio(
          at: 1,
          history: _runs,
          sets: [cardioSet('outdoor_run', secs: 1780, meters: 5000)],
          timer: const CardioTimer(
            exerciseId: 'outdoor_run',
            collectedMs: 3930000,
          ),
        ),
      ),
    ),
    'active_workout_cardio_in_use': () => view(
      AsyncData(
        cardio(at: 2, timer: const CardioTimer(exerciseId: 'treadmill')),
      ),
    ),
    'cardio_time_sheet': () => SheetHost(
      background: view(AsyncData(cardio())),
      open: (context) => showCardioTimeSheet(context, secs: 1780),
    ),
    'active_workout_coach_en': () => view(
      AsyncData(coachLogging(coachNoteEn)),
      latestNotes: const {'wide_lat_pulldown': 'Seat on 4'},
    ),
    'active_workout_coach_ar': () =>
        view(AsyncData(coachLogging(coachNoteAr)), isCoachSpace: false),
    'active_workout_coach_superset': () =>
        view(AsyncData(coachSuperset(coachNoteAr))),
    'active_workout_with_notes': () => view(
      AsyncData(logging()),
      calls: Calls()..notesOn = true,
      latestNotes: const {
        'wide_lat_pulldown': 'Seat on 4, grip a bit wider than shoulders.',
      },
    ),
    'active_workout_log': () => view(AsyncData(logging())),
    'active_workout_rest': () => view(AsyncData(resting())),
    'active_workout_superset': () => view(AsyncData(superset())),
    'active_workout_done': () => view(AsyncData(allDone())),
    'active_workout_none': () => view(const AsyncData(null)),
    'active_workout_error': () =>
        view(const AsyncError(NetworkFailure(), StackTrace.empty)),
  });
}
