import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';

/// The newest live measurement taken within the last [days] days, or null
/// (none, or the phone's store is unavailable). A weekly check-in offers it
/// to the coach: the server only accepts a measurement that recent.
class LatestBodyEntry {
  const new(this._repo);

  final BodyRepository _repo;

  static const days = 10;

  Future<BodyEntry?> call(DateTime now) async {
    final listed = await _repo.list();
    if (listed is! Success<List<BodyEntry>>) return null;
    final since = now.toUtc().subtract(const Duration(days: days));
    BodyEntry? best;
    for (final entry in listed.value) {
      if (entry.deleted || entry.measuredAt.isBefore(since)) continue;
      if (best == null || entry.measuredAt.isAfter(best.measuredAt)) {
        best = entry;
      }
    }
    return best;
  }
}
