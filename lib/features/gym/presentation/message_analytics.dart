import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_message.dart';

/// Where the person opened the messages from.
enum MessagesSource { card, push }

/// The properties of the message events (docs/features/online_coaching.md →
/// Analytics). Never a text, a name, a date or an id: only what kind of thing
/// happened. Pure, so a test can pin the exact keys.
abstract final class MessageAnalytics {
  static Map<String, Object> opened(MessagesSource source) => {
    'source': source.name,
  };

  /// [queued]: the phone was offline, so the message waits in the outbox.
  static Map<String, Object> sent({required bool queued}) => {'queued': queued};

  /// One word for why a message was set aside.
  static Map<String, Object> failed(MessageProblem problem) => {
    'reason': problem.wire,
  };

  static Map<String, Object> reported(ReportReason reason) => {
    'reason': reason.wire,
  };
}
