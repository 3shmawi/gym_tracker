import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/domain/entities/body_consent.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';
import 'package:gym_tracker/features/body/domain/entities/body_share.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_consent_repositories.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_consent_usecases.dart';

/// How a run ended.
enum BodySyncOutcome {
  /// Everything sent and taken.
  done,

  /// No person on the account (signed out): the data stays on the phone.
  localOnly,

  /// The network failed: try again later (back-off).
  retry,

  /// The account answered something that is not a network problem.
  failed,

  /// The account wants consent first: what waits stays waiting.
  needsConsent,
}

/// Sends the entries that wait, and takes the account's changes
/// (docs/features/body_progress.md → "On the phone"). Without a yes the
/// account confirms, only deletes go out (docs/designs/body_consent.md).
class SyncBody {
  const new({
    required this._remote,
    required this._repo,
    required this._queue,
    required this._backupOn,
    required this._consent,
    required this._consentStore,
    this._files,
    this._photosBackupOn = _never,
    this._onPhotosWithdrawn,
  });

  final BodyRemote _remote;
  final BodyRepository _repo;
  final BodyQueue _queue;
  final bool Function() _backupOn;
  final BodyConsentRemote _consent;
  final BodyConsentStore _consentStore;

  /// Turns "Back up progress photos" off after a withdrawal.
  final Future<void> Function()? _onPhotosWithdrawn;

  /// The picture files; without them photos are not synced.
  final BodyPhotoFiles? _files;

  /// The member's "Back up progress photos" switch (off by default).
  final bool Function() _photosBackupOn;

  static bool _never() => false;

  static const uploadChunk = 100;
  static const pullPage = 200;

  /// More pages than this in one run (40,000 rows) means something is wrong;
  /// the next run goes on from the cursor.
  static const maxPages = 200;

  Future<BodySyncOutcome> call() async {
    // The answer first: a failed load sends nothing.
    final BodyConsent consent;
    switch (await _consent.load()) {
      case Failed(:final failure):
        return _outcome(failure);
      case Success(:final value):
        consent = value;
    }
    final detached = await DetachWithdrawnBody(
      repo: _repo,
      queue: _queue,
      store: _consentStore,
      onPhotosWithdrawn: _onPhotosWithdrawn,
    )(consent);
    if (detached case Failed(:final failure)) return _outcome(failure);
    BodySyncOutcome? unfinished;
    final removed = await removeWithdrawnFiles(_remote, _consentStore);
    if (removed case Failed(:final failure)) unfinished = _outcome(failure);

    final shares = await _remote.myShares();
    switch (shares) {
      case Failed(:final failure):
        return _outcome(failure);
      case Success(:final value):
        await _queue.setCachedShares(value);
        if (_backupOn() || value.isNotEmpty) {
          final up = await _upload(deletesOnly: !consent.body.agreed);
          if (up != null) return up;
        }
        final photos = await _photos(
          value,
          agreed: consent.covers(photos: true) && !_consentStore.filesToRemove,
        );
        if (photos != null) return photos;
    }
    return await _pull() ??
        await _pullPhotos() ??
        unfinished ??
        BodySyncOutcome.done;
  }

  /// Takes the account's changes without sending anything.
  Future<BodySyncOutcome> pullOnly() async =>
      await _pull() ?? await _pullPhotos() ?? BodySyncOutcome.done;

  static const _consentRequired = 'consent_required';

  BodySyncOutcome _outcome(AppFailure failure) => switch (failure) {
    UnauthorizedFailure() => BodySyncOutcome.localOnly,
    _ when failure.isRetryable => BodySyncOutcome.retry,
    _ => BodySyncOutcome.failed,
  };

