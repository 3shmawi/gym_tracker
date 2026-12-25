import 'package:meta/meta.dart';

/// The person lets the coach of [membershipId] see their days from [since]
/// ('YYYY-MM-DD') on.
@immutable
class NutritionShare {
  const new({required this.membershipId, required this.since});

  final String membershipId;
  final String since;

  @override
  bool operator ==(Object other) =>
      other is NutritionShare &&
      other.membershipId == membershipId &&
      other.since == since;

  @override
  int get hashCode => Object.hash(membershipId, since);

  @override
  String toString() => 'NutritionShare($membershipId, since: $since)';
}
