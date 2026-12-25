import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/features/workout/data/datasources/plan_templates.dart';
import 'package:gym_tracker/features/workout/data/repositories/local_workout_repository.dart';
import 'package:gym_tracker/features/workout/presentation/exercise_history_page.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/pump_app.dart';
import 'progress_samples.dart';

void main() {
  late LocalWorkoutRepository repo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    repo = LocalWorkoutRepository(await SharedPreferences.getInstance());
    await repo.savePlan(PlanTemplates.fiveDaySplit);
    for (final s in progressSessions) {
      await repo.saveSession(s);
    }
  });

  Future<void> pumpPage(WidgetTester tester, {required bool flag}) async {
    FeatureFlags.overrides[Flags.setEffort] = flag;
    addTearDown(FeatureFlags.overrides.clear);
    await tester.pumpApp(
      ProviderScope(
        overrides: [
          workoutRepositoryProvider.overrideWithValue(repo),
          clockProvider.overrideWithValue(() => progressNow),
        ],
        child: const ExerciseHistoryPage(exerciseId: 'close_grip_row'),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('set_effort on: the estimate cards', (tester) async {
    await pumpPage(tester, flag: true);
    expect(find.byKey(const Key('estimate_card')), findsOneWidget);
  });

  testWidgets('set_effort off: no estimate', (tester) async {
    await pumpPage(tester, flag: false);
    expect(find.byKey(const Key('history_list')), findsOneWidget);
    expect(find.byKey(const Key('estimate_card')), findsNothing);
    expect(find.byKey(const Key('estimate_how')), findsNothing);
  });
}
