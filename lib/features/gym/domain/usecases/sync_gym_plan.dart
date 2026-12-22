import 'dart:convert';

import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_plan.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_plan_repository.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/domain/repositories/workout_repository.dart';
import 'package:gym_tracker/features/workout/domain/usecases/edit_plan.dart';

/// Brings the phone's copy of a gym plan up to the server's
/// (docs/decisions/gym_accounts.md §11): **the server's plan wins**.
///
/// - newer `version` → the local plan is replaced;
/// - the same `version` with other content (a copy saved by an older app
///   lacks the coach's fields) → replaced without a toast; during a workout
///   nothing happens, the next sync does it;
/// - the workout waiting stays the same ([KeepNextWorkout]: the chosen day is
///   pinned when the history alone would now point elsewhere);
/// - a workout in progress is untouched: the new plan waits (`pending`) and
///   is applied when the workout ends ([applyPending]);
/// - the toast is for a change someone else made, once per version;
/// - a member's edit made offline ([StoredGymPlan.unsynced]) is sent first;
///   refused, it is dropped and the server's plan replaces it.
class SyncGymPlan {
  const new(
    this._remote,
    this._store,
    this._workouts, {
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final GymPlanRepository _remote;
  final GymPlanStore _store;

  /// Where the active workout state (draft, history, chosen day) lives.
  final WorkoutRepository _workouts;
  static const _keepNext = KeepNextWorkout();
  final DateTime Function() _now;

  Future<Result<PlanSyncOutcome>> call(String membershipId) async {
    var stored = switch (await _store.load(membershipId)) {
      Success(:final value) => value,
      Failed() => null,
    };
    var dropped = false;
    if (stored != null && stored.unsynced) {
      // The member's edit made offline goes first, on the version it was
      // made on.
      final pushed = await _remote.save(
        membershipId,
        stored.version,
        stored.plan,
      );
      switch (pushed) {
        case Success(:final value):
          final saved = await _store.save(
            membershipId,
            stored.copyWith(
              version: value.version,
              seenVersion: value.version,
              unsynced: false,
            ),
          );
          if (saved case Failed(:final failure)) return Failed(failure);
          return const Success(PlanSyncOutcome(uploaded: true));
        case Failed(failure: NetworkFailure() || TimeoutFailure()):
          return const Success(PlanSyncOutcome(offline: true));
        case Failed():
          // Refused (the captain changed the plan meanwhile, rights taken
          // away, a plan the server won't take): the server's plan wins.
          dropped = true;
          stored = stored.copyWith(unsynced: false);
      }
    }
    final fetched = await _remote.fetch(membershipId);
    switch (fetched) {
      case Failed(:final failure):
        // Offline (or the server is down): the copy on the phone is the plan.
        if (failure is NetworkFailure || failure is TimeoutFailure) {
          // A dropped edit stays shown until the server's plan arrives;
          // it is not sent again.
          if (dropped) await _store.save(membershipId, stored!);
          return const Success(PlanSyncOutcome(offline: true));
        }
        return Failed(failure);
      case Success(:final value):
        final result = await _apply(
          membershipId,
          stored,
          value,
          dropped: dropped,
        );
        return switch (result) {
          Success(:final value) when dropped => Success(
            PlanSyncOutcome(
              replaced: value.replaced,
              deferred: value.deferred,
              toast: value.toast,
              dropped: true,
            ),
          ),
          _ => result,
        };
    }
  }

  Future<Result<PlanSyncOutcome>> _apply(
    String membershipId,
    StoredGymPlan? stored,
    GymPlan? remote, {
    bool dropped = false,
  }) async {
    if (remote == null) {
      // The captain has made no plan (or took it away): nothing to show.
      if (stored != null) await _store.clear(membershipId);
      return Success(PlanSyncOutcome(replaced: stored != null));
    }
    // A dropped edit is on the screen even when the version didn't grow
    // (rights taken away): the server's plan replaces it all the same.
    var sameVersion = false;
    if (stored != null && remote.version <= stored.version && !dropped) {
      sameVersion = remote.version == stored.version;
      if (!sameVersion ||
          jsonEncode(remote.plan.toJson()) ==
              jsonEncode(stored.plan.toJson())) {
        return const Success(PlanSyncOutcome());
      }
    }
    final draft = switch (await _workouts.loadDraft()) {
      Success(:final value) => value,
      Failed() => null,
    };
    // Nothing was updated by anyone: no toast, and nothing kept waiting.
    if (sameVersion && draft != null) return const Success(PlanSyncOutcome());
    // A dropped edit always says why it went.
    final toast =
        !sameVersion &&
        stored != null &&
        ((remote.changedByOther && remote.version > stored.seenVersion) ||
            dropped);
    if (draft != null && stored != null) {
      // A workout is in progress on the old plan: leave everything as it is.
      await _store.save(membershipId, stored.copyWith(pending: () => remote));
      return Success(PlanSyncOutcome(deferred: true, toast: toast));
    }
    return await _replace(membershipId, stored, remote, toast: toast);
  }

  /// Applies a plan that arrived during a workout; call when it ends.
  Future<Result<PlanSyncOutcome>> applyPending(String membershipId) async {
    final stored = switch (await _store.load(membershipId)) {
      Success(:final value) => value,
      Failed() => null,
    };
    final pending = stored?.pending;
    if (stored == null || pending == null) {
      return const Success(PlanSyncOutcome());
    }
    return await _replace(membershipId, stored, pending, toast: false);
  }

  Future<Result<PlanSyncOutcome>> _replace(
    String membershipId,
    StoredGymPlan? stored,
    GymPlan remote, {
    required bool toast,
  }) async {
    final before = stored?.plan;
    final history = switch (await _workouts.loadHistory()) {
      Success(:final value) => value,
      Failed() => const <WorkoutSession>[],
    };
    final chosen = switch (await _workouts.loadChosenDay()) {
      Success(:final value) => value,
      Failed() => null,
    };
    // The waiting workout stays the same across the replacement.
    final pin = before == null
        ? null
        : _keepNext(
            before: before,
            after: remote.plan,
            history: history,
            chosen: chosen,
            now: _now(),
            workspace: membershipId,
          );
    final saved = await _store.save(
      membershipId,
      StoredGymPlan(
        plan: remote.plan,
        version: remote.version,
        seenVersion: toast ? remote.version : (stored?.seenVersion ?? 0),
      ),
    );
    if (saved case Failed(:final failure)) return Failed(failure);
    if (before != null) await _workouts.saveChosenDay(pin);
    return Success(PlanSyncOutcome(replaced: true, toast: toast));
  }
}