  /// Null when all sent.
  Future<BodySyncOutcome?> _upload({required bool deletesOnly}) async {
    while (true) {
      final batch = await _queue.pending(uploadChunk, deletesOnly: deletesOnly);
      if (batch.isEmpty) return null;
      final saved = await _remote.saveEntries(batch);
      switch (saved) {
        case Failed(:final failure):
          return _outcome(failure);
        case Success(:final value):
          var progress = 0;
          var waiting = false;
          for (final entry in batch) {
            if (value.stored.contains(entry.id) ||
                value.deleted.contains(entry.id)) {
              await _queue.markSynced(entry.id, entry.updatedAt);
              progress++;
            } else if (value.refused[entry.id] case final reason?) {
              // Not broken: it waits for a yes.
              if (reason == _consentRequired) {
                waiting = true;
                continue;
              }
              await _queue.markProblem(entry.id, reason);
              progress++;
            }
          }
          if (waiting) return BodySyncOutcome.needsConsent;
          // An answer that settles nothing would loop for ever.
          if (progress == 0) return BodySyncOutcome.failed;
      }
    }
  }

  /// Null when caught up.
  Future<BodySyncOutcome?> _pull() async {
    var cursor = await _queue.pullCursor();
    for (var i = 0; i < maxPages; i++) {
      final page = await _remote.pull(cursor);
      switch (page) {
        case Failed(:final failure):
          return _outcome(failure);
        case Success(:final value):
          if (value.rows.isNotEmpty) {
            final applied = await _repo.applyRemote(value.rows);
            if (applied case Failed(:final failure)) return _outcome(failure);
          }
          if (value.lastSeq > cursor) {
            cursor = value.lastSeq;
            await _queue.setPullCursor(cursor);
          }
          if (value.received < pullPage) return null;
      }
    }
    return null;
  }

  // --- Progress photos (docs/designs/body_progress.md §3.4) ---

  /// Photos leave the phone only when "Back up progress photos" is on while
  /// backup is on, or when a gym is shared with photos on. Otherwise rows
  /// and files stay here. Deletes always go out: a photo the member deleted
  /// must not stay on the account.
  bool _mayLeave(List<BodyShare> shares) =>
      (_backupOn() && _photosBackupOn()) || shares.any((s) => s.photos);

  /// Null when all done.
  Future<BodySyncOutcome?> _photos(
    List<BodyShare> shares, {
    required bool agreed,
  }) async {
    final files = _files;
    if (files == null) return null;
    final retried = await _retryFileDeletes();
    if (retried != null) return retried;
    final listed = await _repo.photosToSync();
    if (listed case Failed(:final failure)) return _outcome(failure);
    final waiting = (listed as Success<List<BodyPhoto>>).value;
    if (waiting.isEmpty) return null;
    final problems = await _queue.photoProblems();

    // Deletes: the file first, then the tombstone.
    final deletes = [
      for (final p in waiting)
        if (p.deleted) p,
    ];
    final deleted = await _sendDeletes(deletes);
    if (deleted != null) return deleted;

    if (!agreed || !_mayLeave(shares)) return null;

    // New photos: the row first (the storage policy needs the live row),
    // then the file.
    final rows = [
      for (final p in waiting)
        if (!p.deleted && !p.rowSynced && !problems.contains(p.id)) p,
    ];
    for (var i = 0; i < rows.length; i += uploadChunk) {
      final batch = rows.sublist(
        i,
        i + uploadChunk > rows.length ? rows.length : i + uploadChunk,
      );
      final saved = await _remote.savePhotoRows([
        for (final p in batch) BodyPhotoItem.of(p),
      ]);
      switch (saved) {
        case Failed(:final failure):
          return _outcome(failure);
        case Success(:final value):
          var progress = 0;
          var waiting = false;
          for (final p in batch) {
            if (value.stored.contains(p.id)) {
              await _repo.markPhotoSynced(p.id);
              progress++;
            } else if (value.refused[p.id] == _consentRequired) {
              waiting = true;
            } else if (value.refused.containsKey(p.id)) {
              // Too many, or not valid: kept on the phone, not sent again.
              await _queue.markPhotoProblem(p.id);
              progress++;
            }
          }
          if (waiting) return BodySyncOutcome.needsConsent;
          if (progress == 0) return BodySyncOutcome.failed;
      }
    }

    // The files, of rows the account has.
    final relisted = await _repo.photosToSync();
    if (relisted case Failed(:final failure)) return _outcome(failure);
    final toUpload = [
      for (final p in (relisted as Success<List<BodyPhoto>>).value)
        if (!p.deleted &&
            p.rowSynced &&
            p.uploadedAt == null &&
            p.hasLocalFile &&
            !problems.contains(p.id))
          p,
    ];
    for (final p in toUpload) {
      final bytes = await files.read(p.id);
      if (bytes == null) {
        // The file is gone from this phone: nothing to send.
        await _queue.markPhotoProblem(p.id);
        continue;
      }
      final sent = await _remote.uploadPhoto(p.id, bytes);
      if (sent case Failed(:final failure)) return _outcome(failure);
      await _repo.markPhotoSynced(p.id, uploaded: true);
    }
    return null;
  }

