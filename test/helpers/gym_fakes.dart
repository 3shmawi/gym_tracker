import 'dart:async';

import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/domain/entities/account_session.dart';
import 'package:gym_tracker/features/gym/domain/entities/checkin.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_fee.dart';
import 'package:gym_tracker/features/gym/domain/entities/coaching.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_role.dart';
import 'package:gym_tracker/features/gym/domain/entities/invite_code.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/gym/domain/repositories/account_repository.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_repository.dart';

/// A valid code for tests.
final InviteCode testCode = InviteCode.tryParse('K7M2QX')!;

Membership member({
  String id = 'm1',
  String gym = 'Iron House',
  GymRole role = GymRole.trainee,
  MembershipStatus status = MembershipStatus.active,
  HistoryAfterEnd history = HistoryAfterEnd.readable,
  GymPermissions permissions = const GymPermissions(editTargets: true),
  String? name = 'Mohamed',
  DateTime? endedAt,
  String? color,
  String? gymId,
  String? logoPath,
  DateTime? logoVersion,
}) => Membership(
  id: id,
  gym: Gym(
    id: gymId ?? 'g-$id',
    name: gym,
    historyAfterEnd: history,
    brandColor: color,
    logoPath: logoPath,
    logoVersion: logoVersion,
  ),
  role: role,
  status: status,
  permissions: permissions,
  displayName: name,
  endedAt: endedAt,
);

JoinedGym joinedGym({
  String id = 'm1',
  String gym = 'Iron House',
  GymRole role = GymRole.trainee,
  GymPermissions permissions = const GymPermissions(editTargets: true),
  String? color,
  String? gymId,
  String? logoPath,
  DateTime? logoVersion,
}) => JoinedGym(
  membershipId: id,
  gym: Gym(
    id: gymId ?? 'g-$id',
    name: gym,
    brandColor: color,
    logoPath: logoPath,
    logoVersion: logoVersion,
  ),
  role: role,
  permissions: permissions,
);

/// A join request a coach link sent, for tests.
CoachRequest coachRequest({
  String requestId = 'r1',
  String coachGymId = 'cg1',
  String coachName = 'Sara Ali',
}) => CoachRequest(
  requestId: requestId,
  coachGymId: coachGymId,
  coachName: coachName,
);

/// A request in the person's list, for tests.
CoachJoinRequest coachJoinRequest({
  String id = 'r1',
  String coachGymId = 'cg1',
  String coachName = 'Sara Ali',
  CoachRequestStatus status = CoachRequestStatus.pending,
}) => CoachJoinRequest(
  id: id,
  coachGymId: coachGymId,
  coachName: coachName,
  status: status,
);

/// A coach space membership (the person is a client), for tests.
Membership coachMember({
  String id = 'cm1',
  String coach = 'Sara Ali',
  MembershipStatus status = MembershipStatus.active,
  String? name = 'Mohamed',
  DateTime? endedAt,
}) => Membership(
  id: id,
  gym: Gym(id: 'cg-$id', name: coach, kind: GymKind.coach),
  role: GymRole.trainee,
  status: status,
  permissions: const GymPermissions(editTargets: true),
  displayName: name,
  endedAt: endedAt,
);

/// This week's check-in window, open (Friday 2026-12-18 .. Sunday), for tests.
CheckinState openCheckinState({
  bool submitted = false,
  bool open = true,
  String? checkinId,
}) => CheckinState(
  weekStart: DateTime(2026, 12, 12),
  due: DateTime(2026, 12, 18),
  opens: DateTime.utc(2026, 12, 17, 22),
  closes: DateTime.utc(2026, 12, 20, 21, 59, 59),
  open: open,
  submitted: submitted,
  checkinId: submitted ? (checkinId ?? 'c1') : null,
);

