import 'package:flutter/foundation.dart' show listEquals;
import 'package:meta/meta.dart';

/// The server's limits of a plan's meals (`private.nutrition_meals_ok`,
/// migration 0070).
abstract final class NutritionMealRules {
  static const maxMeals = 8;
  static const maxOptions = 6;
  static const maxName = 60;
  static const maxFoods = 300;

  static final _id = RegExp(r'^[a-z0-9]{1,16}$');

  /// The id of a meal or an option.
  static bool isId(Object? id) => id is String && _id.hasMatch(id);

  /// The ticks of one day: meal id → option id, at most [total] of them.
  /// Both given or both null.
  static bool areTicks(Map<String, String>? meals, int? total) {
    if (meals == null || total == null) return meals == null && total == null;
    return total >= 1 &&
        total <= maxMeals &&
        meals.length <= total &&
        meals.entries.every((e) => isId(e.key) && isId(e.value));
  }
}

/// The grams of one option; all three or none.
@immutable
class NutritionMacros {
  const new({required this.protein, required this.carbs, required this.fat});

  final int protein;
  final int carbs;
  final int fat;

  int get kcal => 4 * protein + 4 * carbs + 9 * fat;

  /// [kcal] as shown: to the nearest 10.
  int get shownKcal => ((kcal + 5) ~/ 10) * 10;

  @override
  bool operator ==(Object other) =>
      other is NutritionMacros &&
      other.protein == protein &&
      other.carbs == carbs &&
      other.fat == fat;

  @override
  int get hashCode => Object.hash(protein, carbs, fat);

  /// No numbers: they are health data.
  @override
  String toString() => 'NutritionMacros';
}

/// One way to eat a meal, as the coach wrote it.
@immutable
class NutritionOption {
  const new({required this.id, required this.name, this.foods, this.macros});

  final String id;
  final String name;
  final String? foods;
  final NutritionMacros? macros;

  @override
  bool operator ==(Object other) =>
      other is NutritionOption &&
      other.id == id &&
      other.name == name &&
      other.foods == foods &&
      other.macros == macros;

  @override
  int get hashCode => Object.hash(id, name, foods, macros);

  @override
  String toString() => 'NutritionOption';
}

/// A meal of the coach's plan, with at least one option.
@immutable
class NutritionMeal {
  const new({required this.id, required this.name, required this.options});

  final String id;
  final String name;
  final List<NutritionOption> options;

  /// The option [optionId] names, else the first one.
  NutritionOption optionFor(String? optionId) =>
      options.where((o) => o.id == optionId).firstOrNull ?? options.first;

  @override
  bool operator ==(Object other) =>
      other is NutritionMeal &&
      other.id == id &&
      other.name == name &&
      listEquals(other.options, options);

  @override
  int get hashCode => Object.hash(id, name, Object.hashAll(options));

  @override
  String toString() => 'NutritionMeal';
}
