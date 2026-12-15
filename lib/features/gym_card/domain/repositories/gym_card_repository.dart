import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/checkin_code.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/checkin_result.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/gym_card.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/link_code.dart';

/// The gym the server linked a card in.
class LinkedGym {
  const new({required this.gymId, required this.gymName});

  final String gymId;
  final String gymName;
}

/// The server side of the gym card (RPCs `link_gym_card`, `unlink_gym_card`,
/// `my_gym_card`, `checkin_request`). Never throws; a `GymCardFailure` says
/// why a code was refused. Codes and cards are never logged.
abstract interface class GymCardRepository {
  /// Links the signed-in member's card with the desk's one-time [code].
  Future<Result<LinkedGym>> link(LinkCode code);

  /// Ends the member's own link in [gymId]. True when a link ended.
  Future<Result<bool>> unlink(String gymId);

  /// The member's card in [gymId]: null when it is not linked.
  Future<Result<GymCard?>> fetch(String gymId);

  /// Asks the desk to record a check-in with the gym's printed [code].
  Future<Result<CheckinResult>> checkIn(CheckinCode code);
}
