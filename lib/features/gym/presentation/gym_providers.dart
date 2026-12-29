import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/push/push_service.dart';
import 'package:gym_tracker/features/backup/presentation/backup_sync.dart';
import 'package:gym_tracker/features/body/domain/usecases/set_body_share.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/gym/domain/entities/account_session.dart';
import 'package:gym_tracker/features/gym/domain/entities/workspace.dart';
import 'package:gym_tracker/features/gym/domain/repositories/account_repository.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_local_repository.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_repository.dart';
import 'package:gym_tracker/features/gym/domain/usecases/end_account.dart';
import 'package:gym_tracker/features/gym/domain/usecases/gym_after_sign_in.dart';
import 'package:gym_tracker/features/gym/domain/usecases/refresh_memberships.dart';
import 'package:gym_tracker/features/gym/domain/usecases/switch_workspace.dart';
import 'package:gym_tracker/features/gym/presentation/gym_sync.dart';
import 'package:gym_tracker/features/notes/presentation/notes_providers.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_providers.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';

/// Override in tests: `gymRepositoryProvider.overrideWithValue(fake)`.
final gymRepositoryProvider = Provider<GymRepository>(
  (ref) => Dependencies.gymRepository,
);
final accountRepositoryProvider = Provider<AccountRepository>(
  (ref) => Dependencies.accountRepository,
);
final gymLocalRepositoryProvider = Provider<GymLocalRepository>(
  (ref) => Dependencies.gymLocalRepository,
);

/// Override in tests: `pushServiceProvider.overrideWithValue(fake)`.
final pushServiceProvider = Provider<PushService>(
  (ref) => Dependencies.pushService,
);

/// Who is signed in. Follows the repository's changes, including the server
/// refusing to refresh a session (revoked, expired, deleted): the person is
/// then solo again.
final accountSessionProvider =
    NotifierProvider<AccountSessionNotifier, AccountSession>(
      AccountSessionNotifier.new,
    );

class AccountSessionNotifier extends Notifier<AccountSession> {
  @override
  AccountSession build() {
    final account = ref.watch(accountRepositoryProvider);
    final local = ref.watch(gymLocalRepositoryProvider);
    final sub = account.sessionChanges.listen((next) {
      final wasSignedIn = state.isSignedIn;
      state = next;
      // The gym state rebuilds by itself (it watches this provider, and is
      // empty while signed out); only the phone's copy needs clearing.
      if (wasSignedIn && !next.isSignedIn) {
        // Another account on this phone starts with a clean memory.
        unawaited(ref.read(bodyConsentStoreProvider).clear());
        unawaited(
          HandleSessionEnded(local, push: ref.read(pushServiceProvider))(),
        );
      }
    });
    ref.onDispose(() => unawaited(sub.cancel()));
    return account.session;
  }
}

/// The active workspace and the gyms to pick from. Starts from the phone's
/// copy (works offline), then asks the server when someone is signed in.
final gymControllerProvider = AsyncNotifierProvider<GymController, GymSnapshot>(
  GymController.new,
  retry: (_, _) => null,
);

class GymController extends AsyncNotifier<GymSnapshot> {
  GymLocalRepository get _local => ref.read(gymLocalRepositoryProvider);

  @override
  Future<GymSnapshot> build() async {
    final session = ref.watch(accountSessionProvider);
    final cached = await LoadGymSnapshot(_local)();
    if (!session.isSignedIn) return const GymSnapshot();
    // After the first state is out, so the screen is never held back by the
    // network.
    unawaited(Future<void>.microtask(refresh));
    return cached;
  }

  Future<AppFailure?>? _refreshing;

  /// Asks the server; offline keeps what the phone has. Returns the failure
  /// so a screen can say "couldn't refresh". A call while one runs gets that
  /// one's answer (start, resume and back online can come together).
  Future<AppFailure?> refresh() =>
      _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  Future<AppFailure?> _refresh() async {
    final account = ref.read(accountRepositoryProvider);
    final result = await RefreshMemberships(
      ref.read(gymRepositoryProvider),
      _local,
      plans: ref.read(gymPlanStoreProvider),
      signedIn: () => account.session.isSignedIn,
    )();
    if (!ref.mounted) return null;
    switch (result) {
      case Success(:final value):
        state = AsyncData(value);
        return null;
      case Failed(:final failure):
        return failure;
    }
  }

