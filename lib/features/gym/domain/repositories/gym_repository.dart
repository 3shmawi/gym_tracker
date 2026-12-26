import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/domain/entities/checkin.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_fee.dart';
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

  /// This week's check-in window and whether it was sent
  /// (`my_checkin_state`).
  Future<Result<CheckinState>> loadCheckinState(String membershipId);

  /// The date the coach recorded as paid until (`my_coach_fee`): null when
  /// the coach recorded none. Never an amount.
  Future<Result<CoachFeeStatus?>> loadCoachFee(String membershipId);

  /// The person's own check-ins with this coach, newest week first (at most
  /// [limit]); rows that don't read right are left out.
  Future<Result<List<Checkin>>> loadCheckins(
    String membershipId, {
    int limit = 12,
  });

  /// Sends (or, inside the same window, sends again) the week's check-in
  /// (`submit_checkin`). Closed, too many sends and a measurement the account
  /// doesn't have are `CheckinFailure`s.
  Future<Result<CheckinReceipt>> submitCheckin(
    String membershipId,
    CheckinDraft draft,
  );

  /// Takes the body numbers back out of a sent check-in
  /// (`stop_sharing_checkin`): `body` alone, or with [withPhotos] `all`.
  Future<Result<void>> stopSharingCheckin(
    String checkinId, {
    required bool withPhotos,
  });

  /// Takes the nutrition day counts out of a sent check-in
  /// (`stop_sharing_checkin`, `nutrition`); they stay out on a re-send.
  Future<Result<void>> removeCheckinNutrition(String checkinId);
}
