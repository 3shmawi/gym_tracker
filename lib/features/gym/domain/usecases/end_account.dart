import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/push/push_service.dart';
import 'package:gym_tracker/features/gym/domain/repositories/account_repository.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_local_repository.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_plan_repository.dart';
import 'package:gym_tracker/features/notes/domain/repositories/notes_repository.dart';
import 'package:gym_tracker/features/workout/domain/repositories/workout_repository.dart';

/// Signs out: the session ends on this phone and the workspace goes back to
/// solo. Solo workouts on the phone are not touched. The phone stops getting
/// the gym's push notifications first (the server needs the session to drop
/// its id; the phone unregisters even when that fails).
class SignOut {
  const new(this._account, this._local, {this.push, this.plans});

  final AccountRepository _account;
  final GymLocalRepository _local;
  final PushService? push;

  /// The phone's copies of the gym plans.
  final GymPlanStore? plans;

  Future<Result<void>> call() async {
    await _stopPush(push, serverToo: true);
    final result = await _account.signOut();
    if (result is Success<void>) {
      await _local.clear();
      await _clearPlans(plans);
    }
    return result;
  }
}

/// The session was ended from outside (the server refused to refresh it:
/// revoked, expired, deleted): the person is solo again.
class HandleSessionEnded {
  const new(this._local, {this.push});

  final GymLocalRepository _local;
  final PushService? push;

  Future<void> call() async {
    await _stopPush(push, serverToo: false);
    await _local.clear();
  }
}

/// Deletes the account on the server (Apple 5.1.1(v), Google Play), then the
/// phone's gym state; with `eraseLocalWorkouts` also this phone's history
/// notes and body measurements.
class DeleteAccount {
  const new(
    this._account,
    this._local,
    this._workouts, {
    this.notes,
    this.eraseBody,
    this.push,
    this.plans,
  });

  final AccountRepository _account;
  final GymLocalRepository _local;
  final WorkoutRepository _workouts;
  final NotesRepository? notes;

  /// Clears the body measurements, the pull cursor and the shares.
  final Future<void> Function()? eraseBody;
  final PushService? push;
  final GymPlanStore? plans;

  Future<Result<void>> call({required bool eraseLocalWorkouts}) async {
    final result = await _account.deleteAccount();
    if (result is! Success<void>) return result;
    // The server rows went with the account (cascade): only the phone.
    await _stopPush(push, serverToo: false);
    await _local.clear();
    await _clearPlans(plans);
    if (eraseLocalWorkouts) {
      await _workouts.clearHistory();
      await notes?.clear();
      await eraseBody?.call();
    }
    return result;
  }
}

/// Turns the phone's push off. Never fails the caller: ending a session or
/// deleting an account must not wait for, or break on, a notification.
Future<void> _stopPush(PushService? push, {required bool serverToo}) async {
  if (push == null) return;
  try {
    await (serverToo ? push.disable() : push.stopLocal());
  } on Object {
    return;
  }
}

/// Removes every plan copy (a coach's notes are in them). Never fails the
/// caller.
Future<void> _clearPlans(GymPlanStore? plans) async {
  try {
    await plans?.clearExcept(const {});
  } on Object {
    return;
  }
}
