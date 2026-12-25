import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/features/nutrition/domain/repositories/nutrition_repositories.dart';
import 'package:gym_tracker/features/nutrition/domain/usecases/set_nutrition_share.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';

/// Nutrition on this phone; unavailable (every call fails) when the database
/// didn't open. Override in tests. A save here is sent by the sync.
final nutritionRepositoryProvider = Provider<NutritionRepository>(
  (ref) => Dependencies.nutritionRepository,
);

/// What waits to be sent, the pull cursor and the cached plans and shares.
final nutritionQueueProvider = Provider<NutritionQueue>(
  (ref) => Dependencies.nutritionQueue,
);

final nutritionRemoteProvider = Provider<NutritionRemote>(
  (ref) => Dependencies.nutritionRemote,
);

/// Turns sharing with a coach on or off (the caller then nudges the sync).
final setNutritionShareProvider = Provider<SetNutritionShare>(
  (ref) => SetNutritionShare(
    ref.watch(nutritionRemoteProvider),
    ref.watch(nutritionQueueProvider),
    now: ref.watch(clockProvider),
  ),
);
