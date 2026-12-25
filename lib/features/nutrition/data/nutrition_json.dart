import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_targets.dart';

/// The JSON of a plan body: `{"targets": {protein_g, carbs_g, fat_g,
/// water_ml?}, "note"?}` (migration 0068). Unknown keys are ignored.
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

/// The targets and note of a body, or null when it breaks the rules.
({NutritionTargets targets, String? note})? parseBody(Object? body) {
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
  return (targets: targets, note: note is String ? note : null);
}
