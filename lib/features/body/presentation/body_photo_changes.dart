import 'package:flutter/foundation.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';

/// A photo the member just picked: already clean (`processBodyPhoto`), not
/// saved yet.
@immutable
class PendingBodyPhoto {
  const new(this.bytes, this.pose);

  /// A clean JPEG (no EXIF).
  final Uint8List bytes;
  final BodyPose pose;

  PendingBodyPhoto withPose(BodyPose value) => PendingBodyPhoto(bytes, value);

  // Never the picture.
  @override
  String toString() => 'PendingBodyPhoto(${pose.name})';
}

/// What the member changed about an entry's photos in the sheet: pictures to
/// add and ids to remove. Applied when the entry is saved.
@immutable
class BodyPhotoChanges {
  const new({this.add = const [], this.removeIds = const {}});

  static const none = BodyPhotoChanges();

  final List<PendingBodyPhoto> add;
  final Set<String> removeIds;

  bool get isEmpty => add.isEmpty && removeIds.isEmpty;
}
