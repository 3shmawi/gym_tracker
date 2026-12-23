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

  testWidgets('cardio: time the treadmill, type a 5 km run, see it', (
    tester,
  ) async {
    FeatureFlags.overrides[Flags.cardio] = true;
    addTearDown(FeatureFlags.overrides.clear);
    await pumpApp(tester);
    await cardioFlow(tester);

    final sets = [
      for (final s
          in (await LocalWorkoutRepository(prefs).loadHistory()
                  as Success<List<WorkoutSession>>)
              .value
              .single
              .sets)
        (s.exerciseId, s.secs, s.meters),
    ];
    expect(sets.first.$1, 'treadmill');
    expect(sets.first.$2, greaterThanOrEqualTo(3));
    expect(sets.last, ('outdoor_run', 1780, 5000));
  });
}
