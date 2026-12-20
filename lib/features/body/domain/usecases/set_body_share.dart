import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/domain/entities/body_share.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';

/// Turns sharing with a gym on or off, then reads the shares back and keeps
/// them (the upload rule needs to know if any is on).
class SetBodyShare {
  const new(this._remote, this._queue);

  final BodyRemote _remote;
  final BodyQueue _queue;

  Future<Result<List<BodyShare>>> call(
    String membershipId, {
    required bool on,
    bool photos = false,
  }) async {
    final set = await _remote.setShare(
      membershipId,
      on: on,
      photos: on && photos,
    );
    if (set case Failed(:final failure)) return Failed(failure);
    final shares = await _remote.myShares();
    if (shares case Success(:final value)) await _queue.setCachedShares(value);
    return shares;
  }
}

/// Removes everything body-related from the phone: entries, photos, the pull
/// cursors and the cached shares (sign-out "remove from this phone", delete
/// account).
class EraseBodyOnPhone {
  const new(this._repo, this._queue, [this._files]);

  final BodyRepository _repo;
  final BodyQueue _queue;

  /// The progress photos' files go too.
  final BodyPhotoFiles? _files;

  Future<void> call() async {
    await _repo.clear();
    try {
      await _files?.deleteAll();
    } on Object {
      // Files that can't be removed are only space; the rows are gone.
    }
    await _queue.setPhotoPullCursor(null);
    await _queue.setPullCursor(null);
    await _queue.setCachedShares(const []);
  }
}
