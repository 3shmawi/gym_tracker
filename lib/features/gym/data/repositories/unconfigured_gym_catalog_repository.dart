import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_catalog.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_catalog_repository.dart';

/// Used until `Dependencies.init` runs, in widget tests and without Supabase
/// values: there is no server, so the picker is the library alone.
class UnconfiguredGymCatalogRepository implements GymCatalogRepository {
  const new();

  @override
  Future<Result<GymCatalog>> load(String gymId) async =>
      const Failed(NetworkFailure());
}
