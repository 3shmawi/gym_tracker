import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_plan.dart';
import 'package:gym_tracker/features/workout/data/datasources/plan_templates.dart';
import 'package:gym_tracker/features/workout/domain/entities/cardio.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/presentation/plan_editor_controller.dart';
import 'package:gym_tracker/features/workout/presentation/plan_exercise_view.dart';

import '../../../helpers/cardio_samples.dart';
import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';
import 'coach_samples.dart';
import 'plan_samples.dart';

class ExerciseCalls {
  final targets = <Map<String, Object>>[];
  final renamed = <LocalizedName>[];
  final supersets = <bool>[];
  final ranges = <int?>[];
  final cardio = <CardioTarget>[];
  int deletes = 0;
  int backs = 0;
  int retries = 0;
  int saveRetries = 0;
}

Widget view(
  AsyncValue<PlanEditorState> state, {
  String dayId = 'day-2',
  String exerciseId = 'db_front_raise',
  ExerciseCalls? calls,
  bool isCoachSpace = true,
}) {
  final c = calls ?? ExerciseCalls();
  return PlanExerciseView(
    state: state,
    dayId: dayId,
    exerciseId: exerciseId,
    isCoachSpace: isCoachSpace,
    onRetry: () => c.retries++,
    onRetrySave: () => c.saveRetries++,
    onBackToPlan: () => c.backs++,
    onRename: c.renamed.add,
    onSetTargets: ({sets, reps, restSeconds, weightStep, unit}) =>
        c.targets.add({
          'sets': ?sets,
          'reps': ?reps,
          'rest': ?restSeconds,
          'step': ?weightStep,
          'unit': ?unit,
        }),
    onSetSuperset: c.supersets.add,
    onSetRange: c.ranges.add,
    onSetCardio: c.cardio.add,
    onDelete: () => c.deletes++,
  );
}

