import 'package:flutter/foundation.dart' show mapEquals;
import 'package:meta/meta.dart';

/// The one answer of a day.
enum NutritionAnswer {
  followed('followed'),
  partly('partly'),
  notFollowed('not_followed');

  new(this.wire);

  /// The server's word.
  final String wire;

  static NutritionAnswer? fromWire(Object? word) {
    for (final answer in values) {
      if (answer.wire == word) return answer;
    }
    return null;
  }
}

/// One day of one source: a coaching membership, or the person's own targets
/// ([membershipId] null). Without an answer and without water it is "not
/// logged", never "not followed".
@immutable
class NutritionDay {
  const new({
    required this.day,
    required this.updatedAt,
    this.membershipId,
    this.answer,
    this.waterMl,
    this.planVersion,
    this.meals,
    this.mealsTotal,
  });

  /// The most water one day can hold.
  static const maxWaterMl = 20000;

  final String? membershipId;

  /// The phone's calendar date, 'YYYY-MM-DD'.
  final String day;
  final NutritionAnswer? answer;
  final int? waterMl;

  /// The plan version the day was answered against.
  final int? planVersion;

  /// The ticked meals (meal id → option id) of a coach's plan with meals, and
  /// how many meals the plan had. Both or neither; an empty map is "nothing
  /// ticked", null is a day that never had ticks.
  final Map<String, String>? meals;
  final int? mealsTotal;

  /// UTC.
  final DateTime updatedAt;

  bool get isEmpty =>
      answer == null && waterMl == null && (meals?.isEmpty ?? true);

  @override
  bool operator ==(Object other) =>
      other is NutritionDay &&
      other.membershipId == membershipId &&
      other.day == day &&
      other.answer == answer &&
      other.waterMl == waterMl &&
      other.planVersion == planVersion &&
      mapEquals(other.meals, meals) &&
      other.mealsTotal == mealsTotal &&
      other.updatedAt == updatedAt;

  @override
  int get hashCode => Object.hash(
    membershipId,
    day,
    answer,
    waterMl,
    planVersion,
    mealsTotal,
    updatedAt,
  );

  /// No answer and no water: they are health data.
  @override
  String toString() => 'NutritionDay';
}
