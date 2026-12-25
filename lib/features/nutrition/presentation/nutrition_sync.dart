import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/monitoring/monitoring.dart';
import 'package:gym_tracker/features/backup/presentation/backup_sync.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/nutrition/data/sqlite_nutrition_repository.dart';
import 'package:gym_tracker/features/nutrition/domain/usecases/sync_nutrition.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_providers.dart';

final nutritionSyncProvider = Provider<NutritionSync>((ref) {
  final sync = NutritionSync(ref);
  // Every save by the person nudges a run.
  final saves = ref
      .watch(nutritionRepositoryProvider)
      .saves
      .listen((_) => sync.nudge());
  ref.onDispose(() {
    unawaited(saves.cancel());
    sync.dispose();
  });
  return sync;
});

/// Runs [SyncNutrition] when something may have changed: the backup run (app
/// start, return to the front, the network back), a `nutrition` signal, a
/// local save ([nudge]). Nothing here throws; the days stay on the phone
/// whatever happens. One run at a time, back-off 30 s up to 15 min.
class NutritionSync {
  new(this._ref);

  final Ref _ref;
  Timer? _retry;
  Timer? _nudge;
  int _failures = 0;
  bool _running = false;
  bool _again = false;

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

  /// Asked while a run is going, one more run follows it.
  Future<void> run() async {
    if (!_ref.mounted) return;
    if (_running) {
      _again = true;
      return;
    }
    if (_ref.read(nutritionRepositoryProvider)
        is UnavailableNutritionRepository) {
      return;
    }
    if (!_ref.read(accountSessionProvider).isSignedIn) return;
    _running = true;
    _again = false;
    try {
      final outcome = await SyncNutrition(
        remote: _ref.read(nutritionRemoteProvider),
        queue: _ref.read(nutritionQueueProvider),
        backupOn: () => _ref.read(backupSettingsProvider).enabled,
      )();
      if (!_ref.mounted) return;
      _retry?.cancel();
      if (outcome == NutritionSyncOutcome.retry) {
        _failures++;
        _retry = Timer(BackupSync.backoff(_failures), () => unawaited(run()));
      } else {
        _failures = 0;
      }
    } on Object catch (error, stack) {
      // Errors of the nutrition store carry no values; the next trigger
      // tries again.
      unawaited(Monitoring.captureException(error, stack));
    } finally {
      _running = false;
    }
    if (_again) {
      _again = false;
      await run();
    }
  }
}