Future<void> tapKey(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

/// The unit chips are at the bottom of a lazy list.
Future<void> showUnits(WidgetTester tester) => tester.scrollUntilVisible(
  find.byKey(const Key('plan_unit_plate')),
  200,
  scrollable: find.byType(Scrollable).first,
);

Finder inRow(String rowKey, String label) => find.descendant(
  of: find.byKey(Key(rowKey)),
  matching: find.bySemanticsLabel(label),
);

void main() {
  group('PlanExerciseView', () {
    testWidgets('targets only: steppers work, rename/delete/superset do not', (
      tester,
    ) async {
      final calls = ExerciseCalls();
      await tester.pumpApp(
        view(
          const AsyncData(targetsOnlyState),
          dayId: 'day-1',
          exerciseId: 'flat_db_press',
          calls: calls,
        ),
      );
      expect(find.byKey(const Key('plan_rename_exercise')), findsNothing);
      expect(find.byKey(const Key('plan_delete_exercise')), findsNothing);
      await tester.tap(find.bySemanticsLabel(l10nEn.planSetsMore));
      expect(calls.targets, hasLength(1));
    });

    testWidgets('read-only: every stepper is off', (tester) async {
      final calls = ExerciseCalls();
      await tester.pumpApp(
        view(
          const AsyncData(captainOnlyState),
          dayId: 'day-1',
          exerciseId: 'flat_db_press',
          calls: calls,
        ),
      );
      await tester.tap(
        find.bySemanticsLabel(l10nEn.planSetsMore),
        warnIfMissed: false,
      );
      expect(calls.targets, isEmpty);
      expect(find.byKey(const Key('plan_managed_banner')), findsOneWidget);
    });

    testWidgets('names and every target', (tester) async {
      await tester.pumpApp(view(const AsyncData(planState)));
      expect(find.text('Exercise'), findsOneWidget);
      expect(find.text('Dumbbell Front Raise'), findsOneWidget);
      expect(find.text('رفرفة دمبل أمامي كتف'), findsOneWidget);
      expect(find.text('Sets'), findsOneWidget);
      expect(find.text('Reps'), findsOneWidget);
      expect(find.text('Rest'), findsOneWidget);
      expect(find.text('Weight step'), findsOneWidget);
      expect(find.byKey(const Key('plan_step_2.5')), findsOneWidget);
    });

    testWidgets('steppers change one target each', (tester) async {
      final calls = ExerciseCalls();
      await tester.pumpApp(view(const AsyncData(planState), calls: calls));
      await tester.tap(find.bySemanticsLabel('One set more'));
      await tester.tap(find.bySemanticsLabel('One rep less'));
      await tester.tap(find.bySemanticsLabel('15 seconds more'));
      await tester.tap(find.bySemanticsLabel('15 seconds less'));
      await tester.pump();
      expect(calls.targets, [
        {'sets': 4},
        {'reps': 11},
        {'rest': 105},
        {'rest': 75},
      ]);
    });

    testWidgets('weight step choices', (tester) async {
      final calls = ExerciseCalls();
      await tester.pumpApp(view(const AsyncData(planState), calls: calls));
      await tapKey(tester, const Key('plan_step_1.25'));
      // Tapping the selected one (1 kg for this machine) does nothing.
      await tapKey(tester, const Key('plan_step_1.0'));
      expect(calls.targets, [
        {'step': 1.25},
      ]);
    });

    testWidgets('unit: kg, machine plate or reps only', (tester) async {
      final calls = ExerciseCalls();
      await tester.pumpApp(view(const AsyncData(planState), calls: calls));
      await tester.scrollUntilVisible(
        find.byKey(const Key('plan_unit_reps')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Logged by'), findsOneWidget);
      await tapKey(tester, const Key('plan_unit_plate'));
      await tapKey(tester, const Key('plan_unit_kg')); // already kg
      expect(calls.targets, [
        {'unit': ExerciseUnit.plate},
      ]);
    });

    testWidgets('limits: steppers stop at the edges', (tester) async {
      const plan = WorkoutPlan(
        days: [
          WorkoutDay(
            id: 'd',
            name: LocalizedName(ar: 'ي', en: 'D'),
            exercises: [
              Exercise(
                id: 'max',
                name: LocalizedName(ar: 'أ', en: 'Max'),
                targetSets: 10,
                targetReps: 100,
                restSeconds: 600,
                weightStep: 0.25,
              ),
              Exercise(
                id: 'min',
                name: LocalizedName(ar: 'ب', en: 'Min'),
                targetSets: 1,
                targetReps: 1,
                restSeconds: 0,
              ),
            ],
          ),
        ],
      );
      final calls = ExerciseCalls();
      await tester.pumpApp(
        view(
          const AsyncData(PlanEditorState(plan: plan)),
          dayId: 'd',
          exerciseId: 'max',
          calls: calls,
        ),
      );
      await tester.tap(find.bySemanticsLabel('One set more'));
      await tester.tap(find.bySemanticsLabel('One rep more'));
      await tester.tap(find.bySemanticsLabel('15 seconds more'));
      // An unusual stored step (0.25) is shown as a choice too.
      expect(find.byKey(const Key('plan_step_0.25')), findsOneWidget);
      await tester.pumpApp(
        view(
          const AsyncData(PlanEditorState(plan: plan)),
          dayId: 'd',
          exerciseId: 'min',
          calls: calls,
        ),
      );
      await tester.tap(find.bySemanticsLabel('One set less'));
      await tester.tap(find.bySemanticsLabel('One rep less'));
      await tester.tap(find.bySemanticsLabel('15 seconds less'));
      expect(calls.targets, isEmpty);
    });

    testWidgets('superset switch; rest belongs to the pair', (tester) async {
      final calls = ExerciseCalls();
      await tester.pumpApp(
        view(
          const AsyncData(planState),
          exerciseId: 'alternating_db_curl',
          calls: calls,
        ),
      );
      expect(find.text('After the pair'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('plan_target_rest')));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('15 seconds more'));
      expect(calls.targets, isEmpty);
      await tapKey(tester, const Key('plan_superset_switch'));
      expect(calls.supersets, [false]);
    });

    testWidgets('rename and delete (confirmed)', (tester) async {
      final calls = ExerciseCalls();
      await tester.pumpApp(view(const AsyncData(planState), calls: calls));
      await tapKey(tester, const Key('plan_rename_exercise'));
      await tester.enterText(
        find.byKey(const Key('plan_name_en')),
        'Front Raise',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('plan_name_save')));
      await tester.pumpAndSettle();
      expect(calls.renamed.single.en, 'Front Raise');

      // The last control on the screen, under "Logged by".
      await tester.scrollUntilVisible(
        find.byKey(const Key('plan_delete_exercise')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tapKey(tester, const Key('plan_delete_exercise'));
      expect(find.text('Delete "Dumbbell Front Raise"?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('plan_delete_confirm')));
      await tester.pumpAndSettle();
      expect(calls.deletes, 1);
    });

    testWidgets('in progress: the exercise can be changed', (tester) async {
      final calls = ExerciseCalls();
      await tester.pumpApp(
        view(
          const AsyncData(lockedState),
          dayId: 'day-1',
          exerciseId: 'flat_db_press',
          calls: calls,
        ),
      );
      expect(find.byKey(const Key('plan_rename_exercise')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('plan_target_sets')));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('One set more'));
      expect(calls.targets, isNotEmpty);
    });

    testWidgets('unknown or hostile ids: not in your plan', (tester) async {
      for (final (day, ex) in [
        ('day-2', 'nope'),
        ('nope', 'db_front_raise'),
        ('day-2', '<script>'),
        ('day-1', 'db_front_raise'),
      ]) {
        final calls = ExerciseCalls();
        await tester.pumpApp(
          view(
            const AsyncData(planState),
            dayId: day,
            exerciseId: ex,
            calls: calls,
          ),
        );
        expect(find.text("This exercise isn't in your plan."), findsOneWidget);
        await tester.tap(find.text('Back to your plan'));
        expect(calls.backs, 1);
      }
    });

    testWidgets('failed save, error, loading', (tester) async {
      final calls = ExerciseCalls();
      await tester.pumpApp(
        view(
          const AsyncData(
            PlanEditorState(
              plan: WorkoutPlan(days: []),
              saveFailure: UnknownFailure(),
            ),
          ),
          calls: calls,
        ),
      );
      await tester.tap(find.byKey(const Key('plan_retry_save')));
      expect(calls.saveRetries, 1);
      await tester.pumpApp(
        view(
          const AsyncError(ValidationFailure(), StackTrace.empty),
          calls: calls,
        ),
      );
      await tester.tap(find.text('Try again'));
      expect(calls.retries, 1);
      await tester.pumpApp(view(const AsyncLoading()));
      expect(find.byType(LoadingView), findsOneWidget);
    });

    testWidgets('Arabic', (tester) async {
      await tester.pumpApp(
        view(const AsyncData(planState)),
        locale: const Locale('ar'),
      );
      expect(find.text('الأهداف'), findsOneWidget);
      expect(find.text('خطوة الوزن'), findsOneWidget);
    });
  });

  group('rep range', () {
    testWidgets('off: the switch turns it on with the reps + 4', (
      tester,
    ) async {
      final calls = ExerciseCalls();
      await tester.pumpApp(
        view(
          const AsyncData(planState),
          dayId: 'day-1',
          exerciseId: 'flat_db_press',
          calls: calls,
        ),
      );
      expect(find.byKey(const Key('plan_target_top')), findsNothing);
      expect(find.text('Reps'), findsOneWidget);
      await tapKey(tester, const Key('plan_rep_range_switch'));
      expect(calls.ranges, [16]);
    });

    testWidgets('on: "Reps from", "Up to" steps the top, off clears it', (
      tester,
    ) async {
      final calls = ExerciseCalls();
      await tester.pumpApp(
        view(
          AsyncData(rangeState),
          dayId: 'day-1',
          exerciseId: 'flat_db_press',
          calls: calls,
        ),
      );
      expect(find.text('Reps from'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('plan_target_top')),
          matching: find.text('10'),
        ),
        findsOneWidget,
      );
      await tester.ensureVisible(find.byKey(const Key('plan_target_top')));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel('Top of the range: one rep more'));
      await tester.tap(find.bySemanticsLabel('Top of the range: one rep less'));
      await tapKey(tester, const Key('plan_rep_range_switch'));
      expect(calls.ranges, [11, 9, null]);
    });

    testWidgets('day in progress: the switch works', (tester) async {
      final calls = ExerciseCalls();
      await tester.pumpApp(
        view(
          const AsyncData(lockedState),
          dayId: 'day-1',
          exerciseId: 'flat_db_press',
          calls: calls,
        ),
      );
      await tapKey(tester, const Key('plan_rep_range_switch'));
      expect(calls.ranges, isNotEmpty);
    });
  });

  group("the coach's note and target", () {
    Widget coachView(
      WorkoutPlan plan, {
      ExerciseCalls? calls,
      bool isCoachSpace = true,
    }) => view(
      AsyncData(PlanEditorState(plan: plan)),
      dayId: 'day-1',
      exerciseId: 'flat_db_press',
      calls: calls,
      isCoachSpace: isCoachSpace,
    );

    testWidgets('both show, with the coach label, read-only', (tester) async {
      await tester.pumpApp(coachView(coachedPlan(note: 'Knees out')));
      expect(find.text('From your coach'), findsOneWidget);
      expect(find.text('Target: 100 kg'), findsOneWidget);
      expect(find.text('Knees out'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Note from your coach: Knees out'),
        findsOneWidget,
      );
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('in a gym it is the captain', (tester) async {
      await tester.pumpApp(
        coachView(coachedPlan(note: 'x'), isCoachSpace: false),
      );
      expect(find.text('From your captain'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Note from your captain: x'),
        findsOneWidget,
      );
    });

    testWidgets('neither: no card', (tester) async {
      await tester.pumpApp(coachView(PlanTemplates.fiveDaySplit));
      expect(find.byKey(const Key('coach_card')), findsNothing);
      expect(find.text('From your coach'), findsNothing);
    });

    testWidgets('only a note, plate target in Arabic, hostile text is text', (
      tester,
    ) async {
      const hostile = "<script>alert(1)</script> '; DROP TABLE plans; --";
      await tester.pumpApp(coachView(coachedPlan(note: hostile, target: null)));
      expect(find.text(hostile), findsOneWidget);
      expect(find.textContaining('Target:'), findsNothing);
      final plan = WorkoutPlan(
        days: [
          WorkoutDay(
            id: 'day-1',
            name: const LocalizedName(ar: 'ي', en: 'D'),
            exercises: [
              coached(
                const Exercise(
                  id: 'flat_db_press',
                  name: LocalizedName(ar: 'أ', en: 'A'),
                  unit: ExerciseUnit.plate,
                ),
                note: 'Slow down',
                target: 7,
              ),
            ],
          ),
        ],
      );
      await tester.pumpApp(coachView(plan), locale: const Locale('ar'));
      expect(find.text('المستهدف: بلاطة 7'), findsOneWidget);
      expect(find.text('من الكوتش'), findsOneWidget);
      // An English note stays left to right on an Arabic screen.
      expect(
        tester.widget<Text>(find.text('Slow down')).textDirection,
        TextDirection.ltr,
      );
    });

    testWidgets('a unit change asks first; cancel changes nothing', (
      tester,
    ) async {
      final calls = ExerciseCalls();
      await tester.pumpApp(coachView(coachedPlan(note: 'n'), calls: calls));
      await showUnits(tester);
      await tapKey(tester, const Key('plan_unit_plate'));
      expect(find.text('Change the unit?'), findsOneWidget);
      expect(
        find.text("This removes your coach's target weight."),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('coach_unit_cancel')));
      await tester.pumpAndSettle();
      expect(calls.targets, isEmpty);

      await showUnits(tester);
      await tapKey(tester, const Key('plan_unit_plate'));
      await tester.tap(find.byKey(const Key('coach_unit_confirm')));
      await tester.pumpAndSettle();
      expect(calls.targets, [
        {'unit': ExerciseUnit.plate},
      ]);
    });

    testWidgets('a note with no target: no question', (tester) async {
      final calls = ExerciseCalls();
      await tester.pumpApp(
        coachView(coachedPlan(note: 'n', target: null), calls: calls),
      );
      await showUnits(tester);
      await tapKey(tester, const Key('plan_unit_plate'));
      expect(find.text('Change the unit?'), findsNothing);
      expect(calls.targets, hasLength(1));
    });
  });

  group('cardio', () {
    Widget cardio(String id, {ExerciseCalls? calls}) => view(
      const AsyncData(PlanEditorState(plan: cardioPlan)),
      dayId: 'cardio-day',
      exerciseId: id,
      calls: calls,
    );

    AppSwitchRow row(WidgetTester tester, String key) =>
        tester.widget<AppSwitchRow>(find.byKey(Key(key)));

    testWidgets('rounds, time, distance and rest; no reps, step or unit', (
      tester,
    ) async {
      await tester.pumpApp(cardio('treadmill'));
      expect(find.text('Rounds'), findsOneWidget);
      expect(find.byKey(const Key('plan_target_reps')), findsNothing);
      expect(find.byKey(const Key('plan_unit_kg')), findsNothing);
      // The only switch that is on stays on.
      expect(row(tester, 'plan_cardio_time_switch').onChanged, isNull);
      expect(row(tester, 'plan_cardio_distance_switch').onChanged, isNotNull);
    });

    testWidgets('switches and km / m change the target', (tester) async {
      final calls = ExerciseCalls();
      await tester.pumpApp(cardio('treadmill', calls: calls));
      row(tester, 'plan_cardio_distance_switch').onChanged!(true);
      expect(calls.cardio, [const CardioTarget(secs: 1200, meters: 5000)]);
      await tester.pumpApp(cardio('rowing_machine', calls: calls));
      await tapKey(tester, const Key('plan_cardio_km'));
      expect(calls.cardio.last, const CardioTarget(meters: 500));
      row(tester, 'plan_cardio_time_switch').onChanged!(true);
      expect(
        calls.cardio.last,
        const CardioTarget(secs: 1200, meters: 500, inMeters: true),
      );
    });

    testWidgets('the time is typed in its sheet', (tester) async {
      final calls = ExerciseCalls();
      await tester.pumpApp(cardio('treadmill', calls: calls));
      await tapKey(tester, const Key('plan_cardio_time_value'));
      await tester.enterText(
        find.descendant(
          of: find.byKey(const Key('cardio_m')),
          matching: find.byType(EditableText),
        ),
        '45',
      );
      await tester.pump();
      await tapKey(tester, const Key('cardio_value_save'));
      expect(calls.cardio, [const CardioTarget(secs: 2700)]);
    });

    testWidgets('without the right to change targets, nothing moves', (
      tester,
    ) async {
      await tester.pumpApp(
        view(
          const AsyncData(
            PlanEditorState(
              plan: cardioPlan,
              permissions: PlanPermissions(
                editTargets: false,
                editStructure: false,
                buildOwnPlan: false,
              ),
            ),
          ),
          dayId: 'cardio-day',
          exerciseId: 'outdoor_run',
        ),
      );
      expect(row(tester, 'plan_cardio_time_switch').onChanged, isNull);
      expect(row(tester, 'plan_cardio_distance_switch').onChanged, isNull);
    });
  });

  screensUiTests({
    'plan_exercise_cardio': () => view(
      const AsyncData(PlanEditorState(plan: cardioPlan)),
      dayId: 'cardio-day',
      exerciseId: 'outdoor_run',
    ),
    'plan_exercise_coach_en': () => view(
      AsyncData(PlanEditorState(plan: coachedPlan(note: coachNoteEn))),
      dayId: 'day-1',
      exerciseId: 'flat_db_press',
    ),
    'plan_exercise_coach_ar': () => view(
      AsyncData(PlanEditorState(plan: coachedPlan(note: coachNoteAr))),
      dayId: 'day-1',
      exerciseId: 'flat_db_press',
      isCoachSpace: false,
    ),
    'plan_exercise_range': () => view(
      AsyncData(rangeState),
      dayId: 'day-1',
      exerciseId: 'flat_db_press',
    ),
    'plan_exercise': () => view(const AsyncData(planState)),
    'plan_exercise_superset': () =>
        view(const AsyncData(planState), exerciseId: 'alternating_db_curl'),
    'plan_exercise_captain_only': () => view(
      const AsyncData(captainOnlyState),
      dayId: 'day-1',
      exerciseId: 'flat_db_press',
    ),
    'plan_exercise_targets_only': () => view(
      const AsyncData(targetsOnlyState),
      dayId: 'day-1',
      exerciseId: 'flat_db_press',
    ),
    'plan_exercise_in_progress': () => view(
      const AsyncData(lockedState),
      dayId: 'day-1',
      exerciseId: 'flat_db_press',
    ),
    'plan_exercise_not_found': () =>
        view(const AsyncData(planState), exerciseId: 'nope'),
    'plan_exercise_error': () =>
        view(const AsyncError(NetworkFailure(), StackTrace.empty)),
  });
}
