import 'package:meta/meta.dart';

/// Why targets can't be used: a number out of range, or too few or too many
/// calories in total.
enum NutritionTargetsProblem { protein, carbs, fat, water, low, high }

/// Daily targets. Calories are never stored: they follow from the grams
/// (the same limits as `private.nutrition_problem`, migration 0068).
@immutable
class NutritionTargets {
  const new({
    required this.protein,
    required this.carbs,
    required this.fat,
    this.waterMl,
  });

  static const maxProtein = 1000;
  static const maxCarbs = 1000;
  static const maxFat = 400;
  static const maxWaterMl = 10000;
  static const minKcal = 1200;
  static const maxKcal = 6000;

  /// Grams.
  final int protein;
  final int carbs;
  final int fat;

  /// Null = no water target.
  final int? waterMl;

  int get kcal => 4 * protein + 4 * carbs + 9 * fat;

  /// [kcal] as shown: to the nearest 10.
  int get shownKcal => ((kcal + 5) ~/ 10) * 10;

  NutritionTargetsProblem? get problem {
    if (protein < 0 || protein > maxProtein) {
      return NutritionTargetsProblem.protein;
    }
    if (carbs < 0 || carbs > maxCarbs) return NutritionTargetsProblem.carbs;
    if (fat < 0 || fat > maxFat) return NutritionTargetsProblem.fat;
    if (waterMl case final water? when water < 0 || water > maxWaterMl) {
      return NutritionTargetsProblem.water;
    }
    if (kcal < minKcal) return NutritionTargetsProblem.low;
    if (kcal > maxKcal) return NutritionTargetsProblem.high;
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is NutritionTargets &&
      other.protein == protein &&
      other.carbs == carbs &&
      other.fat == fat &&
      other.waterMl == waterMl;

  @override
  int get hashCode => Object.hash(protein, carbs, fat, waterMl);

  /// No numbers: they are health data.
  @override
  String toString() => 'NutritionTargets';
}
