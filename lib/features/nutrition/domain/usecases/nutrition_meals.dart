import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_meal.dart';

/// A day's answer from its ticks, the server's rule (migration 0070): all
/// meals = followed, some = partly, none = no answer. "Not followed" is the
/// person's own choice and never comes from here.
NutritionAnswer? answerFromTicks(int ticked, int total) {
  if (ticked <= 0) return null;
  return ticked >= total ? NutritionAnswer.followed : NutritionAnswer.partly;
}

/// The ticks of [ticks] whose meal is in [meals] (the current plan).
Map<String, String> ticksInPlan(
  Map<String, String>? ticks,
  List<NutritionMeal> meals,
) => {for (final meal in meals) meal.id: ?ticks?[meal.id]};
