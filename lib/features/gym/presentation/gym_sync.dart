import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/config/env.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/media/cloudinary_url.dart';
import 'package:gym_tracker/core/media/media_cache.dart';
import 'package:gym_tracker/core/network/connectivity.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/router/link_guard.dart';
import 'package:gym_tracker/core/ui/app_toast.dart';
import 'package:gym_tracker/features/backup/data/in_memory_backup.dart';
import 'package:gym_tracker/features/backup/presentation/backup_sync.dart';
import 'package:gym_tracker/features/gym/data/plan_save_queue.dart';
import 'package:gym_tracker/features/gym/data/repositories/gym_workout_repository.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_media.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_plan.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_media_repository.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_plan_repository.dart';
import 'package:gym_tracker/features/gym/domain/repositories/picture_catalog_repository.dart';
import 'package:gym_tracker/features/gym/domain/repositories/session_outbox.dart';
import 'package:gym_tracker/features/gym/domain/usecases/restore_gym_history.dart';
import 'package:gym_tracker/features/gym/domain/usecases/solo_pictures.dart';
import 'package:gym_tracker/features/gym/domain/usecases/sync_gym_media.dart';
import 'package:gym_tracker/features/gym/domain/usecases/sync_gym_plan.dart';
import 'package:gym_tracker/features/gym/domain/usecases/upload_sessions.dart';
import 'package:gym_tracker/features/gym/presentation/gym_logos.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym/presentation/message_providers.dart';
import 'package:gym_tracker/features/workout/domain/repositories/workout_repository.dart';
import 'package:gym_tracker/features/workout/presentation/active_workout_controller.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/features/workout/presentation/plan_editor_controller.dart';
import 'package:gym_tracker/features/workout/presentation/progress_controller.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// Override in tests: `gymPlanRepositoryProvider.overrideWithValue(fake)`.
final gymPlanRepositoryProvider = Provider<GymPlanRepository>(
  (ref) => Dependencies.gymPlanRepository,
);
final gymPlanStoreProvider = Provider<GymPlanStore>(
  (ref) => Dependencies.gymPlanStore,
);
final sessionOutboxProvider = Provider<SessionOutbox>(
  (ref) => Dependencies.sessionOutbox,
);
final sessionUploaderProvider = Provider<SessionUploader>(
  (ref) => Dependencies.sessionUploader,
);

final gymMediaRepositoryProvider = Provider<GymMediaRepository>(
  (ref) => Dependencies.gymMediaRepository,
);
final gymMediaStoreProvider = Provider<GymMediaStore>(
  (ref) => Dependencies.gymMediaStore,
);

/// Whether gym-chosen pictures can show at all: they need the picture
/// library's cloud name (`CLOUDINARY_CLOUD_NAME`). Off: bundled pictures only.
final gymPicturesEnabledProvider = Provider<bool>(
  (ref) => Env.cloudinaryCloudName.isNotEmpty,
);

/// Turns a picture library public id into an image, through the phone's
/// picture cache; null when the id or the cloud name is refused (the screen
/// then shows the bundled drawing). Override in tests with in-memory images.
typedef GymPictureImage = ImageProvider? Function(
  String publicId,
  PictureSize size,
);

final gymPictureImageProvider = Provider<GymPictureImage>(
  (ref) => (publicId, size) {
    final url = CloudinaryUrl.picture(
      cloudName: Env.cloudinaryCloudName,
      publicId: publicId,
      size: size,
    );
    return url == null ? null : CachedMediaImage(url);
  },
);

/// What the active gym chose to show on exercise screens, from the phone's
/// copy (works offline); [GymSync.syncMedia] refreshes it. Solo, or with the
/// feature off: [GymMedia.empty]. Never an error.
final pictureCatalogProvider = Provider<PictureCatalogRepository>(
  (ref) => Dependencies.pictureCatalog,
);

/// The solo member's own picture choices (on the phone only).
final soloPicturesProvider = Provider<SoloPictures>(
  (ref) => SoloPictures(ref.watch(gymMediaStoreProvider)),
);

/// A solo member (no gym, so no captain) chooses pictures themselves;
/// in a gym the captain does, in the dashboard.
final canChoosePicturesProvider = Provider<bool>(
  (ref) =>
      ref.watch(activeMembershipProvider) == null &&
      ref.watch(gymPicturesEnabledProvider),
);

final activeGymMediaProvider = FutureProvider<GymMedia>((ref) async {
  final membership = ref.watch(activeMembershipProvider);
  if (!ref.watch(gymPicturesEnabledProvider)) return GymMedia.empty;
  if (membership == null) return await ref.watch(soloPicturesProvider).load();
  return await SyncGymMedia(
    ref.watch(gymMediaRepositoryProvider),
    ref.watch(gymMediaStoreProvider),
  ).read(membership.gym.id);
});

