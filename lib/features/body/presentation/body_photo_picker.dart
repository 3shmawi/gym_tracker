import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/features/body/data/body_photo_processor.dart';
import 'package:image_picker/image_picker.dart';

/// Where a progress photo comes from.
enum BodyPhotoSource { camera, library }

/// Gets the bytes of a photo from the camera or the photo library. Null when
/// the member backed out; throws when the camera or library can't be opened
/// (permission denied, no camera). The bytes are the raw picture (with its
/// metadata): `processBodyPhoto` cleans them before anything is saved.
abstract interface class BodyPhotoPicker {
  Future<Uint8List?> pick(BodyPhotoSource source);
}

/// [BodyPhotoPicker] on the `image_picker` plugin. The picture is not saved
/// to the gallery. `requestFullMetadata: false` keeps the plugin from asking
/// for more access than it needs (on iOS 14+ that would ask for the full
/// library); the metadata is removed on the phone anyway.
class ImagePickerBodyPhotoPicker implements BodyPhotoPicker {
  const new([this._picker]);

  final ImagePicker? _picker;

  @override
  Future<Uint8List?> pick(BodyPhotoSource source) async {
    final file = await (_picker ?? ImagePicker()).pickImage(
      source: switch (source) {
        BodyPhotoSource.camera => ImageSource.camera,
        BodyPhotoSource.library => ImageSource.gallery,
      },
      requestFullMetadata: false,
    );
    if (file == null) return null;
    // A file this big is refused before it is read into memory.
    if (await file.length() > BodyPhotoLimits.maxInputBytes) {
      throw const BodyPhotoRejected('size');
    }
    return await file.readAsBytes();
  }
}

/// The integration test sets a fake here (the simulator has no camera and
/// nobody to pick from the library); null in the app.
@visibleForTesting
BodyPhotoPicker? bodyPhotoPickerOverride;

/// Override in tests with a fake.
final bodyPhotoPickerProvider = Provider<BodyPhotoPicker>(
  (ref) => bodyPhotoPickerOverride ?? const ImagePickerBodyPhotoPicker(),
);
