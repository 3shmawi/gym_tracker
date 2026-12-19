import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/domain/entities/coaching.dart';
import 'package:gym_tracker/features/gym/domain/entities/invite_code.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';

/// The server side of gyms and coaches: joining with a code, reading
/// memberships, and the person's side of online coaching. Never throws; an
/// `InviteFailure` says why a code was refused.
abstract interface class GymRepository {
  /// Signs in anonymously when there is no session yet, then redeems [code].
  /// A gym code joins ([Joined]); a coach link sends a join request
  /// ([CoachRequested]). The same phone retrying a code it already used gets
  /// the same answer.
  Future<Result<RedeemOutcome>> redeem(InviteCode code);

  /// The person's memberships, active and ended. Empty without a session.
  Future<Result<List<Membership>>> loadMemberships();

  /// Puts the person's name on a pending request (`set_coach_request_name`).
  Future<Result<void>> setCoachRequestName(String requestId, String name);

  /// The person's last requests to coaches (`my_coach_join_requests`).
  Future<Result<List<CoachJoinRequest>>> loadCoachRequests();

  /// Takes back a pending request (`cancel_coach_join_request`). A request
  /// the coach already answered is not an error.
  Future<Result<void>> cancelCoachRequest(String requestId);

  /// What the client sees of their own coaching (`my_coaching`).
  Future<Result<CoachingInfo>> loadCoaching(String membershipId);

  /// Turns "share my solo workouts with my coach" on or off
  /// (`set_coach_sharing`).
  Future<Result<void>> setCoachSharing(String membershipId, {required bool on});

  /// Ends the person's own membership (`leave_gym`). The person keeps their
  /// workouts.
  Future<Result<void>> leave(String membershipId);
}
