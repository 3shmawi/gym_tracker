import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/data/repositories/supabase_gym_media_repository.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_catalog.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_catalog_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// `gym_exercise_sections`, `gym_exercises` and `gym_exercise_placement`
/// (migration 0032); RLS: the gym's active members read them.
class SupabaseGymCatalogRepository implements GymCatalogRepository {
  const new(this._client, {this.retries = 2, this.readRows});

  final SupabaseClient _client;
  final int retries;

  /// Reads the rows of one table (`gym_exercise_sections`, …); tests pass
  /// rows.
  final Future<List<Object?>> Function(String table, String gymId)? readRows;

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  @override
  Future<Result<GymCatalog>> load(String gymId) => guard(() async {
    if (!_uuid.hasMatch(gymId)) throw const FormatException('gym id');
    try {
      final read = readRows ?? _read;
      final sections = await read('gym_exercise_sections', gymId);
      final exercises = await read('gym_exercises', gymId);
      final placements = await read('gym_exercise_placement', gymId);
      // A row outside the rules is dropped, never shown.
      return GymCatalog.fromRows(
        sections: sections,
        exercises: exercises,
        placements: placements,
      );
    } on PostgrestException catch (e) {
      // Before migration 0032 is live: nothing to show, nothing to report.
      if (SupabaseGymMediaRepository.missingTable(e.code)) {
        return GymCatalog.empty;
      }
      rethrow;
    }
  }, retries: retries);

  /// Explicit columns (a new column never reaches the phone by accident) and
  /// the database's own limit as the page size.
  Future<List<Object?>> _read(String table, String gymId) => switch (table) {
    'gym_exercise_sections' =>
      _client
          .from(table)
          .select('id, parent_id, name_ar, name_en, position')
          .eq('gym_id', gymId)
          .order('position')
          .limit(GymCatalog.maxSections),
    'gym_exercises' =>
      _client
          .from(table)
          .select(
            'id, section_id, name_ar, name_en, sets, reps, rest_seconds, '
            'step, unit, position, archived_at',
          )
          .eq('gym_id', gymId)
          .order('position')
          .limit(GymCatalog.maxExercises),
    _ =>
      _client
          .from(table)
          .select('exercise_id, section_id, hidden')
          .eq('gym_id', gymId)
          .limit(GymCatalog.maxPlacements),
  };
}
