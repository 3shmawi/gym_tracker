import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/router/app_router.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_theme.dart';
import 'package:gym_tracker/core/ui/app_toast.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_catalog.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_role.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_catalog_repository.dart';
import 'package:gym_tracker/features/gym/presentation/gym_catalog_providers.dart';
import 'package:gym_tracker/features/gym/presentation/gym_sync.dart';
import 'package:gym_tracker/features/video/presentation/mini_player_host.dart';
import 'package:gym_tracker/features/workout/data/datasources/plan_templates.dart';
import 'package:gym_tracker/features/workout/data/repositories/local_workout_repository.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/gym_fakes.dart';
import '../../../helpers/gym_logo_fakes.dart';

/// The picker with the gym's own sections (`gym_exercise_sections`) on the
/// real router, controllers and on-phone storage.
void main() {
  late SharedPreferences prefs;

  Future<void> pumpApp(
    WidgetTester tester, {
    String at = '/plan/day-3',
    List<Override> overrides = const [],
  }) async {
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
          ...overrides,
        ],
        child: AppUi.testWrap(
          AppScreenScale(
            builder: (context) => MaterialApp.router(
              routerConfig: appRouter,
              theme: AppTheme.light,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (context, child) => MiniPlayerHost(child: child!),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    appRouter.go(at);
    await tester.pumpAndSettle();
  }

  WorkoutPlan savedPlan() => WorkoutPlan.fromJson(
    jsonDecode(prefs.getString(LocalWorkoutRepository.planKey)!)
        as Map<String, Object?>,
  );

  List<String> idsOf(String dayId) => [
    for (final e in savedPlan().dayById(dayId)!.exercises) e.id,
  ];

  const section = '11111111-1111-4111-8111-111111111111';

  GymCatalog catalog() => GymCatalog.fromRows(
    sections: const [
      {
        'id': section,
        'parent_id': null,
        'name_ar': 'إحماء',
        'name_en': 'Warm-up',
        'position': 1,
      },
    ],
    exercises: const [
      {
        'id': 'gx_jog0001',
        'section_id': section,
        'name_ar': 'جري خفيف',
        'name_en': 'Easy jog',
        'sets': 2,
        'reps': 20,
        'rest_seconds': 45,
        'step': 5,
        'unit': 'seconds',
        'position': 1,
        'archived_at': null,
      },
    ],
    placements: const [
      {'exercise_id': 'pec_deck', 'section_id': null, 'hidden': true},
    ],
  );

  List<Override> gym({GymCatalogRepository? repo}) => [
    activeMembershipProvider.overrideWith(
      (ref) => member(role: GymRole.owner, gymId: gymA),
    ),
    gymCatalogRepositoryProvider.overrideWithValue(
      repo ?? _Catalog(Success(catalog())),
    ),
  ];

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      LocalWorkoutRepository.planKey: jsonEncode(
        PlanTemplates.fiveDaySplit.toJson(),
      ),
    });
    prefs = await SharedPreferences.getInstance();
    FeatureFlags.overrides[Flags.gymExerciseSections] = true;
    appRouter.go(AppRoutes.home);
  });

  tearDown(() {
    FeatureFlags.overrides.clear();
    AppToast.dismiss();
  });

  Future<void> openLibraryFromDay(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('plan_add_exercise')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add_from_library')));
    await tester.pumpAndSettle();
    expect(find.text('Exercise library'), findsOneWidget);
  }

  testWidgets('plan day → library → add the gym exercise: its targets', (
    tester,
  ) async {
    await pumpApp(tester, overrides: gym());
    await openLibraryFromDay(tester);
    expect(find.text('Warm-up'), findsOneWidget);
    expect(find.text('Easy jog'), findsOneWidget);

    await tester.tap(find.byKey(const Key('gym_add_gx_jog0001')));
    await tester.pumpAndSettle();

    final added = savedPlan().dayById('day-3')!.exercises.last;
    expect(added.id, 'gx_jog0001');
    expect(added.name.en, 'Easy jog');
    expect(added.name.ar, 'جري خفيف');
    expect(added.targetSets, 2);
    expect(added.targetReps, 20);
    expect(added.restSeconds, 45);
    expect(added.weightStep, 5.0);
    expect(added.unit, ExerciseUnit.seconds);
    expect(find.byKey(const Key('gym_add_gx_jog0001')), findsNothing);
  });

  testWidgets('a search finds the gym exercise, by either language', (
    tester,
  ) async {
    await pumpApp(tester, overrides: gym());
    await openLibraryFromDay(tester);
    await tester.enterText(find.byKey(const Key('library_search')), 'jog');
    await tester.pumpAndSettle();
    expect(find.text('Your gym'), findsOneWidget);
    expect(
      find.text('Warm-up'),
      findsNothing,
      reason: 'groups only unfiltered',
    );
    await tester.enterText(find.byKey(const Key('library_search')), 'جري');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('gym_row_gx_jog0001')), findsOneWidget);
    await tester.tap(find.byKey(const Key('gym_add_gx_jog0001')));
    await tester.pumpAndSettle();
    expect(idsOf('day-3'), contains('gx_jog0001'));
  });

  testWidgets('a library exercise the gym hid is gone, even from search', (
    tester,
  ) async {
    await pumpApp(tester, overrides: gym());
    await openLibraryFromDay(tester);
    await tester.enterText(find.byKey(const Key('library_search')), 'pec deck');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library_row_pec_deck')), findsNothing);
  });

  testWidgets('flag off: the library as it was', (tester) async {
    FeatureFlags.overrides[Flags.gymExerciseSections] = false;
    await pumpApp(tester, overrides: gym());
    await openLibraryFromDay(tester);
    expect(find.text('Warm-up'), findsNothing);
    await tester.enterText(find.byKey(const Key('library_search')), 'pec deck');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library_row_pec_deck')), findsOneWidget);
  });

  testWidgets('catalog failed: the library as it was', (tester) async {
    await pumpApp(
      tester,
      overrides: gym(repo: const _Catalog(Failed(NetworkFailure()))),
    );
    await openLibraryFromDay(tester);
    expect(find.text('Warm-up'), findsNothing);
    await tester.enterText(find.byKey(const Key('library_search')), 'pec deck');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library_row_pec_deck')), findsOneWidget);
  });

  testWidgets('solo (no gym): the library as it was', (tester) async {
    await pumpApp(
      tester,
      overrides: [
        gymCatalogRepositoryProvider.overrideWithValue(
          _Catalog(Success(catalog())),
        ),
      ],
    );
    await openLibraryFromDay(tester);
    expect(find.text('Warm-up'), findsNothing);
  });
}

class _Catalog implements GymCatalogRepository {
  const new(this.result);

  final Result<GymCatalog> result;

  @override
  Future<Result<GymCatalog>> load(String gymId) async => result;
}
