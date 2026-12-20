import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/data/body_photo_processor.dart';
import 'package:image/image.dart' as img;

/// A JPEG made here with EXIF: GPS, a camera name and an orientation.
Uint8List jpegWithExif({
  int width = 400,
  int height = 300,
  int orientation = 6,
}) {
  final image = img.Image(width: width, height: height);
  final rnd = Random(1);
  for (final p in image) {
    p
      ..r = rnd.nextInt(256)
      ..g = (p.x * 255 ~/ width)
      ..b = (p.y * 255 ~/ height);
  }
  image.exif.imageIfd
    ..orientation = orientation
    ..make = 'SecretCameraMaker';
  image.exif.gpsIfd
    ..gpsLatitudeRef = 'N'
    ..gpsLatitude = 30.0444
    ..gpsLongitudeRef = 'E'
    ..gpsLongitude = 31.2357;
  return img.encodeJpg(image, quality: 90);
}

bool contains(Uint8List bytes, List<int> needle) {
  for (var i = 0; i <= bytes.length - needle.length; i++) {
    var hit = true;
    for (var j = 0; j < needle.length; j++) {
      if (bytes[i + j] != needle[j]) {
        hit = false;
        break;
      }
    }
    if (hit) return true;
  }
  return false;
}

final List<int> _exifMarker = 'Exif\x00\x00'.codeUnits;

void main() {
  group('processBodyPhoto', () {
    test('the input really carries EXIF and GPS (the test is not vacuous)', () {
      final input = jpegWithExif();
      expect(contains(input, _exifMarker), isTrue);
      expect(img.decodeJpg(input)!.exif.gpsIfd.gpsLatitude, isNotNull);
    });

    test('drops all metadata: no EXIF block, no GPS, no camera name', () {
      final out = processBodyPhoto(jpegWithExif());
      expect(contains(out, _exifMarker), isFalse);
      expect(contains(out, 'SecretCameraMaker'.codeUnits), isFalse);
      // No APP1 (0xFFE1) segment at all.
      expect(contains(out, [0xFF, 0xE1]), isFalse);
      final back = img.decodeJpg(out)!;
      expect(back.exif.isEmpty, isTrue);
      expect(back.exif.gpsIfd.gpsLatitude, isNull);
    });

    test('bakes the orientation: a sideways photo comes out upright', () {
      // 400 wide x 300 high, orientation 6 (rotate 90): 300 x 400.
      final out = img.decodeJpg(processBodyPhoto(jpegWithExif()))!;
      expect((out.width, out.height), (300, 400));
      expect(out.exif.imageIfd.hasOrientation, isFalse);
    });

    test('the long side is at most 1280 and the file at most 2 MB', () {
      final out = processBodyPhoto(jpegWithExif(width: 3000, height: 2000));
      final image = img.decodeJpg(out)!;
      // Orientation 6 swaps the sides: 2000 x 3000 -> long side is height.
      expect(max(image.width, image.height), BodyPhotoLimits.longSide);
      expect(BodyPhotoLimits.longSide, 1280);
      expect(out.length, lessThanOrEqualTo(BodyPhotoLimits.maxOutputBytes));
    });

    test('1280 px / q75 is smaller than the old 1600 px / q80', () {
      final input = jpegWithExif(width: 3200, height: 2400, orientation: 1);
      final now = processBodyPhoto(input);
      final decoded = img.decodeJpg(input)!;
      final old = img.encodeJpg(
        img.copyResize(
          decoded,
          width: 1600,
          interpolation: img.Interpolation.average,
        ),
        quality: 80,
      );
      expect(now.length, lessThan(old.length * 0.7));
    });

    test('a small photo is not scaled up', () {
      final out = img.decodeJpg(
        processBodyPhoto(jpegWithExif(width: 200, height: 100, orientation: 1)),
      )!;
      expect((out.width, out.height), (200, 100));
    });

    test('a PNG becomes a JPEG', () {
      final png = img.encodePng(img.Image(width: 64, height: 48));
      final out = processBodyPhoto(png);
      expect(out[0], 0xFF);
      expect(out[1], 0xD8);
      expect(img.findFormatForData(out), img.ImageFormat.jpg);
    });

    test('noisy full-size photos are shrunk to fit 2 MB or refused', () {
      final big = jpegWithExif(width: 4000, height: 3000, orientation: 1);
      final out = processBodyPhoto(big);
      expect(out.length, lessThanOrEqualTo(BodyPhotoLimits.maxOutputBytes));
    });

    group('hostile input', () {
      void rejects(Uint8List bytes) => expect(
        () => processBodyPhoto(bytes),
        throwsA(isA<BodyPhotoRejected>()),
      );

      test('0 bytes', () => rejects(Uint8List(0)));

      test('random bytes', () {
        final rnd = Random(7);
        rejects(
          Uint8List.fromList([for (var i = 0; i < 5000; i++) rnd.nextInt(256)]),
        );
      });

      test('a text file', () => rejects(Uint8List.fromList('hello'.codeUnits)));

      test('a truncated JPEG', () {
        final jpeg = jpegWithExif();
        rejects(Uint8List.sublistView(jpeg, 0, jpeg.length ~/ 3));
      });

      test('a header claiming 40000 x 40000 is refused before decoding', () {
        // A real tiny JPEG whose frame header (SOF0) is edited to claim
        // 40000 x 40000: a decoder that allocated pixels would run out of
        // memory; this must fail at once, on the header.
        final jpeg = Uint8List.fromList(
          img.encodeJpg(img.Image(width: 8, height: 8)),
        );
        var edited = false;
        for (var i = 0; i < jpeg.length - 9; i++) {
          if (jpeg[i] == 0xFF && (jpeg[i + 1] == 0xC0 || jpeg[i + 1] == 0xC2)) {
            // marker, length(2), precision, height(2), width(2)
            jpeg
              ..[i + 5] = 40000 >> 8
              ..[i + 6] = 40000 & 0xFF
              ..[i + 7] = 40000 >> 8
              ..[i + 8] = 40000 & 0xFF;
            edited = true;
            break;
          }
        }
        expect(edited, isTrue);
        final watch = Stopwatch()..start();
        rejects(jpeg);
        expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      });

      test('a PNG header claiming 40000 x 40000', () {
        final png = Uint8List.fromList(
          img.encodePng(img.Image(width: 8, height: 8)),
        );
        // IHDR: width at byte 16, height at 20.
        final data = ByteData.sublistView(png)
          ..setUint32(16, 40000)
          ..setUint32(20, 40000);
        expect(data.getUint32(16), 40000);
        expect(() => processBodyPhoto(png), throwsA(isA<BodyPhotoRejected>()));
      });

      test('26 MB', () {
        final big = Uint8List(26 * 1024 * 1024);
        big[0] = 0xFF;
        big[1] = 0xD8;
        rejects(big);
      });
    });
  });

  group('processBodyPhotoOnIsolate', () {
    test('works off the UI isolate', () async {
      final result = await processBodyPhotoOnIsolate(jpegWithExif());
      expect(result, isA<Success<Uint8List>>());
    });

    test('a bad photo is a BodyPhotoInvalidFailure, nothing else', () async {
      final result = await processBodyPhotoOnIsolate(Uint8List(0));
      expect(
        result,
        isA<Failed<Uint8List>>().having(
          (f) => f.failure,
          'failure',
          isA<BodyPhotoInvalidFailure>(),
        ),
      );
    });
  });
}
