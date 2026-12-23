import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/demo.dart';

/// Cardio (docs/designs/cardio_logging.md), with the `cardio` flag on: a day
/// with the treadmill and an outdoor run from the library; the treadmill is
/// timed with the stopwatch, the run's 29:40 is typed against its 5 km, and
/// both show on the run's history. Starts on "No plan yet"; ends on that
/// history. Shared by the device demo (integration_test/app_test.dart) and the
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

  // The run: 5 km is filled in from the plan; type the time.
  await tapAndSettle(find.byKey(const Key('cardio_time_tile')));
  await tester.enterText(field('cardio_m'), '29');
  await tester.enterText(field('cardio_s'), '40');
  await tester.pumpAndSettle();
  await beat(tester);
  await tapAndSettle(find.byKey(const Key('cardio_value_save')));
  await tapAndSettle(find.byKey(const Key('log_set_button')), 1500);

  await tapAndSettle(find.byKey(const Key('workout_finish_menu')), 1200);
  await tapAndSettle(find.byKey(const Key('finish_confirm')), 1500);

  // Done today → the run's history.
  await tapAndSettle(find.byKey(const Key('done_today_outdoor_run')), 1500);
  expect(
    find.byWidgetPredicate(
      (w) =>
          w is Text &&
          (w.data ?? '').contains('29:40') &&
          (w.data ?? '').contains('km'),
    ),
    findsOneWidget,
  );
  await beat(tester, 1500);
}
