import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/push/local_push_notifier.dart';
import 'package:gym_tracker/core/push/push_service.dart';

import '../../helpers/push_fakes.dart';

void main() {
  const tap = PushNewsTap(gymId: gymA, announcementId: annA);

  test('the payload round-trips and carries only the three fields', () {
    final payload = LocalPushNotifier.payloadOf(tap);
    expect(LocalPushNotifier.tapOf(payload), tap);
    expect(payload, isNot(contains('title')));
  });

  test('a member request payload keeps its kind', () {
    const request = PushNewsTap(
      gymId: gymA,
      announcementId: annA,
      kind: PushTapKind.memberRequest,
    );
    final payload = LocalPushNotifier.payloadOf(request);
    expect(payload, contains('member_request'));
    expect(LocalPushNotifier.tapOf(payload), request);
  });

  test('anything but a news payload is ignored', () {
    for (final payload in [
      '',
      'not json',
      '[]',
      '{"type":"announcement"}',
      '{"type":"announcement","gym_id":"x","id":"y"}',
      '{"type":"other","gym_id":"$gymA","id":"$annA"}',
      '"announcement"',
      'null',
    ]) {
      expect(LocalPushNotifier.tapOf(payload), isNull, reason: payload);
    }
  });

  test('one notification id per announcement, in its own range', () {
    final id = LocalPushNotifier.notificationId(tap);
    expect(id, inInclusiveRange(91000, 91000 + 0xffff));
    expect(LocalPushNotifier.notificationId(tap), id);
  });
}
