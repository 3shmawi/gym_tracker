import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_share.dart';
import 'package:gym_tracker/features/nutrition/domain/repositories/nutrition_repositories.dart';
import 'package:gym_tracker/features/nutrition/domain/usecases/nutrition_dates.dart';

/// Turns sharing with a coach on or off and keeps the answer. On starts from
/// the phone's today, so earlier days are never sent because of it.
class SetNutritionShare {
  const new(this._remote, this._queue, {this._now = DateTime.now});

  final NutritionRemote _remote;
  final NutritionQueue _queue;
  final DateTime Function() _now;

  /// The share after the change (null = off).
  Future<Result<NutritionShare?>> call(
    String membershipId, {
    required bool on,
  }) async {
    final answer = await _remote.setShare(
      membershipId,
      on: on,
      today: nutritionDayOf(_now()),
    );
    switch (answer) {
      case Failed(:final failure):
        return Failed(failure);
      case Success(value: final since):
        final share = since == null
            ? null
            : NutritionShare(membershipId: membershipId, since: since);
        // A phone store that fails keeps the old cache; the next sync reads
        // the shares again.
        return await guard(() async {
          if (share == null) {
            await _queue.removeShare(membershipId);
          } else {
            await _queue.putShare(share);
          }
          return share;
        }, retries: 0);
    }
  }
}
