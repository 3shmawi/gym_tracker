import 'package:meta/meta.dart';

/// The member shares their body data with a gym (their trainee membership).
@immutable
class BodyShare {
  const new({required this.membershipId, required this.photos});

  final String membershipId;
  final bool photos;

  @override
  bool operator ==(Object other) =>
      other is BodyShare &&
      other.membershipId == membershipId &&
      other.photos == photos;

  @override
  int get hashCode => Object.hash(membershipId, photos);

  @override
  String toString() => 'BodyShare($membershipId, photos: $photos)';
}