/// Each exercise's cover: the first picture the gym (or the solo member)
/// chose, as a thumbnail. Exercises without one are not in the map (their
/// bundled drawing shows).
final exerciseCoversProvider = Provider<Map<String, ImageProvider>>((ref) {
  final media = ref.watch(activeGymMediaProvider).value;
  if (media == null || media.isEmpty) return const {};
  final toImage = ref.watch(gymPictureImageProvider);
  final ids = {for (final p in media.allPictures) p.exerciseId};
  return {
    for (final id in ids)
      if (media.picturesFor(id).firstOrNull case final first?)
        id: ?toImage(first.publicId, PictureSize.thumb),
  };
});

/// The membership of the active gym workspace, or null when training solo.
/// Only changes when the membership itself does (not on every refresh).
final activeMembershipProvider = Provider<Membership?>((ref) {
  final m = ref.watch(
    gymControllerProvider.select((s) => s.value?.activeMembership),
  );
  return m != null && m.isActive ? m : null;
});

/// What the active membership allows in the plan editor; the server checks
/// it again, this only hides and locks what would be refused.
final gymPlanPermissionsProvider = Provider<PlanPermissions>(
  (ref) => PlanPermissions.of(ref.watch(activeMembershipProvider)),
);

WorkoutRepository _scopedWorkoutRepository(Ref ref) {
  final inner = ref.watch(localWorkoutRepositoryProvider);
  final membership = ref.watch(activeMembershipProvider);
  if (membership == null) return inner;
  return GymWorkoutRepository(
    // The gym's own workout in progress and chosen day.
    inner: inner.inWorkspace(membership.id),
    remote: ref.watch(gymPlanRepositoryProvider),
    store: ref.watch(gymPlanStoreProvider),
    outbox: ref.watch(sessionOutboxProvider),
    membership: membership,
  );
}

/// Put in the app's `ProviderScope`: the workout screens then read the gym's
/// plan while a gym workspace is active.
final List<Override> gymProviderOverrides = [
  workoutRepositoryProvider.overrideWith(_scopedWorkoutRepository),
  planPermissionsProvider.overrideWith(
    (ref) => ref.watch(gymPlanPermissionsProvider),
  ),
  workoutFinishedHookProvider.overrideWith(
    (ref) => () async {
      await ref.read(gymSyncProvider).afterWorkout();
    },
  ),
];

/// The gym history restore's position on this phone.
final gymHistoryCursorProvider = Provider<GymHistoryCursorStore>(
  (ref) => Dependencies.gymHistoryCursor,
);

/// How many workouts the last finished history restore brought back; the
/// host shows the toast when it changes to a number above 0.
final historyRestoredToastProvider =
    NotifierProvider<_RestoredCount, ({int count, int seq})>(
      _RestoredCount.new,
    );

class _RestoredCount extends Notifier<({int count, int seq})> {
  @override
  ({int count, int seq}) build() => (count: 0, seq: 0);
  void show(int count) => state = (count: count, seq: state.seq + 1);
}

/// Counts "your captain updated your plan" moments; the host shows the toast.
final planUpdatedToastProvider = NotifierProvider<_Counter, int>(_Counter.new);

class _Counter extends Notifier<int> {
  @override
  int build() => 0;
  void bump() => state++;
}

final gymSyncProvider = Provider<GymSync>((ref) {
  final sync = GymSync(ref);
  ref.onDispose(sync.dispose);
  return sync;
});

/// Keeps the active gym's plan up to date and uploads finished workouts.
/// Nothing here throws: a failure leaves the phone's copy and the queue as
/// they are, and the next trigger (app start, back online, a workout ends,
/// the back-off timer) tries again.
class GymSync {
  new(this._ref);

  final Ref _ref;
  Timer? _retry;
  int _failures = 0;
  bool _uploading = false;

  /// 30 s, 1 min, 2 min … at most 15 min.
  static Duration backoff(int failures) => Duration(
    seconds: (30 * (1 << (failures - 1).clamp(0, 5))).clamp(30, 15 * 60),
  );

  void dispose() => _retry?.cancel();

  Future<void>? _restoring;

  /// After a recovery code, brings the person's workouts back onto the
  /// phone (docs/designs/gym_history_restore.md). Runs from every sync
  /// trigger until finished, then looks for newer rows once a day. Never
  /// throws; a call while one runs gets that run.
  Future<void> restoreHistory() =>
      _restoring ??= _restoreHistory().whenComplete(() => _restoring = null);

