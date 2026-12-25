import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show FutureProviderFamily;
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_plan.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_share.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_week.dart';
import 'package:gym_tracker/features/nutrition/domain/usecases/nutrition_week.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_providers.dart';

/// "Nutrition this week" for the check-in of a coach membership due on `due`,
/// from the phone. Null hides the card: flag off, no share, nothing to count,
/// or no storage.
final FutureProviderFamily<
  NutritionWeekCounts?,
  ({String membershipId, DateTime due})
>
nutritionCheckinWeekProvider = FutureProvider.autoDispose
    .family<NutritionWeekCounts?, ({String membershipId, DateTime due})>((
      ref,
      args,
    ) async {
      if (!ref.watch(nutritionEnabledProvider)) return null;
      final repo = ref.watch(nutritionRepositoryProvider);
      final sub = repo.changes.listen((_) => ref.invalidateSelf());
      ref.onDispose(() => unawaited(sub.cancel()));
      final id = args.membershipId;
      final share = await repo.share(id);
      if (share is! Success<NutritionShare?>) return null;
      final since = share.value?.since;
      if (since == null) return null;
      final period = nutritionCheckinPeriod(args.due, since);
      if (period == null) return null;
      final days = await repo.days(id, period.from, period.to);
      final plan = await repo.plan(id);
      if (days is! Success<List<NutritionDay>> ||
          plan is! Success<NutritionPlan?>) {
        return null;
      }
      return nutritionCheckinWeek(
        due: args.due,
        since: since,
        days: days.value,
        hasPlan: plan.value != null,
      );
    }, retry: (_, _) => null);
