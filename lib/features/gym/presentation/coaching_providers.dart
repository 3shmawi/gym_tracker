import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/domain/entities/coaching.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/gym/domain/usecases/coaching_usecases.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym/presentation/gym_sync.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';

/// Whether online coaching shows (`Flags.onlineCoaching`): coach links, "My
/// coaches" and the coach card. Starts from the answer kept on the phone (no
/// flicker), then asks PostHog once and remembers what it said. Off when the
/// flag service has no value.
final onlineCoachingEnabledProvider =
    NotifierProvider<OnlineCoachingFlag, bool>(OnlineCoachingFlag.new);

class OnlineCoachingFlag extends Notifier<bool> {
  @override
  bool build() {
    unawaited(_refresh());
    return Dependencies.flagCache.read(Flags.onlineCoaching) ?? false;
  }

  Future<void> _refresh() async {
    final bool enabled;
    try {
      enabled = await FeatureFlags.isEnabled(Flags.onlineCoaching);
    } on Object {
      return; // Keep the last known answer.
    }
    if (!ref.mounted) return;
    await Dependencies.flagCache.write(Flags.onlineCoaching, value: enabled);
    if (ref.mounted && state != enabled) state = enabled;
  }
}

/// The person's requests to coaches (Profile → My coaches). Empty with the
/// flag off or nobody signed in. Reloaded on the real-time `requests` signal,
/// on resume and by pull-to-refresh; a refresh keeps what is on screen until
/// the answer arrives.
final AsyncNotifierProvider<CoachRequestsController, List<CoachJoinRequest>>
coachRequestsControllerProvider =
    AsyncNotifierProvider.autoDispose<
      CoachRequestsController,
      List<CoachJoinRequest>
    >(CoachRequestsController.new, retry: (_, _) => null);

class CoachRequestsController extends AsyncNotifier<List<CoachJoinRequest>> {
  @override
  Future<List<CoachJoinRequest>> build() async {
    if (!ref.watch(onlineCoachingEnabledProvider) ||
        !ref.watch(accountSessionProvider).isSignedIn) {
      return const [];
    }
    return await _load(known: const {});
  }

  Future<List<CoachJoinRequest>> _load({required Set<String> known}) async {
    final result = await LoadCoachRequests(ref.read(gymRepositoryProvider))(
      knownPending: known,
    );
    switch (result) {
      case Success(:final value):
        if (value.accepted) _accepted();
        return value.requests;
      case Failed(:final failure):
        throw failure;
    }
  }

  /// A request this phone saw waiting is accepted: the new membership comes
  /// from the server (and with it the coach workspace).
  void _accepted() {
    unawaited(Analytics.capture('coach_joined'));
    unawaited(ref.read(gymControllerProvider.notifier).refresh());
  }

  Future<void>? _reloading;

  /// Asks again; a failure keeps the list shown, a first load that failed
  /// loads like opening the screen.
  Future<void> refresh() =>
      _reloading ??= _refresh().whenComplete(() => _reloading = null);

  Future<void> _refresh() async {
    final current = state.value;
    if (current == null) {
      ref.invalidateSelf();
      return;
    }
    final known = {
      for (final r in current)
        if (r.isPending) r.id,
    };
    try {
      final next = await _load(known: known);
      if (ref.mounted) state = AsyncData(next);
    } on Object {
      // Keep what is shown.
    }
  }

  /// Takes back a request. Null on success, else the failure to show.
  Future<AppFailure?> cancel(String requestId) async {
    final result = await CancelCoachRequest(ref.read(gymRepositoryProvider))(
      requestId,
    );
    if (!ref.mounted) return null;
    switch (result) {
      case Success():
        unawaited(Analytics.capture('coach_request_cancelled'));
        await refresh();
        return null;
      case Failed(:final failure):
        return failure;
    }
  }
}

/// What the client sees about their own coaching, for the coach card (the
/// active workspace is a coach membership). The phone has no copy: the
/// switch and the phone line come from the server.
final AsyncNotifierProvider<CoachCardController, CoachingInfo>
coachCardControllerProvider =
    AsyncNotifierProvider.autoDispose<CoachCardController, CoachingInfo>(
      CoachCardController.new,
      retry: (_, _) => null,
    );

class CoachCardController extends AsyncNotifier<CoachingInfo> {
  String? _membershipId;

  @override
  Future<CoachingInfo> build() async {
    final membership = ref.watch(activeMembershipProvider);
    if (membership == null || !membership.gym.isCoach || !membership.isActive) {
      throw const NotFoundFailure();
    }
    _membershipId = membership.id;
    final result = await ref
        .read(gymRepositoryProvider)
        .loadCoaching(membership.id);
    switch (result) {
      case Success(:final value):
        return value;
      case Failed(:final failure):
        throw failure;
    }
  }

  /// Turns sharing on or off. The switch moves at once and goes back if the
  /// server refused. Null on success, else the failure to show.
  Future<AppFailure?> setSharing({required bool on}) async {
    final id = _membershipId;
    final before = state.value;
    if (id == null || before == null) return const NotFoundFailure();
    state = AsyncData(
      CoachingInfo(
        sharesSoloSince: on ? (before.sharesSoloSince ?? DateTime.now()) : null,
        contactPhone: before.contactPhone,
      ),
    );
    final result = await SetCoachSharing(ref.read(gymRepositoryProvider))(
      id,
      on: on,
    );
    if (!ref.mounted) return null;
    switch (result) {
      case Success():
        unawaited(Analytics.capture('coach_solo_sharing_changed', {'on': on}));
        return null;
      case Failed(:final failure):
        state = AsyncData(before);
        return failure;
    }
  }

  /// Leaves the coach and goes back to solo. Null on success.
  Future<AppFailure?> leave() async {
    final id = _membershipId;
    if (id == null) return const NotFoundFailure();
    final result = await LeaveCoach(
      ref.read(gymRepositoryProvider),
      ref.read(gymLocalRepositoryProvider),
      workouts: ref.read(localWorkoutRepositoryProvider),
    )(id);
    if (!ref.mounted) {
      return null;
    }
    switch (result) {
      case Success():
        unawaited(Analytics.capture('coach_left'));
        // The controller starts again from the phone's copy, which now says
        // ended and solo.
        ref.invalidate(gymControllerProvider);
        return null;
      case Failed(:final failure):
        return failure;
    }
  }
}

/// The active workspace, when it is a coach's space.
final activeCoachMembershipProvider = Provider<Membership?>((ref) {
  final membership = ref.watch(activeMembershipProvider);
  return membership != null && membership.gym.isCoach && membership.isActive
      ? membership
      : null;
});