/// A sent check-in, for tests.
Checkin sentCheckin({
  String id = 'c1',
  int mood = 4,
  int? energy = 3,
  int? sleep,
  int? hunger,
  int? adherence = 80,
  String? notes = 'Good week',
  bool bodyShared = false,
  List<String> photoIds = const [],
  String? reply,
  DateTime? week,
}) => Checkin(
  id: id,
  weekStart: week ?? DateTime(2026, 12, 12),
  submittedAt: DateTime.utc(2026, 12, 18, 9),
  mood: mood,
  energy: energy,
  sleep: sleep,
  hunger: hunger,
  adherence: adherence,
  notes: notes,
  bodyShared: bodyShared,
  photoIds: photoIds,
  coachReply: reply,
  repliedAt: reply == null ? null : DateTime.utc(2026, 12, 19, 8),
);

/// A gym backend that answers from a script and remembers what it was asked.
class FakeGymRepository implements GymRepository {
  new({Result<Object>? redeemResult, Result<List<Membership>>? memberships})
    : redeemResult = redeemResult ?? Success(joinedGym()),
      membershipsResult = memberships ?? const Success(<Membership>[]);

  /// A `Success` of a [JoinedGym] (a gym code) or of a [RedeemOutcome].
  Result<Object> redeemResult;
  Result<List<Membership>> membershipsResult;
  final List<InviteCode> redeemed = [];
  Completer<void>? hold;
  int loads = 0;

  /// Coaching: what each call answers, and what it was asked.
  Result<void> setNameResult = const Success(null);
  Result<List<CoachJoinRequest>> requestsResult = const Success(
    <CoachJoinRequest>[],
  );
  Result<void> cancelResult = const Success(null);
  Result<CoachingInfo> coachingResult = const Success(CoachingInfo());
  Result<void> sharingResult = const Success(null);
  Result<void> leaveResult = const Success(null);
  final List<(String, String)> namesSet = [];
  final List<String> cancelled = [];
  final List<(String, bool)> sharingSet = [];
  final List<String> left = [];
  int requestLoads = 0;

  /// Check-ins: what each call answers, and what it was asked.
  Result<CheckinState> checkinStateResult = Success(openCheckinState());
  Result<List<Checkin>> checkinsResult = const Success(<Checkin>[]);
  Result<CheckinReceipt> submitCheckinResult = const Success(
    CheckinReceipt(id: 'c1'),
  );
  Result<void> stopSharingResult = const Success(null);
  final List<String> nutritionRemoved = [];
  final List<(String, CheckinDraft)> checkinsSent = [];
  final List<String> bodyUnshared = [];
  final List<bool> unsharedWithPhotos = [];

  /// Like the server: a send that worked makes the week "submitted".
  bool serverRecordsCheckin = false;
  int checkinStateLoads = 0;
  int coachFeeLoads = 0;
  Result<CoachFeeStatus?> coachFeeResult = const Success(null);
  int checkinsLoads = 0;

  @override
  Future<Result<RedeemOutcome>> redeem(InviteCode code) async {
    redeemed.add(code);
    await hold?.future;
    return switch (redeemResult) {
      Success(value: final JoinedGym joined) => Success(Joined(joined)),
      Success(value: final RedeemOutcome outcome) => Success(outcome),
      Success() => const Failed(UnknownFailure()),
      Failed(:final failure) => Failed(failure),
    };
  }

  @override
  Future<Result<void>> setCoachRequestName(
    String requestId,
    String name,
  ) async {
    namesSet.add((requestId, name));
    return setNameResult;
  }

  @override
  Future<Result<List<CoachJoinRequest>>> loadCoachRequests() async {
    requestLoads++;
    await hold?.future;
    return requestsResult;
  }

  @override
  Future<Result<void>> cancelCoachRequest(String requestId) async {
    cancelled.add(requestId);
    return cancelResult;
  }

  @override
  Future<Result<CoachingInfo>> loadCoaching(String membershipId) async =>
      coachingResult;

  @override
  Future<Result<void>> setCoachSharing(
    String membershipId, {
    required bool on,
  }) async {
    sharingSet.add((membershipId, on));
    return sharingResult;
  }