  Future<void> _restoreHistory() async {
    if (!_ref.read(accountSessionProvider).isSignedIn) return;
    final sink = _ref.read(restoreSinkProvider);
    // No phone database: nothing to restore into.
    if (sink is EmptyRestoreSink) return;
    // With backup on, the backup restore brings the same rows (and more).
    if (_ref.read(backupSettingsProvider).enabled) return;
    final bool on;
    try {
      on = await FeatureFlags.isEnabled(Flags.gymHistoryRestore);
    } on Object {
      return;
    }
    if (!on || !_ref.mounted) return;
    final result = await RestoreGymHistory(
      remote: _ref.read(backupRemoteProvider),
      sink: sink,
      store: _ref.read(gymHistoryCursorProvider),
    )(onPage: _historyChanged);
    if (!_ref.mounted) return;
    switch (result) {
      case null || Failed():
        return;
      case Success(:final value) when value.added > 0:
        _historyChanged();
        _ref.read(historyRestoredToastProvider.notifier).show(value.added);
        unawaited(
          Analytics.capture('gym_history_restored', {
            'added_bucket': restoredBucket(value.added),
            'skipped': value.skipped,
          }),
        );
      case Success():
        return;
    }
  }

  /// The screens that show history read it again.
  void _historyChanged() {
    if (!_ref.mounted) return;
    _ref
      ..invalidate(nextWorkoutControllerProvider)
      ..invalidate(progressOverviewProvider);
  }

  /// The number of workouts that came back, as a range (no exact count).
  static String restoredBucket(int n) => switch (n) {
    <= 10 => '1_10',
    <= 50 => '11_50',
    <= 200 => '51_200',
    _ => '200_plus',
  };

  /// Asks the server for the active gym's plan and applies it by the rules
  /// of the decision doc: the captain's plan replaces ours, the waiting
  /// workout stays, a workout in progress waits until it ends.
  Future<void> syncPlan() async {
    final membership = _ref.read(activeMembershipProvider);
    if (membership == null) return;
    final sync = SyncGymPlan(
      _ref.read(gymPlanRepositoryProvider),
      _ref.read(gymPlanStoreProvider),
      _ref.read(localWorkoutRepositoryProvider).inWorkspace(membership.id),
    );
    // In the same line as the member's edits: a sync never races a save.
    final result = await PlanSaveQueue.exclusive(
      membership.id,
      () => sync(membership.id),
    );
    if (!_ref.mounted || result is! Success<PlanSyncOutcome>) return;
    _applied(result.value);
  }

  /// Refreshes the phone's copy of the active gym's media (pictures). A
  /// failure keeps the copy; the screens never see an error.
  Future<void> syncMedia() async {
    final membership = _ref.read(activeMembershipProvider);
    if (membership == null || !_ref.read(gymPicturesEnabledProvider)) return;
    final result = await SyncGymMedia(
      _ref.read(gymMediaRepositoryProvider),
      _ref.read(gymMediaStoreProvider),
    )(membership.gym.id);
    if (!_ref.mounted || !result.changed) return;
    // Still the same gym: show the new choice.
    if (_ref.read(activeMembershipProvider)?.gym.id == membership.gym.id) {
      _ref.invalidate(activeGymMediaProvider);
    }
  }

  Future<void> afterWorkout() async {
    final membership = _ref.read(activeMembershipProvider);
    if (membership != null) {
      final result = await SyncGymPlan(
        _ref.read(gymPlanRepositoryProvider),
        _ref.read(gymPlanStoreProvider),
        _ref.read(localWorkoutRepositoryProvider).inWorkspace(membership.id),
      ).applyPending(membership.id);
      if (_ref.mounted && result is Success<PlanSyncOutcome>) {
        // The toast was already owed when the change was set aside.
        _applied(result.value, toastNow: result.value.replaced);
      }
    }
    await uploadPending();
    // Backing up the member's own training (when they turned it on).
    await _ref.read(backupSyncProvider).run();
  }

  void _applied(PlanSyncOutcome outcome, {bool toastNow = false}) {
    if (outcome.replaced) {
      _ref
        ..invalidate(nextWorkoutControllerProvider)
        ..invalidate(planEditorControllerProvider)
        ..invalidate(progressOverviewProvider);
    }
    if (outcome.uploaded || outcome.dropped) {
      // A plan edit made offline: sent, or refused (the captain's plan won).
      unawaited(
        Analytics.capture('gym_plan_offline_edit_synced', {
          'result': outcome.uploaded ? 'uploaded' : 'dropped',
        }),
      );
    }
    if (outcome.replaced || outcome.deferred) {
      unawaited(
        Analytics.capture('gym_plan_synced', {
          'replaced': outcome.replaced,
          'deferred': outcome.deferred,
        }),
      );
    }
    // A change that waits for the workout to end says so when it arrives.
    if ((outcome.toast && !outcome.deferred) || toastNow) {
      _ref.read(planUpdatedToastProvider.notifier).bump();
      unawaited(Analytics.capture('gym_plan_updated_shown'));
    }
  }

