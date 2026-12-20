import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_message.dart';
import 'package:gym_tracker/features/gym/presentation/message_analytics.dart';

void main() {
  test('opened: only where it was opened from', () {
    expect(MessageAnalytics.opened(MessagesSource.card), {'source': 'card'});
    expect(MessageAnalytics.opened(MessagesSource.push), {'source': 'push'});
  });

  test('sent: only whether it waited offline', () {
    expect(MessageAnalytics.sent(queued: true), {'queued': true});
    expect(MessageAnalytics.sent(queued: false), {'queued': false});
  });

  test('failed and reported: one word, never a text or an id', () {
    for (final p in MessageProblem.values) {
      expect(MessageAnalytics.failed(p), {'reason': p.wire});
    }
    for (final r in ReportReason.values) {
      expect(MessageAnalytics.reported(r), {'reason': r.wire});
    }
  });

  test('every value is a short fixed word or a bool', () {
    final all = <Map<String, Object>>[
      for (final s in MessagesSource.values) MessageAnalytics.opened(s),
      for (final p in MessageProblem.values) MessageAnalytics.failed(p),
      for (final r in ReportReason.values) MessageAnalytics.reported(r),
      MessageAnalytics.sent(queued: true),
    ];
    for (final m in all) {
      for (final v in m.values) {
        expect(v is bool || (v is String && v.length <= 20), isTrue);
      }
    }
  });
}
