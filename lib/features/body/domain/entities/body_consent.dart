import 'package:meta/meta.dart';

/// What the member can say yes to (docs/designs/body_consent.md §3).
enum BodyConsentKind {
  body('body'),
  photos('body_photos');

  new(this.wire);

  /// The server's word.
  final String wire;
}

/// The newest answer for one kind. Never answered: not agreed, [at] null.
@immutable
class BodyConsentChoice {
  const new({this.agreed = false, this.at});

  final bool agreed;
  final DateTime? at;

  /// Said yes once and then took it back.
  bool get withdrawn => !agreed && at != null;

  bool get answered => at != null;

  @override
  bool operator ==(Object other) =>
      other is BodyConsentChoice && other.agreed == agreed && other.at == at;

  @override
  int get hashCode => Object.hash(agreed, at);
}

/// What the account says (`my_body_consent`).
@immutable
class BodyConsent {
  const new({
    this.version,
    this.body = const BodyConsentChoice(),
    this.photos = const BodyConsentChoice(),
    this.serverEntries = 0,
    this.serverPhotos = 0,
  });

  /// The text in force on the server; null while none is published.
  final String? version;
  final BodyConsentChoice body;
  final BodyConsentChoice photos;

  /// Live measurements and photos on the account.
  final int serverEntries;
  final int serverPhotos;

  bool get bodyWithdrawn => body.withdrawn;

  bool get hasServerData => serverEntries > 0 || serverPhotos > 0;

  /// Whether measurements (and with [photos], photos too) may leave the
  /// phone.
  bool covers({required bool photos}) =>
      body.agreed && (!photos || this.photos.agreed);

  @override
  bool operator ==(Object other) =>
      other is BodyConsent &&
      other.version == version &&
      other.body == body &&
      other.photos == photos &&
      other.serverEntries == serverEntries &&
      other.serverPhotos == serverPhotos;

  @override
  int get hashCode =>
      Object.hash(version, body, photos, serverEntries, serverPhotos);
}
