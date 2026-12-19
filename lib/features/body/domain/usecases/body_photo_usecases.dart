import 'dart:typed_data';

import 'package:gym_tracker/core/ids/uuid.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';

/// Saves a processed photo (already a clean JPEG, see
/// `processBodyPhoto`) for an entry: the file first, then the row.
/// `BodyPhotoLimitFailure` over 3 photos on the entry or 300 on the phone;
/// the file is removed again when the row can't be written.
class AddBodyPhoto {
  const new(
    this._repo,
    this._files, {
    DateTime Function()? now,
    String Function()? newId,
  }) : _now = now ?? DateTime.now,
       _newId = newId ?? Uuid.v4;

  final BodyRepository _repo;
  final BodyPhotoFiles _files;
  final DateTime Function() _now;
  final String Function() _newId;

  Future<Result<BodyPhoto>> call({
    required String entryId,
    required BodyPose pose,
    required Uint8List jpeg,
  }) async {
    switch (await _repo.photosOf(entryId)) {
      case Failed(:final failure):
        return Failed(failure);
      case Success(:final value) when value.length >= BodyPhotoRules.perEntry:
        return const Failed(BodyPhotoLimitFailure());
      case Success():
    }
    switch (await _repo.countLivePhotos()) {
      case Failed(:final failure):
        return Failed(failure);
      case Success(:final value) when value >= BodyPhotoRules.perPerson:
        return const Failed(BodyPhotoLimitFailure());
      case Success():
    }
    final photo = BodyPhoto(
      id: _newId(),
      entryId: entryId,
      pose: pose,
      createdAt: _now().toUtc(),
    );
    try {
      await _files.write(photo.id, jpeg);
    } on Object {
      // No cause kept: a file error quotes the path.
      return const Failed(BodyUnavailableFailure());
    }
    switch (await _repo.addPhoto(photo)) {
      case Failed(:final failure):
        await _files.delete(photo.id);
        return Failed(failure);
      case Success():
        return Success(photo);
    }
  }
}

/// Deletes a photo: the row (a tombstone when the account has it) and the
/// file on this phone. The account's copy goes with the next sync.
class DeleteBodyPhoto {
  const new(this._repo, this._files);

  final BodyRepository _repo;
  final BodyPhotoFiles _files;

  Future<Result<void>> call(String id) async {
    final marked = await _repo.markPhotoDeleted(id);
    if (marked is Failed<void>) return marked;
    try {
      await _files.delete(id);
    } on Object {
      // The row is gone; a file left behind is only space.
    }
    return const Success(null);
  }
}
