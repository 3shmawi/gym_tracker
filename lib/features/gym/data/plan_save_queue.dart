import 'dart:async';

import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';

/// Runs the plan sends of one membership one at a time, so two quick edits
/// never go out on the same base version (the server would refuse the second
/// as "the captain changed it" and the member's edit would be lost).
///
/// Shared by membership id, not by repository instance: the repository is
/// rebuilt on every provider read.
///
/// - [save]: while a send is running, newer plans wait; only the newest
///   waiting plan is sent when the turn comes (it holds the older edits too).
///   The callers whose plan was replaced get `Success`; the newest caller gets
///   the real result.
/// - [exclusive]: any other plan send (the background sync of an offline
///   edit) takes its turn in the same line.
class PlanSaveQueue {
  const new();

  static final Map<String, Future<void>> _tails = {};
  static final Map<String, _Waiting> _waiting = {};

  /// The turns the current zone is inside.
  static const _held = #planSaveQueueHeld;

  /// Runs [task] after everything queued for [membershipId] before it. From
  /// inside a turn of the same membership it runs at once: waiting for its
  /// own turn would never end.
  static Future<T> exclusive<T>(
    String membershipId,
    Future<T> Function() task,
  ) {
    final held = Zone.current[_held] as List<_Turn>? ?? const [];
    if (held.any((t) => t.running && t.membershipId == membershipId)) {
      return task();
    }
    final previous = _tails[membershipId] ?? Future<void>.value();
    final turn = _Turn(membershipId);
    final run = previous.then(
      (_) => runZoned(
        () async {
          try {
            return await task();
          } finally {
            turn.running = false;
          }
        },
        zoneValues: {
          _held: [...held, turn],
        },
      ),
    );
    final tail = run.then<void>((_) {}, onError: (_) {});
    _tails[membershipId] = tail;
    unawaited(
      tail.whenComplete(() {
        if (identical(_tails[membershipId], tail)) {
          // ignore: discarded_futures, the removed tail is already done.
          _tails.remove(membershipId);
        }
      }),
    );
    return run;
  }

  /// Sends [plan] with [send] in its turn, or lets a newer plan replace it.
  static Future<Result<void>> save(
    String membershipId,
    WorkoutPlan plan,
    Future<Result<void>> Function(WorkoutPlan plan) send,
  ) {
    final waiting = _waiting[membershipId];
    if (waiting != null) {
      // Not started yet: this plan replaces the waiting one.
      final replaced = waiting.completer;
      waiting
        ..plan = plan
        ..completer = Completer<Result<void>>();
      replaced.complete(const Success(null));
      return waiting.completer.future;
    }
    final mine = _Waiting(plan);
    _waiting[membershipId] = mine;
    unawaited(
      exclusive<void>(membershipId, () async {
        _waiting.remove(membershipId);
        Result<void> result;
        try {
          result = await send(mine.plan);
        } on Object catch (e) {
          result = Failed(UnknownFailure(e.toString()));
        }
        mine.completer.complete(result);
      }),
    );
    return mine.completer.future;
  }
}

class _Turn {
  new(this.membershipId);

  final String membershipId;
  bool running = true;
}

class _Waiting {
  new(this.plan);

  WorkoutPlan plan;
  Completer<Result<void>> completer = Completer<Result<void>>();
}
