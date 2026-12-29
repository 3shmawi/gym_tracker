import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/backup/domain/entities/backup_status.dart';
import 'package:gym_tracker/features/backup/domain/entities/restore.dart';
import 'package:gym_tracker/features/backup/domain/repositories/backup_repositories.dart';
import 'package:gym_tracker/features/backup/domain/usecases/restore_notes.dart';
import 'package:gym_tracker/features/backup/domain/usecases/run_backup.dart';
import 'package:gym_tracker/features/backup/domain/usecases/run_restore.dart';
import 'package:gym_tracker/features/body/domain/usecases/set_body_share.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/body/presentation/body_sync.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/notes/domain/repositories/notes_queue.dart';
import 'package:gym_tracker/features/notes/presentation/notes_controller.dart';
import 'package:gym_tracker/features/notes/presentation/notes_providers.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_providers.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_sync.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/repositories/restore_sink.dart';
import 'package:gym_tracker/features/workout/presentation/active_workout_controller.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/features/workout/presentation/plan_editor_controller.dart';
import 'package:gym_tracker/features/workout/presentation/progress_controller.dart';

/// Override in tests.
final backupRemoteProvider = Provider<BackupRemote>(
  (ref) => Dependencies.backupRemote,
);
final backupQueueProvider = Provider<BackupQueue>(
  (ref) => Dependencies.backupQueue,
);

/// The notes waiting for the backup (docs/designs/notes.md §4).
final notesQueueProvider = Provider<NotesQueue>(
  (ref) => Dependencies.notesQueue,
);
final backupSettingsProvider = Provider<BackupSettings>(
  (ref) => Dependencies.backupSettings,
);
final restoreSinkProvider = Provider<RestoreSink>(
  (ref) => Dependencies.restoreSink,
);

/// Whether backup shows at all (`Flags.trainingBackup`: the offer, the
/// Settings card, the sign-in link). Starts from the answer kept on the
/// phone, then asks PostHog once and remembers what it said. Backing up
/// itself runs for whoever turned it on, whatever the flag says now.
final trainingBackupEnabledProvider =
    NotifierProvider<TrainingBackupFlag, bool>(TrainingBackupFlag.new);

class TrainingBackupFlag extends Notifier<bool> {
  @override
  bool build() {
    unawaited(_refresh());
    return Dependencies.flagCache.read(Flags.trainingBackup) ?? false;
  }

  Future<void> _refresh() async {
    final bool enabled;
    try {
      enabled = await FeatureFlags.isEnabled(Flags.trainingBackup);
    } on Object {
      return; // Keep the last known answer.
    }
    if (!ref.mounted) return;
    await Dependencies.flagCache.write(Flags.trainingBackup, value: enabled);
    if (ref.mounted && state != enabled) state = enabled;
  }
}

/// Where backing up stands (for the Settings card).
final backupStatusProvider =
    NotifierProvider<BackupStatusController, BackupStatus>(
      BackupStatusController.new,
    );

class BackupStatusController extends Notifier<BackupStatus> {
  @override
  BackupStatus build() {
    final settings = ref.watch(backupSettingsProvider);
    return settings.enabled
        ? BackupStatus(
            state: BackupState.upToDate,
            lastSyncedAt: settings.lastSyncedAt,
            planConflict: settings.planConflict,
          )
        : BackupStatus.off;
  }

  // ignore: use_setters_to_change_properties, a named update, not a setter.
  void update(BackupStatus status) => state = status;
}

final backupSyncProvider = Provider<BackupSync>((ref) {
  final sync = BackupSync(ref);
  ref.onDispose(sync.dispose);
  return sync;
});

/// Runs the backup when something may have changed: the app opens or comes
/// back, the network returns, a workout ends, the plan changes, the back-off
/// timer. Nothing here throws; the training stays on the phone whatever
/// happens (docs/designs/never_lose_history.md §3).
class BackupSync {
  new(this._ref);

  final Ref _ref;
  Timer? _retry;
  int _failures = 0;
  bool _running = false;

  /// 30 s, 1 min, 2 min … at most 15 min.
  static Duration backoff(int failures) => Duration(
    seconds: (30 * (1 << (failures - 1).clamp(0, 5))).clamp(30, 15 * 60),
  );

  void dispose() => _retry?.cancel();

  /// Turns backup on for this phone and runs it. The caller has made sure
  /// the account can be written to (signed in with an email).
  Future<void> enable() async {
    final settings = _ref.read(backupSettingsProvider);
    await settings.setEnabled(value: true);
    unawaited(Analytics.capture('backup_enabled'));
    await run();
  }

