import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/gym/domain/entities/checkin.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_fee.dart';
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
/// score out of range, hostile notes, photos without a measurement) is a
/// `ValidationFailure` without asking the server. When a measurement goes in,
/// the body sync runs once first (best effort, it never throws), then the
/// upload puts that measurement and the picked photos on the account: a failure
/// there stops the send and is returned, so the form stays as it was.
class SubmitCheckin {
  const new(this._gyms, {this._syncBody, this._upload});

  final GymRepository _gyms;
  final Future<void> Function()? _syncBody;
  final Future<Result<void>> Function(BodyEntry entry, List<String> photoIds)?
  _upload;

  Future<Result<CheckinReceipt>> call(
    String membershipId,
    CheckinDraft draft, {
    BodyEntry? entry,
  }) async {
    if (!draft.isValid) return const Failed(ValidationFailure());
    if (draft.entryId != null) {
      try {
        await _syncBody?.call();
      } on Object {
        // The check-in goes on; the server says if the entry is missing.
      }
      final upload = _upload;
      if (upload != null && entry != null && entry.id == draft.entryId) {
        final uploaded = await upload(entry, draft.photoIds);
        if (uploaded case Failed(:final failure)) return Failed(failure);
      }
    }
    return await _gyms.submitCheckin(membershipId, draft);
  }
}

/// Takes the body numbers (and, when there are photos in it, the photos) back
/// out of a sent check-in.
class StopSharingCheckin {
  const new(this._gyms);

  final GymRepository _gyms;

  Future<Result<void>> call(String checkinId, {required bool withPhotos}) =>
      _gyms.stopSharingCheckin(checkinId, withPhotos: withPhotos);
}

/// Takes the week's nutrition counts back out of a sent check-in.
class RemoveCheckinNutrition {
  const new(this._gyms);

  final GymRepository _gyms;

  Future<Result<void>> call(String checkinId) =>
      _gyms.removeCheckinNutrition(checkinId);
}

/// The date the coach recorded as paid until, for the coach card's line.
class LoadCoachFee {
  const new(this._gyms);

  final GymRepository _gyms;

  Future<Result<CoachFeeStatus?>> call(String membershipId) =>
      _gyms.loadCoachFee(membershipId);
}
