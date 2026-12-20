import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/push/push_service.dart';

import '../../helpers/push_fakes.dart';

void main() {
  group('PushNewsTap.tryParse', () {
    test('accepts exactly a news message', () {
      final tap = PushNewsTap.tryParse({
        'type': 'announcement',
        'gym_id': gymA.toUpperCase(),
        'id': annA,
      });
      expect(tap, const PushNewsTap(gymId: gymA, announcementId: annA));
      expect(
        tap.hashCode,
        const PushNewsTap(gymId: gymA, announcementId: annA).hashCode,
      );
    });

    test('accepts a member request message, with the same id checks', () {
      final tap = PushNewsTap.tryParse({
        'type': 'member_request',
        'gym_id': gymA,
        'id': annA,
      });
      expect(
        tap,
        const PushNewsTap(
          gymId: gymA,
          announcementId: annA,
          kind: PushTapKind.memberRequest,
        ),
      );
      expect(tap, isNot(const PushNewsTap(gymId: gymA, announcementId: annA)));
      for (final id in ['x', '../../etc', '$annA\n', '']) {
        expect(
          PushNewsTap.tryParse({
            'type': 'member_request',
            'gym_id': gymA,
            'id': id,
          }),
          isNull,
          reason: id,
        );
      }
    });

    test('accepts a coach joined message, with the same id checks', () {
      final tap = PushNewsTap.tryParse({
        'type': 'coach_joined',
        'gym_id': gymA,
        'id': annA,
      });
      expect(
        tap,
        const PushNewsTap(
          gymId: gymA,
          announcementId: annA,
          kind: PushTapKind.coachJoined,
        ),
      );
      expect(tap!.wireType, 'coach_joined');
      for (final id in ['x', '../../etc', '$annA\n', '']) {
        expect(
          PushNewsTap.tryParse({
            'type': 'coach_joined',
            'gym_id': gymA,
            'id': id,
          }),
          isNull,
          reason: id,
        );
      }
    });

    test('accepts a check-in due message, with the same id checks', () {
      final tap = PushNewsTap.tryParse({
        'type': 'checkin_due',
        'gym_id': gymA,
        'id': annA,
      });
      expect(
        tap,
        const PushNewsTap(
          gymId: gymA,
          announcementId: annA,
          kind: PushTapKind.checkinDue,
        ),
      );
      expect(tap!.wireType, 'checkin_due');
      for (final id in ['x', '../../etc', '$annA\n', '']) {
        expect(
          PushNewsTap.tryParse({
            'type': 'checkin_due',
            'gym_id': gymA,
            'id': id,
          }),
          isNull,
          reason: id,
        );
      }
      expect(
        PushNewsTap.tryParse({
          'type': 'checkin_due',
          'gym_id': 'g1',
          'id': annA,
        }),
        isNull,
      );
    });

    test('accepts a coach message with no id, and ignores any id', () {
      const expected = PushNewsTap(
        gymId: gymA,
        announcementId: '',
        kind: PushTapKind.coachMessage,
      );
      expect(
        PushNewsTap.tryParse({'type': 'coach_message', 'gym_id': gymA}),
        expected,
      );
      expect(
        PushNewsTap.tryParse({
          'type': 'coach_message',
          'gym_id': gymA,
          'id': '../../etc',
        }),
        expected,
      );
      expect(expected.wireType, 'coach_message');
    });

    test('a coach message still needs a real gym id', () {
      for (final gym in <Object?>['x', '../../etc', '$gymA\n', '', null, 5]) {
        expect(
          PushNewsTap.tryParse({'type': 'coach_message', 'gym_id': gym}),
          isNull,
          reason: '$gym',
        );
      }
      expect(PushNewsTap.tryParse({'type': 'coach_message'}), isNull);
    });

    test('the other kinds stay strict: no id, no tap', () {
      for (final type in [
        'announcement',
        'member_request',
        'coach_joined',
        'checkin_due',
      ]) {
        expect(
          PushNewsTap.tryParse({'type': type, 'gym_id': gymA}),
          isNull,
          reason: type,
        );
      }
    });

    test('refuses everything else', () {
      for (final data in <Map<String, Object?>>[
        {},
        {'type': 'announcement'},
        {'type': 'announcement', 'gym_id': gymA},
        {'type': 'announcement', 'id': annA},
        {'type': 'announcement', 'gym_id': 'g1', 'id': annA},
        {'type': 'announcement', 'gym_id': gymA, 'id': '../../etc'},
        {'type': 'announcement', 'gym_id': '$gymA/x', 'id': annA},
        {'type': 'announcement', 'gym_id': '$gymA\n', 'id': annA},
        {'type': 'announcement', 'gym_id': 1, 'id': annA},
        {'type': 'announcement', 'gym_id': null, 'id': annA},
        {'type': 'ad', 'gym_id': gymA, 'id': annA},
        {'type': null, 'gym_id': gymA, 'id': annA},
      ]) {
        expect(PushNewsTap.tryParse(data), isNull, reason: '$data');
      }
    });
  });

  test('PushConfig is complete only with all four values', () {
    const full = PushConfig(
      projectId: 'p',
      messagingSenderId: '1',
      apiKey: 'k',
      appId: 'a',
    );
    expect(full.isComplete, isTrue);
    for (final config in const [
      PushConfig(
        projectId: '',
        messagingSenderId: '1',
        apiKey: 'k',
        appId: 'a',
      ),
      PushConfig(
        projectId: 'p',
        messagingSenderId: '',
        apiKey: 'k',
        appId: 'a',
      ),
      PushConfig(
        projectId: 'p',
        messagingSenderId: '1',
        apiKey: '',
        appId: 'a',
      ),
      PushConfig(
        projectId: 'p',
        messagingSenderId: '1',
        apiKey: 'k',
        appId: '',
      ),
    ]) {
      expect(config.isComplete, isFalse);
    }
  });

  test('PushTexts compare by value', () {
    expect(
      const PushTexts(channelName: 'a'),
      const PushTexts(channelName: 'a'),
    );
    expect(
      const PushTexts(channelName: 'a').hashCode,
      const PushTexts(channelName: 'a').hashCode,
    );
    expect(
      const PushTexts(channelName: 'a') == const PushTexts(channelName: 'b'),
      isFalse,
    );
  });

  test('UnavailablePushService does nothing', () async {
    const service = UnavailablePushService();
    expect(service.isAvailable, isFalse);
    expect(await service.isEnabled(), isFalse);
    expect(await service.enable(lang: 'en'), PushEnableResult.unavailable);
    await service.disable();
    await service.stopLocal();
    await service.refreshIfEnabled(lang: 'en');
    service.useTexts(const PushTexts(channelName: 'x'));
    expect(await service.taps.isEmpty, isTrue);
    expect(await service.launchTap(), isNull);
  });
}
