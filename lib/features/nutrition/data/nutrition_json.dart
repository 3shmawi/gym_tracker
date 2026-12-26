import 'package:gym_tracker/core/text/plain_text.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_meal.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_targets.dart';

/// The JSON of a plan body: `{"targets": {protein_g, carbs_g, fat_g,
/// water_ml?}, "note"?, "meals"?}` (migrations 0068 and 0070). Unknown keys
/// are ignored.
Map<String, Object?> targetsBody(NutritionTargets t) => {
  'targets': {
    'protein_g': t.protein,
    'carbs_g': t.carbs,
    'fat_g': t.fat,
    if (t.waterMl != null) 'water_ml': t.waterMl,
  },
};

/// A whole number, or null (also for a fraction, text or infinity).
int? wholeNumber(Object? v) =>
    v is num && v.isFinite && v == v.roundToDouble() ? v.toInt() : null;

/// Trimmed plain text of 1..[max] characters; new lines only with [lines]
/// (`private.nutrition_text_ok`).
String? _text(Object? v, int max, {bool lines = false}) =>
    v is String &&
        PlainText.isValidUpTo(v, max) &&
        v == v.trim() &&
        (lines || !v.contains('\n'))
    ? v
    : null;

NutritionOption? _option(Object? v) {
  if (v is! Map) return null;
  final id = v['id'];
  final name = _text(v['name'], NutritionMealRules.maxName);
  if (!NutritionMealRules.isId(id) || name == null) return null;
  final foods = _text(v['foods'], NutritionMealRules.maxFoods, lines: true);
  if (v.containsKey('foods') && foods == null) return null;
  NutritionMacros? macros;
  if (['protein_g', 'carbs_g', 'fat_g'].any(v.containsKey)) {
    int? grams(String key, int max) {
      final g = wholeNumber(v[key]);
      return g != null && g >= 0 && g <= max ? g : null;
    }

    final protein = grams('protein_g', NutritionTargets.maxProtein);
    final carbs = grams('carbs_g', NutritionTargets.maxCarbs);
    final fat = grams('fat_g', NutritionTargets.maxFat);
    if (protein == null || carbs == null || fat == null) return null;
    macros = NutritionMacros(protein: protein, carbs: carbs, fat: fat);
  }
  return NutritionOption(
    id: id! as String,
    name: name,
    foods: foods,
    macros: macros,
  );
}

NutritionMeal? _meal(Object? v) {
  if (v is! Map) return null;
  final id = v['id'];
  final name = _text(v['name'], NutritionMealRules.maxName);
  final list = v['options'];
  if (!NutritionMealRules.isId(id) ||
      name == null ||
      list is! List ||
      list.isEmpty ||
      list.length > NutritionMealRules.maxOptions) {
    return null;
  }
  final options = [for (final o in list) ?_option(o)];
  if (options.length != list.length ||
      {for (final o in options) o.id}.length != options.length) {
    return null;
  }
  return NutritionMeal(
    id: id! as String,
    name: name,
    options: List.unmodifiable(options),
  );
}

/// The meals of a body with the server's limits. One broken meal or option
/// drops them all: the plan is then targets only.
List<NutritionMeal> parseMeals(Object? v) {
  if (v is! List || v.length > NutritionMealRules.maxMeals) return const [];
  final meals = [for (final m in v) ?_meal(m)];
  if (meals.length != v.length ||
      {for (final m in meals) m.id}.length != meals.length) {
    return const [];
  }
  return List.unmodifiable(meals);
}

/// The targets, note and meals of a body, or null when the targets break the
/// rules.
({NutritionTargets targets, String? note, List<NutritionMeal> meals})?
parseBody(Object? body) {
  if (body is! Map) return null;
  final t = body['targets'];
  if (t is! Map) return null;
  final protein = wholeNumber(t['protein_g']);
  final carbs = wholeNumber(t['carbs_g']);
  final fat = wholeNumber(t['fat_g']);
  if (protein == null || carbs == null || fat == null) return null;
  final water = wholeNumber(t['water_ml']);
  if (water == null && t['water_ml'] != null) return null;
  final targets = NutritionTargets(
    protein: protein,
    carbs: carbs,
    fat: fat,
    waterMl: water,
  );
  if (targets.problem != null) return null;
  final note = body['note'];
  return (
    targets: targets,
    note: note is String ? note : null,
    meals: parseMeals(body['meals']),
  );
}
