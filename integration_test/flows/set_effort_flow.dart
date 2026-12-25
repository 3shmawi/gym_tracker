import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/demo.dart';

/// Warm-ups and reps left (docs/designs/set_effort.md), with the `set_effort`
/// flag on: a day with 2×8 on the barbell bench, a 20×10 warm-up, then two
/// sets at 40 answered "2 left" and "1 left", finish, then the bench's history
/// with its estimated best single. Starts on "No plan yet"; ends on that
/// history. Shared by the device demo
/// (integration_test/app_test.dart) and the device-free run
/// (test/features/workout/set_effort_e2e_test.dart).
Future<void> setEffortFlow(WidgetTester tester) async {
  Future<void> tapAndSettle(Finder finder, [int pause = 900]) async {
    await tester.ensureVisible(finder.first);
    await tester.pumpAndSettle();
    await tester.tap(finder.hitTestable().first);
    await tester.pumpAndSettle();
    await beat(tester, pause);
  }

  Future<void> tapTimes(String label, int times) async {
    for (var i = 0; i < times; i++) {
      await tester.tap(find.bySemanticsLabel(label).hitTestable().first);
      await tester.pump(const Duration(milliseconds: 250));
    }
    await tester.pumpAndSettle();
    await beat(tester, 600);
  }

  final back = find.byTooltip('Back');
  final log = find.byKey(const Key('log_set_button'));

  // A day with the barbell bench from the library: 2 sets of 8, 5 kg steps.
  await tapAndSettle(find.byKey(const Key('build_plan_button')), 1200);
  await tapAndSettle(find.byKey(const Key('plan_add_first_day')));
  await tester.enterText(find.byKey(const Key('plan_name_en')), 'Chest');
  await tester.pump();
  await beat(tester, 600);
  await tapAndSettle(find.byKey(const Key('plan_name_save')));
  await tapAndSettle(find.byKey(const Key('plan_add_exercise')));
  await tapAndSettle(find.byKey(const Key('add_from_library')));
  await tester.enterText(find.byKey(const Key('library_search')), 'barbell');
  await tester.pumpAndSettle();
  await beat(tester);
  await tapAndSettle(find.byKey(const Key('library_add_flat_barbell_press')));
  await tapAndSettle(back, 700);
  await tapAndSettle(find.text('Flat Barbell Bench Press'), 1200);
  await tapAndSettle(find.bySemanticsLabel('One set less'), 600);
  await tapTimes('One rep less', 4);
  await tapAndSettle(find.byKey(const Key('plan_step_5.0')), 1200);
  await tapAndSettle(back);
  await tapAndSettle(back);
  await tapAndSettle(back, 1200);
  await tapAndSettle(find.byKey(const Key('home_start_button')), 1500);

  // The warm-up: 20×10, marked before logging. No rest, still set 1.
  await tapTimes('Add 5 kg', 4);
  await tapTimes('One more rep', 2);
  await tapAndSettle(find.byKey(const Key('warmup_switch')), 1200);
  await tapAndSettle(log, 1500);
  expect(find.text('Set 1 of 2'), findsOneWidget);
  expect(find.byKey(const Key('effort_card')), findsNothing);

  // Set 1: 40×8, two reps left.
  await tapTimes('Add 5 kg', 8);
  await tapAndSettle(log, 1200);
  await tapAndSettle(find.byKey(const Key('effort_2')), 1500);
  await tapAndSettle(find.byKey(const Key('rest_skip')));

  // Set 2: one tap, then one rep left.
  await tapAndSettle(log, 1200);
  await tapAndSettle(find.byKey(const Key('effort_1')), 1500);

  await tapAndSettle(find.byKey(const Key('workout_finish_menu')), 1200);
  // The warm-up is not one of the sets.
  expect(find.text('2/2'), findsOneWidget);
  await tapAndSettle(find.byKey(const Key('finish_confirm')), 1500);

  // The bench's history: the estimated best single from today's sets.
  await tapAndSettle(find.byKey(const Key('home_menu_button')));
  await tapAndSettle(find.byKey(const Key('home_progress_button')));
  // The workout pill covers the first row, then slides into its edge tab.
  final tab = find.byKey(const Key('workout_pill_tab'));
  for (var i = 0; i < 50 && tab.evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(tab, findsOneWidget);
  await tester.pumpAndSettle();
  await tapAndSettle(
    find.byKey(const Key('progress_flat_barbell_press')),
    1500,
  );
  expect(find.byKey(const Key('estimate_card')), findsOneWidget);
  await tester.ensureVisible(find.byKey(const Key('estimate_card')));
  await tester.pumpAndSettle();
  await beat(tester, 2000);
}
