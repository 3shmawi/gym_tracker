import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym/presentation/gym_sync.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_plan.dart';
import 'package:gym_tracker/features/nutrition/domain/usecases/nutrition_dates.dart';
import 'package:gym_tracker/features/nutrition/domain/usecases/nutrition_meals.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_providers.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';

/// What the home card says about today. No target numbers: "Hide calories"
/// has nothing to hide here.
@immutable
class NutritionHome {
  const new({
    required this.hasTargets,
    this.answer,
    this.waterMl,
    this.mealsDone,
    this.mealsTotal,
  });

  /// False: the person trains alone and has set nothing yet.
  final bool hasTargets;
  final NutritionAnswer? answer;
  final int? waterMl;

  /// "2 of 4 meals", for a plan with meals; both null otherwise, and for a
  /// day the one answer says better (not followed, or answered without
  /// ticks).
  final int? mealsDone;
  final int? mealsTotal;
}

/// The home card; null hides it (flag off, a gym's space, a coach with no
/// plan, no storage).
final FutureProvider<NutritionHome?> nutritionHomeProvider =
    FutureProvider.autoDispose<NutritionHome?>((ref) async {
      if (!ref.watch(nutritionEnabledProvider)) return null;
      final repo = ref.watch(nutritionRepositoryProvider);
      final sub = repo.changes.listen((_) => ref.invalidateSelf());
      ref.onDispose(() => unawaited(sub.cancel()));
      // Back to the front, maybe on another day: "today" is read again.
      final lifecycle = AppLifecycleListener(onResume: ref.invalidateSelf);
      ref.onDispose(lifecycle.dispose);
      // Until the gyms are read, a coach's client would look alone.
      final gyms = ref.watch(gymControllerProvider);
      if (gyms.isLoading && !gyms.hasValue) return null;
      final membership = ref.watch(activeMembershipProvider);
      if (membership != null && !membership.gym.isCoach) return null;
      final source = membership != null && membership.isActive
          ? membership.id
          : null;
      final now = ref.watch(clockProvider)().toLocal();
      final plan = await repo.plan(source);
      if (plan is! Success<NutritionPlan?>) return null;
      if (plan.value == null) {
        return source == null ? const NutritionHome(hasTargets: false) : null;
      }
      final day = await repo.day(source, nutritionDayOf(now));
      final today = day is Success<NutritionDay?> ? day.value : null;
      final meals = plan.value!.meals;
      final byMeals =
          meals.isNotEmpty &&
          today?.answer != NutritionAnswer.notFollowed &&
          (today?.meals != null || today?.answer == null);
      return NutritionHome(
        hasTargets: true,
        answer: today?.answer,
        waterMl: today?.waterMl,
        mealsDone: byMeals ? ticksInPlan(today?.meals, meals).length : null,
        mealsTotal: byMeals ? meals.length : null,
      );
    }, retry: (_, _) => null);
