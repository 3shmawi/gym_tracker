import 'package:flutter/foundation.dart' show listEquals;
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_meal.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_targets.dart';
import 'package:meta/meta.dart';

/// The targets that apply: the person's own ([membershipId] null) or a
/// coach's plan for their membership.
@immutable
class NutritionPlan {
  const new({
    required this.targets,
    required this.version,
    this.membershipId,
    this.note,
    this.seenVersion,
    this.meals = const [],
  });

  final String? membershipId;
  final NutritionTargets targets;

  /// The coach's note (own targets have none).
  final String? note;

  /// The coach's meals; empty = targets only.
  final List<NutritionMeal> meals;

  /// The account's version; 0 = own targets the account doesn't have.
  final int version;

  /// The version the person last saw; null = never seen.
  final int? seenVersion;

  bool get changedSinceSeen => seenVersion != null && version > seenVersion!;

  @override
  bool operator ==(Object other) =>
      other is NutritionPlan &&
      other.membershipId == membershipId &&
      other.targets == targets &&
      other.note == note &&
      listEquals(other.meals, meals) &&
      other.version == version &&
      other.seenVersion == seenVersion;

  @override
  int get hashCode => Object.hash(
    membershipId,
    targets,
    note,
    version,
    seenVersion,
    Object.hashAll(meals),
  );

  @override
  String toString() => 'NutritionPlan(version: $version)';
}
