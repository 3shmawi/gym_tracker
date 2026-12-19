import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/domain/entities/coaching.dart';
import 'package:gym_tracker/features/gym/domain/entities/invite_code.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/gym/domain/usecases/redeem_invite.dart';
import 'package:gym_tracker/features/gym/presentation/coaching_providers.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';

/// How the code reached the app. Only the way is sent to analytics, never the
/// code.
enum JoinVia {
  scan,
  link,
  code;

  /// The word for `coach_link_opened`: link, scan or typed.
  String get coachSource => this == code ? 'typed' : name;
}

sealed class JoinState {
  const new();
}

final class JoinIdle extends JoinState {
  const new();
}

final class JoinSubmitting extends JoinState {
  const new();
}

final class JoinRefused extends JoinState {
  const new(this.failure);

  final AppFailure failure;
}

final class JoinDone extends JoinState {
  const new(this.joined);

  final JoinedGym joined;
}

final NotifierProvider<JoinController, JoinState> joinControllerProvider =
    NotifierProvider<JoinController, JoinState>(JoinController.new);

/// A coach link was accepted: a join request waits for the coach. The person
/// is not a member yet.
final class JoinRequested extends JoinState {
  const new(this.request);

  final CoachRequest request;
}

/// Redeems a code. One try at a time: a second tap while the first is on its
/// way does nothing.
class JoinController extends Notifier<JoinState> {
  @override
  JoinState build() => const JoinIdle();

  Future<void> redeem(InviteCode code, {required JoinVia via}) async {
    if (state is JoinSubmitting) return;
    // A coach link with online coaching off is not a code: never sent.
    if (code.isCoachLink && !ref.read(onlineCoachingEnabledProvider)) {
      state = const JoinRefused(InviteFailure(InviteProblem.invalid));
      return;
    }
    state = const JoinSubmitting();
    unawaited(
      code.isCoachLink
          ? Analytics.capture('coach_link_opened', {'source': via.coachSource})
          : Analytics.capture('gym_join_started', {'via': via.name}),
    );
    final result = await RedeemInvite(
      ref.read(gymRepositoryProvider),
      ref.read(gymLocalRepositoryProvider),
    )(code);
    if (!ref.mounted) return;
    switch (result) {
      case Success(value: Joined(:final joined)):
        unawaited(Analytics.capture('gym_joined', {'via': via.name}));
        ref.invalidate(gymControllerProvider);
        state = JoinDone(joined);
      case Success(value: CoachRequested(:final request)):
        unawaited(Analytics.capture('coach_join_requested'));
        ref.invalidate(coachRequestsControllerProvider);
        state = JoinRequested(request);
      case Failed(:final failure):
        final reason = {'reason': reasonOf(failure)};
        unawaited(
          code.isCoachLink
              ? Analytics.capture('coach_join_failed', reason)
              : Analytics.capture('gym_join_failed', reason),
        );
        state = JoinRefused(failure);
    }
  }

  /// Back to the start (after the member read an error).
  void reset() {
    if (state is! JoinSubmitting) state = const JoinIdle();
  }

  /// A fixed word for analytics: never the failure's text or cause.
  static String reasonOf(AppFailure failure) => switch (failure) {
    InviteFailure(:final problem) => problem.name,
    CoachRequestFailure(:final problem) => problem.name,
    NetworkFailure() || TimeoutFailure() => 'offline',
    _ => 'error',
  };
}
