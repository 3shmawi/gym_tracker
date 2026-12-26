import 'package:meta/meta.dart';

/// How the 7 days before a check-in day went: day counts only, no amounts,
/// meals or water.
@immutable
class NutritionWeekCounts {
  const new({
    required this.followed,
    required this.partly,
    required this.notFollowed,
    required this.notLogged,
  });

  /// Reads `coach_checkins.nutrition` (`{v: 1, followed, partly,
  /// not_followed, not_logged}`, migration 0070). Null for anything else.
  static NutritionWeekCounts? tryFromJson(Object? json) {
    if (json is! Map || json['v'] != 1) return null;
    int? count(String key) {
      final v = json[key];
      return v is num && v >= 0 && v <= 7 && v == v.truncate()
          ? v.toInt()
          : null;
    }

    final followed = count('followed');
    final partly = count('partly');
    final notFollowed = count('not_followed');
    final notLogged = count('not_logged');
    if (followed == null ||
        partly == null ||
        notFollowed == null ||
        notLogged == null ||
        followed + partly + notFollowed + notLogged > 7) {
      return null;
    }
    return NutritionWeekCounts(
      followed: followed,
      partly: partly,
      notFollowed: notFollowed,
      notLogged: notLogged,
    );
  }

  final int followed;
  final int partly;
  final int notFollowed;
  final int notLogged;

  @override
  bool operator ==(Object other) =>
      other is NutritionWeekCounts &&
      other.followed == followed &&
      other.partly == partly &&
      other.notFollowed == notFollowed &&
      other.notLogged == notLogged;

  @override
  int get hashCode => Object.hash(followed, partly, notFollowed, notLogged);

  @override
  String toString() => 'NutritionWeekCounts';
}