  /// Files whose delete failed earlier. Null when none is left that failed
  /// for a network reason.
  Future<BodySyncOutcome?> _retryFileDeletes() async {
    for (final id in await _queue.fileDeleteRetries()) {
      final removed = await _remote.deletePhotoFile(id);
      switch (removed) {
        case Success():
          await _queue.clearFileDeleteRetry(id);
        case Failed(:final failure):
          if (!failure.isRetryable) continue;
          return _outcome(failure);
      }
    }
    return null;
  }

  Future<BodySyncOutcome?> _sendDeletes(List<BodyPhoto> deletes) async {
    for (var i = 0; i < deletes.length; i += uploadChunk) {
      final batch = deletes.sublist(
        i,
        i + uploadChunk > deletes.length ? deletes.length : i + uploadChunk,
      );
      for (final p in batch) {
        // Whatever the account holds of it: this phone may not know.
        final removed = await _remote.deletePhotoFile(p.id);
        if (removed case Failed(:final failure)) {
          // Still tombstone the row; the file is tried again next time.
          if (failure case UnauthorizedFailure()) return _outcome(failure);
          await _queue.addFileDeleteRetry(p.id);
        }
      }
      final saved = await _remote.savePhotoRows([
        for (final p in batch) BodyPhotoItem.delete(p.id),
      ]);
      switch (saved) {
        case Failed(:final failure):
          return _outcome(failure);
        case Success(:final value):
          var progress = 0;
          for (final p in batch) {
            if (value.deleted.contains(p.id) ||
                value.stored.contains(p.id) ||
                (value.refused.containsKey(p.id) &&
                    value.refused[p.id] != _consentRequired)) {
              // A refused delete means the account doesn't know the photo:
              // nothing is left to delete.
              await _repo.markPhotoSynced(p.id, deleted: true);
              progress++;
            }
          }
          if (progress == 0) return BodySyncOutcome.failed;
      }
    }
    return null;
  }

  /// Null when caught up.
  Future<BodySyncOutcome?> _pullPhotos() async {
    final files = _files;
    if (files == null) return null;
    var cursor = await _queue.photoPullCursor();
    for (var i = 0; i < maxPages; i++) {
      final page = await _remote.pullPhotos(cursor);
      switch (page) {
        case Failed(:final failure):
          return _outcome(failure);
        case Success(:final value):
          if (value.rows.isNotEmpty) {
            final applied = await _repo.applyRemotePhotos(value.rows);
            if (applied case Failed(:final failure)) return _outcome(failure);
            for (final row in value.rows) {
              if (row.deleted) await files.delete(row.id);
            }
          }
          if (value.lastSeq > cursor) {
            cursor = value.lastSeq;
            await _queue.setPhotoPullCursor(cursor);
          }
          if (value.received < pullPage) return null;
      }
    }
    return null;
  }
}
