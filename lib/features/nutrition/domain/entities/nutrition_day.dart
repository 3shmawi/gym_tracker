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

  /// UTC.
  final DateTime updatedAt;

  bool get isEmpty => answer == null && waterMl == null;

  @override
  bool operator ==(Object other) =>
      other is NutritionDay &&
      other.membershipId == membershipId &&
      other.day == day &&
      other.answer == answer &&
      other.waterMl == waterMl &&
      other.planVersion == planVersion &&
      other.updatedAt == updatedAt;

  @override
  int get hashCode =>
      Object.hash(membershipId, day, answer, waterMl, planVersion, updatedAt);

  /// No answer and no water: they are health data.
  @override
  String toString() => 'NutritionDay';
}
