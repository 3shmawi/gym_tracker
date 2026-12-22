import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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

import '../../../integration_test/flows/coach_note_flow.dart';

/// The coach's note demo from integration_test/app_test.dart, on the real
/// router, controllers and on-phone storage, without a device.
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
          clockProvider.overrideWithValue(() => DateTime(2026, 11, 2, 18)),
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
    // The plan as a sync leaves it on the phone: no server here.
    await LocalWorkoutRepository(prefs).savePlan(coachNotePlan());
    appRouter.go(AppRoutes.home);
  });

  testWidgets('the note in the plan and the workout, offline too', (
    tester,
  ) async {
    await pumpApp(tester);
    await coachNoteFlow(tester);

    final sessions = await LocalWorkoutRepository(prefs).loadHistory();
    final set = (sessions as Success<List<WorkoutSession>>).value.single.sets;
    expect((set.single.weight, set.single.reps), (30.0, 12));
  });
}
