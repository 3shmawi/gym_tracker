import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_answer.dart';
import 'package:gym_tracker/features/guide/domain/repositories/guide_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Asks the `guide` Edge Function (docs/designs/in_app_guide.md §7.2). The
/// question and the answer are never logged or kept.
class SupabaseGuideRepository implements GuideRepository {
  const new(this._client);

  final SupabaseClient _client;

  @override
  Future<Result<GuideReply>> ask({
    required String q,
    required String lang,
    required String screen,
    required List<String> actions,
  }) => guard(() async {
    final FunctionResponse response;
    try {
      response = await _client.functions.invoke(
        'guide',
        body: {'q': q, 'lang': lang, 'screen': screen, 'actions': actions},
      );
    } on FunctionException catch (error) {
      final failure = failureFor(error);
      if (failure != null) throw failure;
      rethrow;
    }
    return _parse(response.data);
  });

  /// The failure for a status of the function, or null for one the app has
  /// no word for (it falls back to the generic mapping). 502 and 504 are
  /// final: `guard` must not retry a call that already took 12 seconds.
  static GuideFailure? failureFor(FunctionException error) {
    final details = error.details;
    final word = details is Map ? details['error'] : null;
    return switch (error.status) {
      401 => GuideFailure(GuideProblem.signedOut, error),
      429 => GuideFailure(
        word == 'quota' ? GuideProblem.quota : GuideProblem.busy,
        error,
      ),
      451 => GuideFailure(GuideProblem.region, error),
      503 => GuideFailure(GuideProblem.unavailable, error),
      502 || 504 => GuideFailure(GuideProblem.failed, error),
      _ => null,
    };
  }

  static GuideReply _parse(Object? data) {
    if (data is! Map) throw const ValidationFailure();
    final answer = data['answer'];
    final action = data['action'];
    final exerciseId = data['exercise_id'];
    if (answer is! String ||
        (action != null && action is! String) ||
        (exerciseId != null && exerciseId is! String)) {
      throw const ValidationFailure();
    }
    return GuideReply(
      answer: answer,
      action: action as String?,
      exerciseId: exerciseId as String?,
    );
  }
}

/// Used when there is no backend (no Supabase keys).
class UnconfiguredGuideRepository implements GuideRepository {
  const new();

  @override
  Future<Result<GuideReply>> ask({
    required String q,
    required String lang,
    required String screen,
    required List<String> actions,
  }) async => const Failed(GuideFailure(GuideProblem.unavailable));
}
