import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/router/app_router.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_theme.dart';
import 'package:gym_tracker/features/workout/data/repositories/local_workout_repository.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/features/workout/presentation/workout_pill_host.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../integration_test/flows/set_effort_flow.dart';
import '../../flutter_test_config.dart';

/// The effort and warm-up demo from integration_test/app_test.dart, on the real router,
/// controllers and on-phone storage, without a device.
void main() {
  late SharedPreferences prefs;

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view
      ..devicePixelRatio = 3
      ..physicalSize = const Size(402, 874) * 3
      ..padding = const FakeViewPadding(top: 62 * 3, bottom: 34 * 3)
      ..viewPadding = const FakeViewPadding(top: 62 * 3, bottom: 34 * 3);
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
        // Laid out as on an iPhone: the glass bar, the app's fonts and the
        // floating pill, which covers the top of a new screen at first.
        child: AppScreenScale(
          builder: (context) => MaterialApp.router(
            routerConfig: appRouter,
            builder: (_, child) => WorkoutPillHost(child: child!),
            theme: AppTheme.light,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  setUpAll(loadAppFonts);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    appRouter.go(AppRoutes.home);
  });

  testWidgets('a warm-up does not count; reps left are kept', (tester) async {
    FeatureFlags.overrides[Flags.setEffort] = true;
    addTearDown(FeatureFlags.overrides.clear);
    await pumpApp(tester);
    await setEffortFlow(tester);

    final session =
        (await LocalWorkoutRepository(prefs).loadHistory()
                as Success<List<WorkoutSession>>)
            .value
            .single;
    expect(
      [for (final s in session.sets) (s.weight, s.reps, s.warmup, s.rir)],
      [(20, 10, true, null), (40, 8, false, 2), (40, 8, false, 1)],
    );
  });
}