  /// Stops backing up and erases what the account holds of it
  /// (`delete_my_backup`). Backup is only turned off when the erase worked,
  /// so nothing is left behind by mistake; false = nothing changed.
  Future<bool> disableAndErase() async {
    // The progress photos' files first, through the Storage API: the rows go
    // with `delete_my_backup`, and nothing would list the files afterwards.
    // Nothing is erased when this fails, so the member can try again.
    final photoFiles = await _ref
        .read(bodyRemoteProvider)
        .removeAllPhotoFiles();
    if (photoFiles case Failed(:final failure)
        when failure is! UnauthorizedFailure) {
      return false;
    }
    final result = await _ref.read(backupRemoteProvider).deleteBackup();
    if (result is Failed<void>) return false;
    unawaited(Analytics.capture('backup_erased'));
    await _ref.read(backupQueueProvider).resetAll();
    await _ref.read(notesQueueProvider).resetAll();
    // The server erased the body data too: every entry waits again.
    await _ref.read(bodyQueueProvider).resetAll();
    // Nutrition days and own targets too.
    await _ref.read(nutritionQueueProvider).resetAll();
    await _forget();
    return true;
  }

  /// After signing out with "Remove it from this phone": the workouts, level,
  /// chosen day and notes leave this phone (the plan stays) and backup is
  /// off. Only offered when everything is on the account; a restore brings
  /// it back.
  Future<void> removeTrainingFromPhone() async {
    await _ref.read(workoutRepositoryProvider).clearHistory();
    await _ref.read(notesRepositoryProvider).clear();
    await _forget();
    await _ref.read(backupQueueProvider).resetAll();
    await _ref.read(backupSettingsProvider).setRestoreCursor(null);
    await _ref.read(notesQueueProvider).resetAll();
    await _ref.read(backupSettingsProvider).setNotesRestoreCursor(null);
    await EraseBodyOnPhone(
      _ref.read(bodyRepositoryProvider),
      _ref.read(bodyQueueProvider),
      _ref.read(bodyPhotoFilesProvider),
      _ref.read(bodyConsentStoreProvider),
    )();
    await _ref.read(nutritionRepositoryProvider).clear();
    if (_ref.mounted) _ref.invalidate(nextWorkoutControllerProvider);
  }

  /// How long the plan that lost a conflict can still be chosen.
  static const keptPlanDays = 30;

  /// The kept plan, if there is one and it is not older than 30 days.
  WorkoutPlan? keptPlan() {
    final settings = _ref.read(backupSettingsProvider);
    final raw = settings.keptPlan;
    final at = settings.keptPlanAt;
    if (raw == null || at == null) return null;
    final now = _ref.read(clockProvider)();
    if (now.difference(at) > const Duration(days: keptPlanDays)) return null;
    try {
      return WorkoutPlan.fromJson(
        (jsonDecode(raw) as Map).cast<String, Object?>(),
      );
    } on Object {
      return null;
    }
  }

  /// "Use the other plan": the kept plan becomes the plan and the one in use
  /// is kept in its place, so the choice can be undone. The next backup run
  /// saves it on top of the account's. False when there is nothing to swap.
  Future<bool> useKeptPlan() async {
    final kept = keptPlan();
    if (kept == null) return false;
    final repo = _ref.read(workoutRepositoryProvider);
    final current = await repo.loadPlan();
    final saved = await repo.savePlan(kept);
    if (saved is Failed<void>) return false;
    final settings = _ref.read(backupSettingsProvider);
    final old = current is Success<WorkoutPlan?> ? current.value : null;
    await settings.setKeptPlan(
      old == null ? null : jsonEncode(old.toJson()),
      _ref.read(clockProvider)(),
    );
    // An empty fingerprint never matches: the plan is uploaded again.
    await settings.setPlan(version: settings.planVersion, fingerprint: '');
    await settings.setPlanConflict(value: false);
    _ref.invalidate(nextWorkoutControllerProvider);
    unawaited(Analytics.capture('backup_plan_swapped'));
    await run();
    return true;
  }

  /// Stops backing up. What is already on the account stays there.
  Future<void> disable() async {
    await _forget();
  }

