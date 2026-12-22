import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/workout/data/datasources/plan_templates.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';

import '../helpers/demo.dart';

/// The coach's words in the demo.
const coachDemoNote = 'Knees out, pause 1 s at the bottom.';

/// The 5-day split with the coach's note and a 30 kg target on the first
/// exercise (docs/designs/coach_exercise_notes.md).
WorkoutPlan coachNotePlan() => WorkoutPlan(
  days: [
    for (final (d, day) in PlanTemplates.fiveDaySplit.days.indexed)
      day.copyWith(
        exercises: [
          for (final (i, e) in day.exercises.indexed)
            if (d == 0 && i == 0)
              Exercise.fromJson({
                ...e.toJson(),
                'coach_note': coachDemoNote,
                'target_weight': 30,
              })
            else
              e,
        ],
      ),
  ],
);

/// A coach's note and target weight, from the client's phone: open the plan,
/// read the note on the exercise, start the workout, log the first set at the
/// coach's weight, finish. Starts on Today with [coachNotePlan]; ends on
/// Today. Shared by the device demo (integration_test/app_test.dart) and the
/// device-free run (test/features/workout/coach_note_e2e_test.dart).
Future<void> coachNoteFlow(WidgetTester tester) async {
  Future<void> tapAndSettle(Finder finder, [int pause = 900]) async {
    await tester.ensureVisible(finder.first);
    await tester.pumpAndSettle();
    await tester.tap(finder.hitTestable().first);
    await tester.pumpAndSettle();
    await beat(tester, pause);
  }

  final back = find.byTooltip('Back');
  final day = PlanTemplates.fiveDaySplit.days.first;
  final exercise = day.exercises.first;

  // Today already shows the coach's weight.
  expect(find.text("Coach's weight"), findsWidgets);
  await beat(tester, 1200);

  // The plan: the day, then the exercise, with the note.
  await tapAndSettle(find.byKey(const Key('home_menu_button')));
  await tapAndSettle(find.byKey(const Key('home_plan_button')));
  await tapAndSettle(find.byKey(Key('plan_day_${day.id}')));
  await tapAndSettle(find.byKey(Key('plan_exercise_${exercise.id}')), 1500);
  expect(find.text('From your coach'), findsOneWidget);
  expect(find.text(coachDemoNote), findsOneWidget);
  await beat(tester, 1800);
  await tapAndSettle(back, 600);
  await tapAndSettle(back, 600);
  await tapAndSettle(back);

  // Train: the note is under the exercise and set 1 is already at 30 kg.
  await tapAndSettle(find.byKey(const Key('home_start_button')), 1500);
  expect(find.text(coachDemoNote), findsOneWidget);
  await beat(tester, 1800);
  await tapAndSettle(find.byKey(const Key('log_set_button')), 1200);
  expect(find.text('30×12'), findsOneWidget);
  await tapAndSettle(find.byKey(const Key('rest_skip')));
  await tapAndSettle(find.byKey(const Key('workout_finish_menu')), 1200);
  await tapAndSettle(find.byKey(const Key('finish_confirm')), 1500);
}
