import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/checkin_code.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/checkin_result.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/gym_card.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/link_code.dart';
import 'package:gym_tracker/features/gym_card/domain/repositories/gym_card_cache.dart';
import 'package:gym_tracker/features/gym_card/domain/repositories/gym_card_reminders.dart';
import 'package:gym_tracker/features/gym_card/domain/repositories/gym_card_repository.dart';

/// Links the member's card with the desk's code. The code is only sent after
/// the member's tap, or at once for a scanned QR (the person deliberately
/// scanned).
class LinkGymCard {
  const new(this._repository, this._cache);

  final GymCardRepository _repository;
  final GymCardCache _cache;

  Future<Result<LinkedGym>> call(LinkCode code) async {
    final result = await _repository.link(code);
    if (result case Success(:final value)) {
      // A copy from an earlier link is not this card.
      await _safely(() => _cache.clear(value.gymId));
    }
    return result;
  }
}

/// Shows the card: the server's answer, or the phone's copy when the server
/// cannot be reached (so it works at the door without internet).
class LoadGymCard {
  const new(this._repository, this._cache, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final GymCardRepository _repository;
  final GymCardCache _cache;
  final DateTime Function() _now;

  Future<Result<CardLoad>> call(String gymId) async {
    final result = await _repository.fetch(gymId);
    switch (result) {
      case Success(value: final GymCard card):
        final savedAt = _now();
        await _safely(() => _cache.write(gymId, card, savedAt: savedAt));
        return Success(CardLoad.linked(card));
      case Success():
        await _safely(() => _cache.clear(gymId));
        return const Success(CardLoad.notLinked());
      case Failed(:final failure):
        if (!_canUseCopy(failure)) return Failed(failure);
        final saved = await _read(gymId);
        if (saved == null) return Failed(failure);
        return Success(
          CardLoad.linked(saved.card, fromCache: true, savedAt: saved.savedAt),
        );
    }
  }

  /// Only when the server could not be reached or failed: a refusal (signed
  /// out, not allowed) must not show an old card.
  static bool _canUseCopy(AppFailure failure) =>
      failure is NetworkFailure ||
      failure is TimeoutFailure ||
      failure is ServerFailure;

  Future<({GymCard card, DateTime savedAt})?> _read(String gymId) async {
    try {
      return await _cache.read(gymId);
    } on Object {
      return null;
    }
  }
}

/// Unlinks the member's own card, then forgets the phone's copy and the
/// reminders made from it.
class UnlinkGymCard {
  const new(this._repository, this._cache, this._reminders);

  final GymCardRepository _repository;
  final GymCardCache _cache;
  final GymCardReminders _reminders;

  Future<Result<void>> call(String gymId) async {
    final result = await _repository.unlink(gymId);
    if (result is Success<bool>) {
      await _safely(() => _cache.clear(gymId));
      await _safely(_reminders.cancelAll);
      return const Success(null);
    }
    return Failed((result as Failed<bool>).failure);
  }
}

/// Asks the desk to record a check-in with the code of the gym's QR.
class RequestCheckin {
  const new(this._repository);

  final GymCardRepository _repository;

  Future<Result<CheckinResult>> call(CheckinCode code) =>
      _repository.checkIn(code);
}

/// A copy or a reminder that cannot be saved must never undo what the server
/// already did.
Future<void> _safely(Future<void> Function() action) async {
  try {
    await action();
  } on Object {
    return;
  }
}
