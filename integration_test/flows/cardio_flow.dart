import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/demo.dart';

/// Cardio (docs/designs/cardio_logging.md), with the `cardio` flag on: a day
/// with the treadmill and an outdoor run from the library; the treadmill is
/// timed with the stopwatch and the run's 31:00 is typed against its 5 km.
/// Then the day is trained again and the run takes 29:40: the finish sheet
/// shows the record and the run's history "1:20 faster". Starts on "No plan
/// yet"; ends on that history. Shared by the device demo (integration_test/app_test.dart) and the
/// device-free run (test/features/workout/cardio_e2e_test.dart).
Future<void> cardioFlow(WidgetTester tester) async {
  Future<void> tapAndSettle(Finder finder, [int pause = 900]) async {
    await tester.ensureVisible(finder.first);
    await tester.pumpAndSettle();
    await tester.tap(finder.hitTestable().first);
    await tester.pumpAndSettle();
    await beat(tester, pause);
  }

  Future<void> add(String id, String search) async {
    await tapAndSettle(find.byKey(const Key('plan_add_exercise')));
    await tapAndSettle(find.byKey(const Key('add_from_library')));
    await tester.enterText(find.byKey(const Key('library_search')), search);
    await tester.pumpAndSettle();
    await beat(tester);
    await tapAndSettle(find.byKey(Key('library_add_$id')));
    await tapAndSettle(find.byTooltip('Back'), 700);
  }

  Finder field(String key) => find.descendant(
    of: find.byKey(Key(key)),
    matching: find.byType(EditableText),
  );

  // A day with two cardio exercises.
  await tapAndSettle(find.byKey(const Key('build_plan_button')), 1200);
  await tapAndSettle(find.byKey(const Key('plan_add_first_day')));
  await tester.enterText(find.byKey(const Key('plan_name_en')), 'Cardio');
  await tester.pump();
  await beat(tester, 600);
  await tapAndSettle(find.byKey(const Key('plan_name_save')));
  await add('treadmill', 'treadmill');
  await add('outdoor_run', 'outdoor run');
  await tapAndSettle(find.byTooltip('Back'));
  await tapAndSettle(find.byTooltip('Back'), 1200);

  // The treadmill, on the stopwatch.
  await tapAndSettle(find.byKey(const Key('home_start_button')), 1500);
  await tapAndSettle(find.byKey(const Key('cardio_timer_button')));
  await tester.pump(const Duration(seconds: 3));
  await tapAndSettle(find.byKey(const Key('cardio_timer_button')), 1200);
  await tapAndSettle(find.byKey(const Key('log_set_button')), 1200);
  await tapAndSettle(find.byKey(const Key('rest_skip')));

  // 5 km is filled in from the plan; type the time and log it.
  Future<void> run(String minutes, String seconds) async {
    await tapAndSettle(find.byKey(const Key('cardio_time_tile')));
    await tester.enterText(field('cardio_m'), minutes);
    await tester.enterText(field('cardio_s'), seconds);
    await tester.pumpAndSettle();
    await beat(tester);
    await tapAndSettle(find.byKey(const Key('cardio_value_save')));
    await tapAndSettle(find.byKey(const Key('log_set_button')), 1500);
  }

  Future<void> finish() async {
    await tapAndSettle(find.byKey(const Key('workout_finish_menu')), 1500);
    await tapAndSettle(find.byKey(const Key('finish_confirm')), 1500);
  }

  await run('31', '00');
  await finish();

  // Again, only the run, and quicker: a record.
  await tapAndSettle(find.byKey(const Key('home_start_button')), 1200);
  await tapAndSettle(find.byKey(const Key('start_again_confirm')), 1500);
  await tapAndSettle(find.byKey(const Key('exercise_line_outdoor_run')));
  await run('29', '40');
  await tapAndSettle(find.byKey(const Key('workout_finish_menu')), 2000);
  expect(find.text('New record'), findsOneWidget);
  await tapAndSettle(find.byKey(const Key('finish_confirm')), 1500);

  // Done today → the run's history: faster than the time before.
  await tapAndSettle(find.byKey(const Key('done_today_outdoor_run')), 1500);
  expect(
    find.byWidgetPredicate(
      (w) =>
          w is Text &&
          (w.data ?? '').contains('1:20') &&
          (w.data ?? '').contains('faster'),
    ),
    findsWidgets,
  );
  await beat(tester, 1500);
}
