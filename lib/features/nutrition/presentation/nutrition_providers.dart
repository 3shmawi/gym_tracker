import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/features/nutrition/domain/repositories/nutrition_repositories.dart';
import 'package:gym_tracker/features/nutrition/domain/usecases/set_nutrition_share.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';

/// Whether nutrition shows at all (`Flags.nutrition`): the home card, the
/// screens and the switch on the coach's card. Starts from the answer kept on
/// the phone (no flicker), then asks PostHog once and remembers what it said.
/// Sync never depends on it.
final nutritionEnabledProvider = NotifierProvider<NutritionFlag, bool>(
  NutritionFlag.new,
);

class NutritionFlag extends Notifier<bool> {
  @override
  bool build() {
    unawaited(_refresh());
    return Dependencies.flagCache.read(Flags.nutrition) ?? false;
  }

  Future<void> _refresh() async {
    final bool enabled;
    try {
      enabled = await FeatureFlags.isEnabled(Flags.nutrition);
    } on Object {
      return; // Keep the last known answer.
    }
    if (!ref.mounted) return;
    await Dependencies.flagCache.write(Flags.nutrition, value: enabled);
    if (ref.mounted && state != enabled) state = enabled;
  }
}

/// The memberships the share question was shown for in this run of the app
/// (swiped away, it asks again at the next start).
final nutritionAskedThisRunProvider = Provider<Set<String>>((ref) => {});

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
