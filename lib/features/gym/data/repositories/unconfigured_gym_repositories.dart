import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/domain/entities/account_session.dart';
import 'package:gym_tracker/features/gym/domain/entities/checkin.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_fee.dart';
import 'package:gym_tracker/features/gym/domain/entities/coaching.dart';
import 'package:gym_tracker/features/gym/domain/entities/invite_code.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/gym/domain/repositories/account_repository.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_repository.dart';

/// Used until `Dependencies.init` runs, in widget tests and when the env file
/// has no Supabase values: joining cannot work, and nothing crashes.
class UnconfiguredGymRepository implements GymRepository {
  const new();

  @override
  Future<Result<RedeemOutcome>> redeem(InviteCode code) async =>
      const Failed(NetworkFailure());

  @override
  Future<Result<List<Membership>>> loadMemberships() async =>
      const Success(<Membership>[]);

  @override
  Future<Result<void>> setCoachRequestName(
    String requestId,
    String name,
  ) async => const Failed(NetworkFailure());

  @override
  Future<Result<List<CoachJoinRequest>>> loadCoachRequests() async =>
      const Success(<CoachJoinRequest>[]);

  @override
  Future<Result<void>> cancelCoachRequest(String requestId) async =>
      const Failed(NetworkFailure());

  @override
  Future<Result<CoachingInfo>> loadCoaching(String membershipId) async =>
      const Failed(NetworkFailure());

  @override
  Future<Result<void>> setCoachSharing(
    String membershipId, {
    required bool on,
  }) async => const Failed(NetworkFailure());

  @override
  Future<Result<void>> leave(String membershipId) async =>
      const Failed(NetworkFailure());

  @override
  Future<Result<CheckinState>> loadCheckinState(String membershipId) async =>
      const Failed(NetworkFailure());

  @override
  Future<Result<CoachFeeStatus?>> loadCoachFee(String membershipId) async =>
      const Failed(NetworkFailure());

  @override
  Future<Result<List<Checkin>>> loadCheckins(
    String membershipId, {
    int limit = 12,
  }) async => const Failed(NetworkFailure());

  @override
  Future<Result<CheckinReceipt>> submitCheckin(
    String membershipId,
    CheckinDraft draft,
  ) async => const Failed(NetworkFailure());

  @override
  Future<Result<void>> stopSharingCheckin(
    String checkinId, {
    required bool withPhotos,
  }) async => const Failed(NetworkFailure());

  @override
  Future<Result<void>> removeCheckinNutrition(String checkinId) async =>
      const Failed(NetworkFailure());
}

/// Signed out, always; every action fails with a network failure.
class UnconfiguredAccountRepository implements AccountRepository {
  const new();

  @override
  AccountSession get session => AccountSession.signedOut;

  @override
  Stream<AccountSession> get sessionChanges => const Stream.empty();

  @override
  Future<Result<void>> signOut() async => const Success(null);

  @override
  Future<Result<void>> addEmail(String email) async =>
      const Failed(NetworkFailure());

  @override
  Future<Result<void>> sendCode(String email) async =>
      const Failed(NetworkFailure());

  @override
  Future<Result<void>> verifyCode(String email, String code) async =>
      const Failed(NetworkFailure());

  @override
  bool isReviewEmail(String email) => false;

  @override
  Future<Result<void>> deleteAccount() async => const Failed(NetworkFailure());
}
