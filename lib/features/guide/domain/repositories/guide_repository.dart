import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_answer.dart';

/// Asks the AI guide (the `guide` function). Never throws: failures come
/// back in the [Result]. Neither the question nor the answer is ever logged.
abstract interface class GuideRepository {
  Future<Result<GuideReply>> ask({
    required String q,
    required String lang,
    required String screen,
    required List<String> actions,
  });
}
