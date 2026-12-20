import 'dart:isolate';
import 'dart:typed_data';

import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:image/image.dart' as img;

/// Why a photo can't be used. Never carries the picture.
class BodyPhotoRejected implements Exception {
  const new(this.reason);

  final String reason;

  @override
  String toString() => 'BodyPhotoRejected($reason)';
}

/// The rules for a progress photo (docs/designs/body_progress.md §3.4): what
/// is read, and what is saved. The same limits as the server's bucket (JPEG,
/// 2 MB).
abstract final class BodyPhotoLimits {
  /// The biggest file read (the camera of a phone gives 3 to 12 MB).
  static const int maxInputBytes = 25 * 1024 * 1024;

  /// The biggest picture decoded: a side, and all pixels. A small file can
  /// claim a huge picture (a decompression bomb), so the header is read first.
  static const maxSide = 12000;
  static const int maxPixels = 60 * 1000 * 1000;

  /// The long side saved, then the smaller try when the file is too big.
  /// 1,280 px at quality 75 is sharp on a phone screen and keeps a photo
  /// around 150–250 KB, so the account's storage (Supabase Free: 1 GB,
  /// checked 2026-12-20) holds many more members' photos.
  static const longSide = 1280;
  static const smallerLongSide = 1024;
  static const quality = 75;
  static const smallerQuality = 65;

  /// The bucket's limit.
  static const int maxOutputBytes = 2 * 1024 * 1024;
}

/// The photo as it is saved: oriented, at most 1,280 px on the long side,
/// JPEG, with no metadata at all (no EXIF, so no GPS, no ICC profile, no
/// text). Pure; throws [BodyPhotoRejected] for anything that is not a usable
/// photo. [processBodyPhotoOnIsolate] runs it off the UI thread.
Uint8List processBodyPhoto(Uint8List input) {
  try {
    return _process(input);
  } on BodyPhotoRejected {
    rethrow;
  } on Object {
    // A decoder's own error quotes nothing useful and must not leak.
    throw const BodyPhotoRejected('decode');
  }
}

/// A JPEG that lost its end (a cut download, a full disk) still decodes,
/// partly grey. Its end marker (FF D9) is in the last quarter of the file.
bool _jpegIsComplete(Uint8List bytes) {
  for (var i = bytes.length - 2; i >= bytes.length * 3 ~/ 4; i--) {
    if (bytes[i] == 0xFF && bytes[i + 1] == 0xD9) return true;
  }
  return false;
}

Uint8List _process(Uint8List input) {
  if (input.isEmpty || input.length > BodyPhotoLimits.maxInputBytes) {
    throw const BodyPhotoRejected('size');
  }
  final decoder = img.findDecoderForData(input);
  if (decoder == null) throw const BodyPhotoRejected('format');
  // Dimensions from the header, before any pixel is decoded.
  final info = decoder.startDecode(input);
  if (info == null) throw const BodyPhotoRejected('header');
  final (w, h) = (info.width, info.height);
  if (w <= 0 ||
      h <= 0 ||
      w > BodyPhotoLimits.maxSide ||
      h > BodyPhotoLimits.maxSide ||
      w * h > BodyPhotoLimits.maxPixels) {
    throw const BodyPhotoRejected('dimensions');
  }
  if (decoder is img.JpegDecoder && !_jpegIsComplete(input)) {
    throw const BodyPhotoRejected('truncated');
  }
  final decoded = img.decodeImage(input);
  if (decoded == null) throw const BodyPhotoRejected('decode');
  final oriented = img.bakeOrientation(decoded);

  Uint8List encode(int longSide, int quality) {
    final long = oriented.width > oriented.height
        ? oriented.width
        : oriented.height;
    var out = oriented;
    if (long > longSide) {
      out = oriented.width >= oriented.height
          ? img.copyResize(
              oriented,
              width: longSide,
              interpolation: img.Interpolation.average,
            )
          : img.copyResize(
              oriented,
              height: longSide,
              interpolation: img.Interpolation.average,
            );
    }
    // The encoder writes `exif` back into the JPEG: empty it, and drop the
    // profile and the text.
    out
      ..exif = img.ExifData()
      ..iccProfile = null
      ..textData = null;
    return img.encodeJpg(out, quality: quality);
  }

  var bytes = encode(BodyPhotoLimits.longSide, BodyPhotoLimits.quality);
  if (bytes.length > BodyPhotoLimits.maxOutputBytes) {
    bytes = encode(
      BodyPhotoLimits.smallerLongSide,
      BodyPhotoLimits.smallerQuality,
    );
  }
  if (bytes.length > BodyPhotoLimits.maxOutputBytes) {
    throw const BodyPhotoRejected('output');
  }
  return bytes;
}

/// [processBodyPhoto] on another isolate; a rejected photo is a
/// [BodyPhotoInvalidFailure] (no picture, path or reason leaves here).
Future<Result<Uint8List>> processBodyPhotoOnIsolate(Uint8List input) async {
  try {
    return Success(await Isolate.run(() => processBodyPhoto(input)));
  } on Object {
    return const Failed(BodyPhotoInvalidFailure());
  }
}
