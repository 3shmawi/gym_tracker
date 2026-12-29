import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/monitoring/monitoring.dart';
import 'package:gym_tracker/features/backup/presentation/backup_sync.dart';
import 'package:gym_tracker/features/body/data/sqlite_body_repository.dart';
import 'package:gym_tracker/features/body/domain/usecases/sync_body.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';

final bodySyncProvider = Provider<BodySync>((ref) {
  final sync = BodySync(ref);
  ref.onDispose(sync.dispose);
  return sync;
});

/// Runs [SyncBody] when something may have changed: the backup run (app
/// start, return to the front, the network back), a `body` signal, a local
/// write ([nudge]). Nothing here throws; the measurements stay on the phone
/// whatever happens. One run at a time, back-off 30 s up to 15 min.
class BodySync {
  new(this._ref);

  final Ref _ref;
  Timer? _retry;
  Timer? _nudge;
  int _failures = 0;
  bool _running = false;
  int _held = 0;
  Future<void>? _idle;

  /// A write waits this long for more writes before one run.
  static const nudgeDelay = Duration(seconds: 2);

  void dispose() {
    _retry?.cancel();
    _nudge?.cancel();
  }

  /// After a local write: one run soon, however many writes came.
  void nudge() {
    _nudge?.cancel();
    _nudge = Timer(nudgeDelay, () => unawaited(run()));
  }

  /// Runs [action] with no sync beside it (a withdrawal: an upload that
  /// started under the old answer must finish first).
  Future<T> hold<T>(Future<T> Function() action) async {
    _held++;
    try {
      await _idle;
      return await action();
    } finally {
      _held--;
    }
  }

  SyncBody usecase() => SyncBody(
    remote: _ref.read(bodyRemoteProvider),
    repo: _ref.read(bodyRepositoryProvider),
    queue: _ref.read(bodyQueueProvider),
    backupOn: () => _ref.read(backupSettingsProvider).enabled,
    consent: _ref.read(bodyConsentRemoteProvider),
    consentStore: _ref.read(bodyConsentStoreProvider),
    files: _ref.read(bodyPhotoFilesProvider),
    photosBackupOn: () => _ref.read(bodyPhotosBackupProvider),
    onPhotosWithdrawn: () =>
        _ref.read(bodyPhotosBackupProvider.notifier).set(value: false),
  );

  Future<void> run() async {
    if (_running || _held > 0 || !_ref.mounted) return;
    if (_ref.read(bodyRepositoryProvider) is UnavailableBodyRepository) return;
    if (!_ref.read(accountSessionProvider).isSignedIn) return;
    _running = true;
    final done = Completer<void>();
    _idle = done.future;
    try {
      final outcome = await usecase()();
      if (!_ref.mounted) return;
      _retry?.cancel();
      if (outcome == BodySyncOutcome.retry) {
        _failures++;
        _retry = Timer(BackupSync.backoff(_failures), () => unawaited(run()));
      } else {
        _failures = 0;
      }
    } on Object catch (error, stack) {
      // Errors of the body store carry no values; a failure of the run is
      // reported and the next trigger tries again.
      unawaited(Monitoring.captureException(error, stack));
    } finally {
      _running = false;
      done.complete();
    }
  }
}
