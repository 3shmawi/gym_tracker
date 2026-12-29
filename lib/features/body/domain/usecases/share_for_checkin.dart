import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_consent_repositories.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_consent_usecases.dart';

/// Puts on the account what a check-in is about to share with a coach: that
/// one measurement and the photos the person picked for it, even when backup
/// and gym shares are off. A check-in is an explicit act of sharing with one
/// coach; nothing else leaves the phone here (docs/features/body_progress.md
/// → "Photos leave the phone only when"). It needs consent like every upload.
///
/// Never logs an id, a file or a path.
class UploadForCheckin {
  const new({
    required this._repo,
    required this._remote,
    required this._queue,
    required this._files,
    required this._consent,
    required this._consentStore,
  });

  final BodyRepository _repo;
  final BodyRemote _remote;
  final BodyQueue _queue;
  final BodyPhotoFiles _files;
  final BodyConsentRemote _consent;
  final BodyConsentStore _consentStore;

  /// Entries to look through for "is this one waiting" (all the live ones).
  static const _scan = 5000;

  /// Sends [entry] when the account doesn't have it as it is now, then the
  /// rows and files of [photoIds] it doesn't have. A photo that isn't a live
  /// photo of [entry] is a `ValidationFailure`; one with no file on this
  /// phone and none on the account is `CheckinProblem.photosMissing`.
  Future<Result<void>> call({
    required BodyEntry entry,
    required List<String> photoIds,
  }) async {
    final withPhotos = photoIds.isNotEmpty;
    final allowed = await requireBodyConsent(_consent, photos: withPhotos);
    if (allowed case Failed(:final failure)) return Failed(failure);
    if (withPhotos) {
      // Old files are removed before a new one goes up.
      final removed = await removeWithdrawnFiles(_remote, _consentStore);
      if (removed case Failed(:final failure)) return Failed(failure);
    }
    final photos = <BodyPhoto>[];
    if (photoIds.isNotEmpty) {
      final listed = await _repo.photosOf(entry.id);
      if (listed case Failed(:final failure)) return Failed(failure);
      final live = {
        for (final p in (listed as Success<List<BodyPhoto>>).value)
          if (!p.deleted) p.id: p,
      };
      for (final id in photoIds) {
        final photo = live[id];
        if (photo == null) return const Failed(ValidationFailure());
        photos.add(photo);
      }
    }

    final sent = await _sendEntry(entry);
    if (sent case Failed(:final failure)) return Failed(failure);

    final rows = [
      for (final p in photos)
        if (!p.rowSynced) p,
    ];
    if (rows.isNotEmpty) {
      final saved = await _remote.savePhotoRows([
        for (final p in rows) BodyPhotoItem.of(p),
      ]);
      switch (saved) {
        case Failed(:final failure):
          return Failed(failure);
        case Success(:final value):
          for (final p in rows) {
            if (value.stored.contains(p.id)) {
              await _repo.markPhotoSynced(p.id);
            } else {
              if (value.refused[p.id] == 'consent_required') {
                return const Failed(
                  BodyConsentFailure(BodyConsentProblem.required),
                );
              }
              return const Failed(ValidationFailure());
            }
          }
      }
    }

    for (final p in photos) {
      if (p.uploadedAt != null) continue;
      final bytes = p.hasLocalFile ? await _files.read(p.id) : null;
      if (bytes == null) {
        return const Failed(CheckinFailure(CheckinProblem.photosMissing));
      }
      final up = await _remote.uploadPhoto(p.id, bytes);
      if (up case Failed(:final failure)) return Failed(failure);
      await _repo.markPhotoSynced(p.id, uploaded: true);
    }
    return const Success(null);
  }

  Future<Result<void>> _sendEntry(BodyEntry entry) async {
    final waiting = await _queue.pending(_scan);
    if (!waiting.any((e) => e.id == entry.id)) return const Success(null);
    final saved = await _remote.saveEntries([entry]);
    switch (saved) {
      case Failed(:final failure):
        return Failed(failure);
      case Success(:final value):
        if (value.stored.contains(entry.id)) {
          await _queue.markSynced(entry.id, entry.updatedAt);
          return const Success(null);
        }
        if (value.refused[entry.id] == 'consent_required') {
          return const Failed(BodyConsentFailure(BodyConsentProblem.required));
        }
        // Refused (or answered nothing): the check-in can't share it.
        return const Failed(ValidationFailure());
    }
  }
}
