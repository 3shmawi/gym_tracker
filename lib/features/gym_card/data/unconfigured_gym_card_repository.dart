import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/checkin_code.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/checkin_result.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/gym_card.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/link_code.dart';
import 'package:gym_tracker/features/gym_card/domain/repositories/gym_card_repository.dart';

/// Without Supabase values in the env file (and in widget tests) there is no
/// server: every call says "offline".
class UnconfiguredGymCardRepository implements GymCardRepository {
  const new();

  @override
  Future<Result<LinkedGym>> link(LinkCode code) async =>
      const Failed(NetworkFailure());

  @override
  Future<Result<bool>> unlink(String gymId) async =>
      const Failed(NetworkFailure());

  @override
  Future<Result<GymCard?>> fetch(String gymId) async =>
      const Failed(NetworkFailure());

  @override
  Future<Result<CheckinResult>> checkIn(CheckinCode code) async =>
      const Failed(NetworkFailure());
}