  @override
  Future<Result<void>> leave(String membershipId) async {
    left.add(membershipId);
    return leaveResult;
  }

  @override
  Future<Result<CheckinState>> loadCheckinState(String membershipId) async {
    checkinStateLoads++;
    await hold?.future;
    return checkinStateResult;
  }

  @override
  Future<Result<CoachFeeStatus?>> loadCoachFee(String membershipId) async {
    coachFeeLoads++;
    return coachFeeResult;
  }

  @override
  Future<Result<List<Checkin>>> loadCheckins(
    String membershipId, {
    int limit = 12,
  }) async {
    checkinsLoads++;
    return checkinsResult;
  }

  @override
  Future<Result<CheckinReceipt>> submitCheckin(
    String membershipId,
    CheckinDraft draft,
  ) async {
    checkinsSent.add((membershipId, draft));
    if (serverRecordsCheckin && submitCheckinResult is Success) {
      checkinStateResult = Success(
        openCheckinState(submitted: true, checkinId: 'c1'),
      );
    }
    return submitCheckinResult;
  }

  @override
  Future<Result<void>> stopSharingCheckin(
    String checkinId, {
    required bool withPhotos,
  }) async {
    bodyUnshared.add(checkinId);
    unsharedWithPhotos.add(withPhotos);
    return stopSharingResult;
  }

  @override
  Future<Result<void>> removeCheckinNutrition(String checkinId) async {
    nutritionRemoved.add(checkinId);
    return stopSharingResult;
  }

  @override
  Future<Result<List<Membership>>> loadMemberships() async {
    loads++;
    return membershipsResult;
  }
}

class FakeAccountRepository implements AccountRepository {
  new([this.current = AccountSession.signedOut]);

  AccountSession current;
  final changes = StreamController<AccountSession>.broadcast();
  Result<void> signOutResult = const Success(null);
  Result<void> addEmailResult = const Success(null);
  Result<void> deleteResult = const Success(null);
  final List<String> emails = [];
  int signOuts = 0;
  int deletes = 0;

  void emit(AccountSession next) {
    current = next;
    changes.add(next);
  }

  @override
  AccountSession get session => current;

  @override
  Stream<AccountSession> get sessionChanges => changes.stream;

  @override
  Future<Result<void>> signOut() async {
    signOuts++;
    if (signOutResult is Success<void>) emit(AccountSession.signedOut);
    return signOutResult;
  }

  @override
  Future<Result<void>> addEmail(String email) async {
    emails.add(email);
    return addEmailResult;
  }

  /// Codes asked for, and what each call answers (a test sets these).
  final List<String> codesSentTo = [];
  final List<(String, String)> codesTried = [];
  Result<void> sendCodeResult = const Success(null);
  Result<void> verifyCodeResult = const Success(null);

  /// The session the person has after a correct code.
  AccountSession afterCode = const AccountSession(
    isSignedIn: true,
    email: 'me@example.com',
  );

  @override
  Future<Result<void>> sendCode(String email) async {
    codesSentTo.add(email);
    return sendCodeResult;
  }

  @override
  Future<Result<void>> verifyCode(String email, String code) async {
    codesTried.add((email, code));
    if (verifyCodeResult is Success<void>) emit(afterCode);
    return verifyCodeResult;
  }

  /// Emails the fake treats as the App Review account.
  final Set<String> reviewEmails = {};

  @override
  bool isReviewEmail(String email) => reviewEmails.contains(email);

  @override
  Future<Result<void>> deleteAccount() async {
    deletes++;
    if (deleteResult is Success<void>) emit(AccountSession.signedOut);
    return deleteResult;
  }
}

const anonymousSession = AccountSession(isSignedIn: true, isAnonymous: true);
const emailSession = AccountSession(isSignedIn: true, email: 'me@example.com');

const offline = Failed<Never>(NetworkFailure());