  /// Sends the finished workouts waiting in the queue.
  Future<void> uploadPending() async {
    if (_uploading || !_ref.read(accountSessionProvider).isSignedIn) return;
    _uploading = true;
    try {
      final before = await _ref.read(sessionOutboxProvider).load();
      final waiting = before is Success<List<OutboxEntry>>
          ? before.value.length
          : 0;
      if (waiting == 0) return;
      final result = await UploadSessions(
        _ref.read(sessionOutboxProvider),
        _ref.read(sessionUploaderProvider),
      )();
      if (!_ref.mounted) return;
      switch (result) {
        case Success(:final value):
          _failures = 0;
          _retry?.cancel();
          unawaited(
            Analytics.capture('gym_sessions_uploaded', {
              'count': waiting - value,
              'left': value,
            }),
          );
        case Failed():
          _failures++;
          _retry?.cancel();
          _retry = Timer(backoff(_failures), () => unawaited(uploadPending()));
      }
    } finally {
      _uploading = false;
    }
  }
}

/// Starts the syncing when the app opens, when the active gym changes, when
/// the app comes back, and when the network returns; shows the toast.
class GymSyncHost extends ConsumerStatefulWidget {
  const new({required this.child, this.onlineChanges, super.key});

  final Widget child;

  /// Defaults to the device connectivity; tests pass their own stream.
  final Stream<bool>? onlineChanges;

  @override
  ConsumerState<GymSyncHost> createState() => _GymSyncHostState();
}

class _GymSyncHostState extends ConsumerState<GymSyncHost>
    with WidgetsBindingObserver, IgnoresLinks {
  StreamSubscription<bool>? _online;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _online = (widget.onlineChanges ?? ConnectivityStatus.onlineChanges)
        .where((online) => online)
        .listen((_) => _run());
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
    // A join, a refresh or the flag turning on that asks for other logos.
    ref
      ..listenManual(
        gymControllerProvider.select((s) => gymLogoWants(s.value)),
        (_, _) {
          unawaited(ref.read(gymLogoSyncProvider).sync());
        },
      )
      ..listenManual(gymLogosEnabledProvider, (_, on) {
        if (on) unawaited(ref.read(gymLogoSyncProvider).sync());
      });
  }

  void _run() {
    if (!mounted) return;
    final sync = ref.read(gymSyncProvider);
    // The gyms' names, colours and logos follow on resume and when the
    // network returns, not only on a cold start (gym_logo.md §2). A logo
    // that failed before is tried again even when nothing changed.
    unawaited(_refreshThenLogos());
    unawaited(sync.syncPlan());
    unawaited(sync.syncMedia());
    unawaited(sync.uploadPending());
    unawaited(sync.restoreHistory());
    unawaited(ref.read(backupSyncProvider).run());
    // Messages written offline go out (a cheap read when none wait).
    unawaited(ref.read(messageSyncProvider).drain());
  }

  Future<void> _refreshThenLogos() async {
    if (!mounted || !ref.read(accountSessionProvider).isSignedIn) return;
    await ref.read(gymControllerProvider.notifier).refresh();
    if (!mounted) return;
    await ref.read(gymLogoSyncProvider).sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _run();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_online?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref
      ..listen(activeMembershipProvider, (previous, next) {
        // Another gym (or solo): the screens read another plan.
        if (previous?.id != next?.id) {
          ref
            ..invalidate(activeWorkoutControllerProvider)
            ..invalidate(nextWorkoutControllerProvider)
            ..invalidate(planEditorControllerProvider)
            ..invalidate(progressOverviewProvider);
        }
        if (next != null) _run();
      })
      ..listen(historyRestoredToastProvider, (previous, next) {
        if (previous?.seq == next.seq || next.count <= 0) return;
        AppToast.show(
          context.l10n.gymHistoryRestored(next.count),
          direction: Directionality.of(context),
        );
      })
      ..listen(planUpdatedToastProvider, (previous, next) {
        if (previous == next) return;
        AppToast.show(
          context.l10n.planUpdatedByCaptain,
          direction: Directionality.of(context),
        );
      });
    return widget.child;
  }
}
