import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/domain/entities/checkin.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_repository.dart';

/// This week's check-in window for a coach membership.
class LoadCheckinState {
  const new(this._gyms);

  final GymRepository _gyms;

  Future<Result<CheckinState>> call(String membershipId) =>
      _gyms.loadCheckinState(membershipId);
}

/// The person's own check-ins, newest week first.
class LoadCheckins {
  const new(this._gyms);

  final GymRepository _gyms;

  Future<Result<List<Checkin>>> call(String membershipId, {int limit = 12}) =>
      _gyms.loadCheckins(membershipId, limit: limit);
}

/// Sends the week's check-in. A draft the server would refuse (no mood, a
/// score out of range, hostile notes) is a `ValidationFailure` without asking
/// the server. When a measurement goes in, `syncBody` runs once first so the
/// entry exists on the account (it never throws; if the entry still isn't
/// there the server answers `invalid_entry`).
class SubmitCheckin {
  const new(this._gyms, {this._syncBody});

  final GymRepository _gyms;
  final Future<void> Function()? _syncBody;

  Future<Result<CheckinReceipt>> call(
    String membershipId,
    CheckinDraft draft,
  ) async {
    if (!draft.isValid) return const Failed(ValidationFailure());
    if (draft.entryId != null) {
      try {
        await _syncBody?.call();
      } on Object {
        // The check-in goes on; the server says if the entry is missing.
      }
    }
    return await _gyms.submitCheckin(membershipId, draft);
  }
}

/// Takes the body numbers back out of a sent check-in.
class StopSharingCheckinBody {
  const new(this._gyms);

  final GymRepository _gyms;

  Future<Result<void>> call(String checkinId) =>
      _gyms.stopSharingCheckinBody(checkinId);
}
