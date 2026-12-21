import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_action.dart';

/// The properties of the AI guide's events. Only words, an action name and a
/// number: never the question, the answer or an error's cause.
abstract final class GuideAnalytics {
  static Map<String, Object> asked({
    required String screen,
    required String lang,
  }) => {'screen': screen, 'lang': lang};

  static Map<String, Object> answered({
    required GuideAction? action,
    required int latencyMs,
  }) => {'action': action?.name ?? 'none', 'latency_ms': latencyMs};

  static Map<String, Object> failed(AppFailure failure) => {
    'kind': failure is GuideFailure
        ? failure.problem.name
        : failure.runtimeType
              .toString()
              .replaceAllMapped(RegExp('(?<!^)[A-Z]'), (m) => '_${m[0]}')
              .toLowerCase(),
  };

  static Map<String, Object> feedback({
    required GuideAction? action,
    required String value,
  }) => {'action': action?.name ?? 'none', 'value': value};
}
