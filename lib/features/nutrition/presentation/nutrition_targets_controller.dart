import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_plan.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_targets.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_providers.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_sync.dart';

/// What the editor starts from.
@immutable
class NutritionTargetsData {
  const new({this.targets, this.adult = false});

  final NutritionTargets? targets;

  /// "I'm 18 or older" was confirmed before.
  final bool adult;
}

final AsyncNotifierProvider<NutritionTargetsController, NutritionTargetsData>
nutritionTargetsControllerProvider =
    AsyncNotifierProvider.autoDispose<
      NutritionTargetsController,
      NutritionTargetsData
    >(NutritionTargetsController.new, retry: (_, _) => null);

class NutritionTargetsController extends AsyncNotifier<NutritionTargetsData> {
  @override
  Future<NutritionTargetsData> build() async {
    final repo = ref.read(nutritionRepositoryProvider);
    final plan = await repo.plan(null);
    final adult = await repo.adultConfirmed();
    return NutritionTargetsData(
      targets: switch (plan) {
        Success<NutritionPlan?>(:final value) => value?.targets,
        Failed(:final failure) => throw failure,
      },
      adult: switch (adult) {
        Success(:final value) => value,
        Failed(:final failure) => throw failure,
      },
    );
  }

  Future<void> retry() async {
    ref.invalidateSelf();
    try {
      await future;
    } on Object {
      // The screen shows the error again.
    }
  }

  /// Saves the person's own targets (they confirmed they are an adult).
  Future<AppFailure?> save(NutritionTargets targets) async {
    final repo = ref.read(nutritionRepositoryProvider);
    final sync = ref.read(nutritionSyncProvider);
    if (await repo.setAdultConfirmed() case Failed(:final failure)) {
      return failure;
    }
    if (await repo.saveOwnTargets(targets) case Failed(:final failure)) {
      return failure;
    }
    unawaited(Analytics.capture('nutrition_targets_saved', {'own': true}));
    sync.nudge();
    return null;
  }
}
