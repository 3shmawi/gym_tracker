import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_request_name.dart';
import 'package:gym_tracker/features/gym/domain/entities/coaching.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/gym/domain/entities/workspace.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_local_repository.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_repository.dart';
import 'package:gym_tracker/features/gym/domain/usecases/refresh_memberships.dart';
import 'package:gym_tracker/features/workout/domain/repositories/workout_repository.dart';

/// Saves the name a person gives their coach. A name the app would not send
/// (empty, too long, control characters) is a `ValidationFailure` without
/// asking the server.
class SetCoachRequestName {
  const new(this._gyms);

  final GymRepository _gyms;

  Future<Result<void>> call(String requestId, String name) {
    final clean = CoachRequestName.tryClean(name);
    if (clean == null) {
      return Future.value(const Failed(ValidationFailure()));
    }
    return _gyms.setCoachRequestName(requestId, clean);
  }
}

/// Takes back a pending join request.
class CancelCoachRequest {
  const new(this._gyms);

  final GymRepository _gyms;

  Future<Result<void>> call(String requestId) =>
      _gyms.cancelCoachRequest(requestId);
}

/// The pending requests, and the ones that were answered since the last look:
/// `accepted` is true when a request this phone knew as pending is now
/// accepted (the memberships then need a refresh).
class CoachRequestsView {
  const new({required this.requests, this.accepted = false});

  final List<CoachJoinRequest> requests;
  final bool accepted;

  List<CoachJoinRequest> get pending => [
    for (final r in requests)
      if (r.isPending) r,
  ];
}

/// Reads the person's requests and says whether one of the `knownPending`
/// ids was accepted meanwhile.
class LoadCoachRequests {
  const new(this._gyms);

  final GymRepository _gyms;

  Future<Result<CoachRequestsView>> call({
    Set<String> knownPending = const {},
  }) async {
    final result = await _gyms.loadCoachRequests();
    switch (result) {
      case Failed(:final failure):
        return Failed(failure);
      case Success(:final value):
        final accepted = value.any(
          (r) =>
              r.status == CoachRequestStatus.accepted &&
              knownPending.contains(r.id),
        );
        return Success(CoachRequestsView(requests: value, accepted: accepted));
    }
  }
}

/// Turns sharing solo workouts with the coach on or off.
class SetCoachSharing {
  const new(this._gyms);

  final GymRepository _gyms;

  Future<Result<void>> call(String membershipId, {required bool on}) =>
      _gyms.setCoachSharing(membershipId, on: on);
}

/// Leaves a coach: the server ends the membership, then the phone does what
/// it does for any ended membership: the cached copy says ended and the
/// workspace goes back to solo. The person's finished workouts stay on the
/// phone; with [workouts] the space's workout in progress and chosen day go.
class LeaveCoach {
  const new(this._gyms, this._local, {this.workouts});

  final GymRepository _gyms;
  final GymLocalRepository _local;
  final WorkoutRepository? workouts;

  Future<Result<GymSnapshot>> call(String membershipId, {DateTime? now}) async {
    final result = await _gyms.leave(membershipId);
    if (result case Failed(:final failure)) return Failed(failure);
    if (workouts case final PerWorkspaceWorkouts local) {
      final space = local.forWorkspace(membershipId);
      await space.saveDraft(null);
      await space.saveChosenDay(null);
    }
    final cached = await _local.loadMemberships();
    final memberships = switch (cached) {
      Success(:final value) => [
        for (final m in value)
          if (m.id == membershipId)
            Membership(
              id: m.id,
              gym: m.gym,
              role: m.role,
              status: MembershipStatus.ended,
              permissions: m.permissions,
              displayName: m.displayName,
              endedAt: (now ?? DateTime.now()).toUtc(),
            )
          else
            m,
      ],
      Failed() => const <Membership>[],
    };
    await _local.saveMemberships(memberships);
    final workspace = await _local.loadWorkspace();
    final inIt = switch (workspace) {
      Success(value: GymWorkspace(membershipId: final id)) =>
        id == membershipId,
      _ => false,
    };
    if (inIt) await _local.saveWorkspace(const SoloWorkspace());
    return Success(await LoadGymSnapshot(_local)());
  }
}
