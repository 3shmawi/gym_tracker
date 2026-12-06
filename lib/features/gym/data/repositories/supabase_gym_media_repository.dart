import 'package:gym_tracker/core/monitoring/monitoring.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_media.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_media_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// `gym_exercise_images` (0015), `gym_exercise_videos` (0017) and
/// `gym_exercise_steps` (0029); RLS: the gym's active members.
class SupabaseGymMediaRepository implements GymMediaRepository {
  const new(
    this._client, {
    this.retries = 2,
    this.readRows,
    this.readVideoRows,
    this.readStepRows,
  });

  final SupabaseClient _client;
  final int retries;

  /// Reads the rows; tests pass rows.
  final Future<List<Object?>> Function(String gymId)? readRows;

  /// Reads the video rows; tests pass rows.
  final Future<List<Object?>> Function(String gymId)? readVideoRows;

  /// Reads the step rows; tests pass rows.
  final Future<List<Object?>> Function(String gymId)? readStepRows;

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  @override
  Future<Result<GymMedia>> fetch(String gymId) => guard(() async {
    if (!_uuid.hasMatch(gymId)) throw const FormatException('gym id');
    final rows = await (readRows ?? _read)(gymId);
    final videos = await (readVideoRows ?? _readVideos)(gymId);
    final steps = await _stepsOrEmpty(gymId);
    // A row outside the rules is dropped, never shown.
    return GymMedia.fromPictures(
      rows.map(GymExercisePicture.tryParse).nonNulls,
      videos: videos.map(GymExerciseVideo.tryParse).nonNulls,
      steps: steps.map(GymExerciseStep.tryParse).nonNulls,
    );
  }, retries: retries);

  /// Explicit columns (a new column never reaches the phone by accident) and
  /// the database's own limit as the page size.
  Future<List<Object?>> _read(String gymId) => _client
      .from('gym_exercise_images')
      .select('exercise_id, public_id, position')
      .eq('gym_id', gymId)
      .order('exercise_id')
      .order('position')
      .limit(GymMedia.maxRows);

  /// Before migration 0017 is live the table doesn't exist (PostgREST
  /// `PGRST205`, Postgres `42P01`): no videos, the pictures still load.
  Future<List<Object?>> _readVideos(String gymId) async {
    try {
      return await _client
          .from('gym_exercise_videos')
          .select('exercise_id, video_id, start_seconds, end_seconds')
          .eq('gym_id', gymId)
          .order('exercise_id')
          .limit(GymMedia.maxVideos);
    } on PostgrestException catch (e) {
      if (missingTable(e.code)) return const [];
      rethrow;
    }
  }

  /// The gym's steps; any failure of this read alone (table not live yet,
  /// network) gives none: the pictures and videos still load. The error is
  /// reported, never the rows.
  Future<List<Object?>> _stepsOrEmpty(String gymId) async {
    try {
      return await (readStepRows ?? _readSteps)(gymId);
    } on PostgrestException catch (e, st) {
      if (!missingTable(e.code)) await Monitoring.captureException(e, st);
      return const [];
    } on Object catch (e, st) {
      await Monitoring.captureException(e, st);
      return const [];
    }
  }

  Future<List<Object?>> _readSteps(String gymId) => _client
      .from('gym_exercise_steps')
      .select('exercise_id, position, text_ar, text_en')
      .eq('gym_id', gymId)
      .order('exercise_id')
      .order('position')
      .limit(GymMedia.maxStepRows);

  /// The table isn't there yet.
  static bool missingTable(String? code) =>
      code == 'PGRST205' || code == '42P01';
}