  /// Picks where to train. Returns false when the target is not allowed
  /// (not an active membership) or could not be saved.
  Future<bool> switchTo(Workspace target) async {
    final current = state.value ?? const GymSnapshot();
    final result = await SwitchWorkspace(_local)(target, current);
    if (!ref.mounted) return false;
    switch (result) {
      case Success(:final value):
        state = AsyncData(value);
        unawaited(
          Analytics.capture('gym_switched', {
            'to': target is GymWorkspace ? 'gym' : 'solo',
          }),
        );
        return true;
      case Failed():
        return false;
    }
  }
}

/// After an email sign-in brought an account onto this phone: asks the
/// server for the memberships and opens the one gym the person trains in
/// (`gymToOpenAfterSignIn`). Offline or more than one gym: nothing changes.
final openGymAfterSignInProvider = Provider<Future<void> Function()>(
  (ref) => () async {
    final gym = ref.read(gymControllerProvider.notifier);
    if (await gym.refresh() != null) return;
    final snapshot = ref.read(gymControllerProvider).value;
    final target = gymToOpenAfterSignIn(snapshot ?? const GymSnapshot());
    if (target != null) await gym.switchTo(target);
  },
);

/// Signs out, and deletes the account.
final accountActionsProvider = Provider<AccountActions>(AccountActions.new);

class AccountActions {
  const new(this._ref);

  final Ref _ref;

  Future<Result<void>> signOut() async {
    final result = await SignOut(
      _ref.read(accountRepositoryProvider),
      _ref.read(gymLocalRepositoryProvider),
      push: _ref.read(pushServiceProvider),
      plans: _ref.read(gymPlanStoreProvider),
    )();
    if (result is Success<void>) {
      // Downloaded copies of photos from the account go with the session.
      unawaited(_ref.read(bodyPhotoFilesProvider).clearCache());
      // The coach's plans and shares leave with the account.
      await _ref.read(nutritionRepositoryProvider).clearAccountData();
      unawaited(Analytics.capture('account_signed_out'));
      // Analytics.reset() makes a new anonymous id for the next person.
      unawaited(_resetAnalytics());
      _ref.invalidate(gymControllerProvider);
    }
    return result;
  }

  Future<Result<void>> addEmail(String email) =>
      _ref.read(accountRepositoryProvider).addEmail(email);

  Future<Result<void>> deleteAccount({required bool eraseLocalWorkouts}) async {
    final result = await DeleteAccount(
      _ref.read(accountRepositoryProvider),
      _ref.read(gymLocalRepositoryProvider),
      _ref.read(workoutRepositoryProvider),
      notes: _ref.read(notesRepositoryProvider),
      eraseBody: EraseBodyOnPhone(
        _ref.read(bodyRepositoryProvider),
        _ref.read(bodyQueueProvider),
        _ref.read(bodyPhotoFilesProvider),
        _ref.read(bodyConsentStoreProvider),
      ).call,
      push: _ref.read(pushServiceProvider),
      plans: _ref.read(gymPlanStoreProvider),
    )(eraseLocalWorkouts: eraseLocalWorkouts);
    if (result is Success<void>) {
      final nutrition = _ref.read(nutritionRepositoryProvider);
      await nutrition.clearAccountData();
      if (eraseLocalWorkouts) await nutrition.clear();
      unawaited(Analytics.capture('account_deleted'));
      unawaited(_resetAnalytics());
      _ref.invalidate(gymControllerProvider);
      if (eraseLocalWorkouts) _ref.invalidate(nextWorkoutControllerProvider);
    }
    return result;
  }

  /// The reset clears the flags with the old id: once they are loaded for
  /// the new one, backup is asked again, so Settings still offers "Back up
  /// my training" to sign in again (it read off in between).
  Future<void> _resetAnalytics() async {
    await Analytics.reset();
    if (_ref.mounted) _ref.invalidate(trainingBackupEnabledProvider);
  }
}
