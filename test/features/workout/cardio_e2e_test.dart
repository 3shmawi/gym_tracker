import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/router/app_router.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_theme.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/workout/data/repositories/local_workout_repository.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../integration_test/flows/cardio_flow.dart';

/// The cardio demo from integration_test/app_test.dart, on the real router,
/// controllers and on-phone storage, without a device.
void main() {
  late SharedPreferences prefs;

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(1125, 2436)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          workoutRepositoryProvider.overrideWithValue(
            LocalWorkoutRepository(prefs),
          ),
          // Moves with the test's clock, so the stopwatch counts.
          clockProvider.overrideWithValue(tester.binding.clock.now),
        ],
        child: AppUi.testWrap(
          AppScreenScale(
            builder: (context) => MaterialApp.router(
              routerConfig: appRouter,
              theme: AppTheme.light,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    appRouter.go(AppRoutes.home);
  });

  testWidgets('cardio: two 5 km runs, the second a record', (tester) async {
    FeatureFlags.overrides[Flags.cardio] = true;
    addTearDown(FeatureFlags.overrides.clear);
    await pumpApp(tester);
    await cardioFlow(tester);

    final sessions =
        (await LocalWorkoutRepository(prefs).loadHistory()
                as Success<List<WorkoutSession>>)
            .value;
    final workouts = [
      for (final session in [
        ...sessions,
      ]..sort((a, b) => a.finishedAt.compareTo(b.finishedAt)))
        [for (final s in session.sets) (s.exerciseId, s.secs, s.meters)],
    ];
    expect(workouts, hasLength(2));
    expect(workouts.first.first.$1, 'treadmill');
    expect(workouts.first.first.$2, greaterThanOrEqualTo(3));
    expect(workouts.first.last, ('outdoor_run', 1860, 5000));
    expect(workouts.last, [('outdoor_run', 1780, 5000)]);
  });
}
