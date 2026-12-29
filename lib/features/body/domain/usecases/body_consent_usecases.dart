import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/domain/entities/body_consent.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_consent_repositories.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';

/// Whether measurements (and with [photos], photos) may leave the phone:
/// only on a yes the server confirms now.
Future<Result<void>> requireBodyConsent(
  BodyConsentRemote consent, {
  required bool photos,
}) async => switch (await consent.load()) {
  Failed(:final failure) => Failed(failure),
  Success(:final value) when value.covers(photos: photos) => const Success(
    null,
  ),
  Success() => const Failed(BodyConsentFailure(BodyConsentProblem.required)),
};

/// Takes the files of withdrawn photos off the account, when that is still to
/// do. A failure keeps the flag: it is tried again.
Future<Result<void>> removeWithdrawnFiles(
  BodyRemote remote,
  BodyConsentStore store,
) async {
  if (!store.filesToRemove) return const Success(null);
  final removed = await remote.removeAllPhotoFiles();
  if (removed is Success<void>) await store.setFilesToRemove(value: false);
  return removed;
}

/// After a withdrawal (here or on another phone): the phone forgets what was
/// on the account, once. No live measurement and no photo file is removed.
class DetachWithdrawnBody {
  const new({
    required this._repo,
    required this._queue,
    required this._store,
    this._onPhotosWithdrawn,
  });

  final BodyRepository _repo;
  final BodyQueue _queue;
  final BodyConsentStore _store;

  /// Turns "Back up progress photos" off.
  final Future<void> Function()? _onPhotosWithdrawn;

  Future<Result<void>> call(BodyConsent consent) async {
    final body = consent.body.withdrawn ? consent.body.at : null;
    final photos = consent.photos.withdrawn ? consent.photos.at : null;
    final newBody = body != null && body != _store.handledBodyWithdrawal;
    final newPhotos =
        photos != null && photos != _store.handledPhotosWithdrawal;
    if (!newBody && !newPhotos) return const Success(null);
    await _queue.detachFromAccount(photosOnly: !newBody);
    final detached = await _repo.detachFromAccount(photosOnly: !newBody);
    if (detached case Failed(:final failure)) return Failed(failure);
    await _onPhotosWithdrawn?.call();
    await _store.setHandledWithdrawals(body: body, photos: photos);
    return const Success(null);
  }
}

/// Says yes, then lets what was refused for want of a yes be sent again.
/// Turns on nothing: backup and sharing stay as they are.
class GiveBodyConsent {
  const new(this._consent, this._queue);

  final BodyConsentRemote _consent;
  final BodyQueue _queue;

  Future<Result<BodyConsent>> call(
    Set<BodyConsentKind> kinds, {
    required String version,
    required String locale,
    required bool adultOrGuardian,
  }) async {
    final given = await _consent.give(
      kinds,
      version: version,
      locale: locale,
      adultOrGuardian: adultOrGuardian,
    );
    if (given is Success<BodyConsent>) {
      try {
        await _queue.clearConsentProblems();
      } on Object {
        // The yes is recorded; the marks stay until the entry is edited.
      }
    }
    return given;
  }
}

/// How a withdrawal ended on this phone. The server's copy is deleted in
/// every [BodyWithdrawal]; with [finished] false the photo files are still to
/// be removed (sync goes on).
class BodyWithdrawal {
  const new({required this.consent, required this.finished});

  final BodyConsent consent;
  final bool finished;
}

/// The order of a withdrawal (docs/designs/body_consent.md §3.5): the server
/// first (on a failure nothing changes), then this phone, then the files.
class WithdrawBodyConsent {
  const new({
    required this._consent,
    required this._remote,
    required this._store,
    required this._detach,
  });

  final BodyConsentRemote _consent;
  final BodyRemote _remote;
  final BodyConsentStore _store;
  final DetachWithdrawnBody _detach;

  Future<Result<BodyWithdrawal>> call(Set<BodyConsentKind> kinds) async {
    final answered = await _consent.withdraw(kinds);
    final BodyConsent consent;
    switch (answered) {
      case Failed(:final failure):
        return Failed(failure);
      case Success(:final value):
        consent = value;
    }
    var finished = true;
    try {
      await _store.setFilesToRemove(value: true);
      // A failure here is tried again by the next sync.
      await _detach(consent);
      final removed = await removeWithdrawnFiles(_remote, _store);
      finished = removed is Success<void>;
    } on Object {
      finished = false;
    }
    return Success(BodyWithdrawal(consent: consent, finished: finished));
  }
}

/// The photos that are only on the account (no file on this phone), and a
/// way to keep them before a withdrawal deletes them.
class SaveAccountPhotos {
  const new(this._repo, this._remote, this._files);

  final BodyRepository _repo;
  final BodyRemote _remote;
  final BodyPhotoFiles _files;

  /// The server's own limit on a photo.
  static const int maxBytes = 2 * 1024 * 1024;

  Future<Result<List<BodyPhoto>>> pending() async =>
      switch (await _repo.allPhotos()) {
        Failed(:final failure) => Failed(failure),
        Success(:final value) => Success([
          for (final p in value)
            if (!p.hasLocalFile && !p.deleted) p,
        ]),
      };

  /// Downloads each one and keeps it on the phone; stops at the first that
  /// can't be.
  Future<Result<void>> call() async {
    final List<BodyPhoto> photos;
    switch (await pending()) {
      case Failed(:final failure):
        return Failed(failure);
      case Success(:final value):
        photos = value;
    }
    for (final p in photos) {
      final got = await _remote.downloadPhoto(p.id);
      switch (got) {
        case Failed(:final failure):
          return Failed(failure);
        case Success(:final value):
          if (value == null) return const Failed(NotFoundFailure());
          if (value.length < 4 ||
              value.length > maxBytes ||
              value[0] != 0xFF ||
              value[1] != 0xD8) {
            return const Failed(BodyPhotoInvalidFailure());
          }
          try {
            await _files.write(p.id, value);
          } on Object {
            // No cause kept: a file error quotes the path.
            return const Failed(BodyUnavailableFailure());
          }
          final marked = await _repo.markPhotoLocal(p.id);
          if (marked case Failed(:final failure)) return Failed(failure);
      }
    }
    return const Success(null);
  }
}
