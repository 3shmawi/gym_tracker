import 'package:meta/meta.dart';

/// How the member stood for a progress photo.
enum BodyPose {
  front,
  side,
  back,
  other;

  static BodyPose? fromName(Object? name) => switch (name) {
    'front' => BodyPose.front,
    'side' => BodyPose.side,
    'back' => BodyPose.back,
    'other' => BodyPose.other,
    _ => null,
  };
}

/// What a progress photo may be (the server's rules, migration 0055). Pure.
abstract final class BodyPhotoRules {
  /// Live photos of one measurement.
  static const perEntry = 3;

  /// Live photos of one person.
  static const perPerson = 300;
}

/// A progress photo of one measurement (docs/designs/body_progress.md §3.4).
/// The picture itself is a file (`LocalBodyPhotoFiles`); this is the row.
@immutable
class BodyPhoto {
  const new({
    required this.id,
    required this.entryId,
    required this.pose,
    required this.createdAt,
    this.deleted = false,
    this.uploadedAt,
    this.hasLocalFile = true,
    this.rowSynced = false,
    this.onAccount = false,
  });

  /// UUID v4 made on the phone; the file is `<id>.jpg` and the account's
  /// file is `<person id>/<id>.jpg`.
  final String id;
  final String entryId;
  final BodyPose pose;

  /// UTC.
  final DateTime createdAt;

  /// Waiting for the account to delete it too.
  final bool deleted;

  /// When the file reached the account (null: not there).
  final DateTime? uploadedAt;

  /// The file is on this phone (a photo taken on another phone is not, until
  /// it is opened).
  final bool hasLocalFile;

  /// The row was sent to the account.
  final bool rowSynced;

  /// The account has (had) this photo.
  final bool onAccount;

  @override
  bool operator ==(Object other) =>
      other is BodyPhoto &&
      other.id == id &&
      other.entryId == entryId &&
      other.pose == pose &&
      other.createdAt == createdAt &&
      other.deleted == deleted &&
      other.uploadedAt == uploadedAt &&
      other.hasLocalFile == hasLocalFile &&
      other.rowSynced == rowSynced &&
      other.onAccount == onAccount;

  @override
  int get hashCode => Object.hash(
    id,
    entryId,
    pose,
    createdAt,
    deleted,
    uploadedAt,
    hasLocalFile,
    rowSynced,
    onAccount,
  );

  // Never the file or a path.
  @override
  String toString() => 'BodyPhoto($id, ${pose.name})';
}
