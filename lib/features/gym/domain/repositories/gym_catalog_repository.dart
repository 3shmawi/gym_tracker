import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_catalog.dart';

/// The gym's own exercise sections, exercises and placements, on the server.
abstract interface class GymCatalogRepository {
  /// What [gymId] arranged (RLS: the gym's active members read it). A gym
  /// with nothing, or a server without the tables yet, is
  /// [GymCatalog.empty], not a failure.
  Future<Result<GymCatalog>> load(String gymId);
}