  Future<void> _forget() async {
    _retry?.cancel();
    final settings = _ref.read(backupSettingsProvider);
    await settings.setEnabled(value: false);
    // A later "on" starts from nothing: the account has no plan or workouts
    // now, so the old versions and fingerprints must not hide what is new.
    await settings.setPlan(version: 0, fingerprint: '');
    await settings.setStateFingerprint('');
    await settings.setCardioPlanChecked(value: false);
    if (_ref.mounted) {
      _ref.read(backupStatusProvider.notifier).update(BackupStatus.off);
    }
    unawaited(Analytics.capture('backup_disabled'));
  }

  /// A restore that was started and not finished (the app was closed, the
  /// network dropped) goes on in the background, from the saved position. A
  /// plan conflict it meets is left for the card to say (nothing is
  /// changed): the person is asked the next time they sign in.
  Future<void> _resumeRestore(BackupSettings settings) async {
    final cursor = settings.restoreCursor;
    if (cursor == null || cursor == RestoreCursor.done) {
      // The workouts are all here; notes may still be coming (a restore
      // stopped at its last step, or a database rebuilt from a damaged
      // file asked for them again).
      final notes = settings.notesRestoreCursor;
      if (notes != null && notes != RestoreCursor.done) {
        final added = await RestoreNotes(
          remote: _ref.read(backupRemoteProvider),
          notes: _ref.read(notesQueueProvider),
          settings: settings,
        )();
        if (_ref.mounted && added is Success<int> && added.value > 0) {
          _ref.invalidate(latestNotesProvider);
        }
      }
      return;
    }
    final result = await RunRestore(
      remote: _ref.read(backupRemoteProvider),
      notes: _ref.read(notesQueueProvider),
      sink: _ref.read(restoreSinkProvider),
      settings: settings,
      workouts: _ref.read(localWorkoutRepositoryProvider),
      now: _ref.read(clockProvider),
    )();
    if (result case Success(:final value) when value.plan is PlanNeedsChoice) {
      await settings.setPlanConflict(value: true);
    }
  }

  /// Backs up (when turned on), then runs the body and nutrition syncs (each
  /// has its own rule for when it sends). Never throws.
  Future<void> run() async {
    await _runBackup();
    if (!_ref.mounted) return;
    try {
      await _ref.read(bodySyncProvider).run();
    } on Object {
      // The body sync reports its own errors and can't break the backup.
    }
    if (!_ref.mounted) return;
    try {
      await _ref.read(nutritionSyncProvider).run();
    } on Object {
      // Same for nutrition.
    }
  }

  void _planChanged() {
    if (!_ref.mounted) return;
    _ref
      ..invalidate(nextWorkoutControllerProvider)
      ..invalidate(activeWorkoutControllerProvider)
      ..invalidate(planEditorControllerProvider)
      ..invalidate(progressOverviewProvider)
      ..invalidate(exerciseHistoryProvider);
  }

  Future<void> _runBackup() async {
    final settings = _ref.read(backupSettingsProvider);
    if (_running || !settings.enabled) return;
    if (!_ref.read(accountSessionProvider).isSignedIn) {
      _ref
          .read(backupStatusProvider.notifier)
          .update(const BackupStatus(state: BackupState.signInAgain));
      return;
    }
    _running = true;
    try {
      await _resumeRestore(settings);
      if (!_ref.mounted) return;
      final queue = _ref.read(backupQueueProvider);
      final before =
          await queue.pendingCount() +
          await _ref.read(notesQueueProvider).pendingCount();
      final status = await RunBackup(
        remote: _ref.read(backupRemoteProvider),
        queue: queue,
        notes: _ref.read(notesQueueProvider),
        settings: settings,
        workouts: _ref.read(localWorkoutRepositoryProvider),
        onPlanChanged: _planChanged,
      )();
      if (!_ref.mounted) return;
      _ref.read(backupStatusProvider.notifier).update(status);
      switch (status.state) {
        case BackupState.upToDate:
          _failures = 0;
          _retry?.cancel();
          if (before > 0) unawaited(Analytics.capture('backup_synced'));
        case BackupState.waiting:
          _failures++;
          _retry?.cancel();
          _retry = Timer(backoff(_failures), () => unawaited(run()));
          if (_failures == 1) {
            unawaited(
              Analytics.capture('backup_failed', {'reason': 'network'}),
            );
          }
        case BackupState.failed:
          _failures = 0;
          _retry?.cancel();
          unawaited(Analytics.capture('backup_failed', {'reason': 'refused'}));
        case BackupState.signInAgain:
          unawaited(Analytics.capture('backup_failed', {'reason': 'signin'}));
        case BackupState.off:
          break;
      }
    } finally {
      _running = false;
    }
  }
}
