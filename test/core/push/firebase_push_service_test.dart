import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/push/firebase_push_service.dart';
import 'package:gym_tracker/core/push/push_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/push_fakes.dart';

void main() {
  late FakeMessagingAdapter adapter;
  late FakeTokenRemote remote;
  late FakeNotifier notifier;
  late SharedPreferences prefs;

  Future<FirebasePushService> make({
    Map<String, Object> initial = const {},
    Duration timeout = const Duration(seconds: 2),
  }) async {
    SharedPreferences.setMockInitialValues(initial);
    prefs = await SharedPreferences.getInstance();
    return FirebasePushService(
      adapter: adapter,
      remote: remote,
      notifier: notifier,
      prefs: prefs,
      registrationTimeout: timeout,
    );
  }

  setUp(() {
    adapter = FakeMessagingAdapter();
    remote = FakeTokenRemote();
    notifier = FakeNotifier();
  });

  const on = {
    FirebasePushService.enabledKey: true,
    FirebasePushService.tokenKey: 'fid-token-0123456789',
  };

  group('enable', () {
    test('permission, register, save the id, remember it', () async {
      final service = await make();
      service.useTexts(const PushTexts(channelName: 'أخبار الجيم'));
      final result = await service.enable(lang: 'ar');
      expect(result, PushEnableResult.enabled);
      expect(notifier.calls, ['requestPermission', 'channel:أخبار الجيم']);
      expect(adapter.calls, ['initialize', 'prepare', 'register']);
      expect(remote.saved, ['android:fid-token-0123456789']);
      expect(remote.langs, ['ar']);
      expect(prefs.getBool(FirebasePushService.enabledKey), isTrue);
      expect(
        prefs.getString(FirebasePushService.tokenKey),
        'fid-token-0123456789',
      );
      expect(await service.isEnabled(), isTrue);
    });

    test('a "no" to the permission starts nothing', () async {
      notifier
        ..permission = false
        ..granted = false;
      final service = await make();
      expect(await service.enable(lang: 'en'), PushEnableResult.denied);
      expect(adapter.calls, isEmpty);
      expect(remote.saved, isEmpty);
      expect(await service.isEnabled(), isFalse);
    });

    test('not available: nothing is asked', () async {
      adapter.supported = false;
      final service = await make();
      expect(service.isAvailable, isFalse);
      expect(await service.enable(lang: 'en'), PushEnableResult.unavailable);
      expect(notifier.calls, isEmpty);
      expect(adapter.calls, isEmpty);
    });

    test('a registration that throws leaves nothing on', () async {
      adapter.failRegister = true;
      final service = await make();
      expect(await service.enable(lang: 'en'), PushEnableResult.failed);
      expect(prefs.getBool(FirebasePushService.enabledKey), isNull);
      expect(adapter.calls, contains('unregister'));
    });

    test("the platform sent to the server is the adapter's", () async {
      adapter.platform = 'ios';
      final service = await make();
      expect(await service.enable(lang: 'en'), PushEnableResult.enabled);
      expect(remote.saved, ['ios:fid-token-0123456789']);
    });

    test(
      'a failing prepare (no APNs token) is a failure, nothing saved',
      () async {
        adapter.failPrepare = true;
        final service = await make();
        expect(await service.enable(lang: 'en'), PushEnableResult.failed);
        expect(adapter.calls, isNot(contains('register')));
        expect(adapter.calls, contains('stop'));
        expect(remote.saved, isEmpty);
        expect(prefs.getBool(FirebasePushService.enabledKey), isNull);
        expect(prefs.getString(FirebasePushService.tokenKey), isNull);
      },
    );

    test('the server refusing the id leaves nothing on', () async {
      remote.saveOk = false;
      final service = await make();
      expect(await service.enable(lang: 'en'), PushEnableResult.failed);
      expect(prefs.getBool(FirebasePushService.enabledKey), isNull);
      expect(prefs.getString(FirebasePushService.tokenKey), isNull);
    });

    test('an id that never arrives times out', () async {
      adapter.tokenOnRegister = null;
      final service = await make(timeout: const Duration(milliseconds: 20));
      expect(await service.enable(lang: 'en'), PushEnableResult.failed);
      expect(prefs.getBool(FirebasePushService.enabledKey), isNull);
    });
  });

  group('app start', () {
    test('registers again when it was on and the phone allows it', () async {
      final service = await make(initial: on);
      await service.refreshIfEnabled(lang: 'ar');
      await pumpEventQueue();
      expect(adapter.calls, ['initialize', 'prepare', 'register']);
      expect(remote.saved, ['android:fid-token-0123456789']);
      expect(remote.langs, ['ar']);
    });

    test('a failing prepare at start does not register', () async {
      adapter.failPrepare = true;
      final service = await make(initial: on);
      await service.refreshIfEnabled(lang: 'en');
      await pumpEventQueue();
      expect(adapter.calls, ['initialize', 'prepare']);
      expect(remote.saved, isEmpty);
      expect(prefs.getBool(FirebasePushService.enabledKey), isTrue);
    });

    test(
      'does nothing, and never starts Firebase, when it was never on',
      () async {
        final service = await make();
        await service.refreshIfEnabled(lang: 'en');
        expect(adapter.calls, isEmpty);
        expect(remote.saved, isEmpty);
      },
    );

    test('the phone took the permission away: turned off', () async {
      notifier.granted = false;
      final service = await make(initial: on);
      await service.refreshIfEnabled(lang: 'en');
      expect(prefs.getBool(FirebasePushService.enabledKey), isNull);
      expect(remote.deleted, ['fid-token-0123456789']);
      expect(adapter.calls, contains('unregister'));
      expect(await service.isEnabled(), isFalse);
    });

    test('a failing start is tried again at the next start', () async {
      adapter.failRegister = true;
      final service = await make(initial: on);
      await service.refreshIfEnabled(lang: 'en');
      expect(prefs.getBool(FirebasePushService.enabledKey), isTrue);
    });

    test('isEnabled needs the choice and the permission', () async {
      final service = await make(initial: on);
      expect(await service.isEnabled(), isTrue);
      notifier.granted = false;
      expect(await service.isEnabled(), isFalse);
    });
  });

  group('turning off', () {
    test('disable: server row, unregister, forget', () async {
      final service = await make(initial: on);
      await service.disable();
      expect(remote.deleted, ['fid-token-0123456789']);
      expect(adapter.calls, ['initialize', 'unregister', 'stop']);
      expect(prefs.getBool(FirebasePushService.enabledKey), isNull);
      expect(prefs.getString(FirebasePushService.tokenKey), isNull);
    });

    test('a server failure is ignored; the phone still unregisters', () async {
      remote.deleteFails = true;
      final service = await make(initial: on);
      await service.disable();
      expect(adapter.calls, contains('unregister'));
      expect(prefs.getBool(FirebasePushService.enabledKey), isNull);
    });

    test('an unregister failure (offline) is ignored too', () async {
      adapter.failUnregister = true;
      final service = await make(initial: on);
      await service.disable();
      expect(remote.deleted, hasLength(1));
      expect(prefs.getBool(FirebasePushService.enabledKey), isNull);
    });

    test('stopLocal never calls the server', () async {
      final service = await make(initial: on);
      await service.stopLocal();
      expect(remote.deleted, isEmpty);
      expect(adapter.calls, contains('unregister'));
    });

    test(
      'when it was never on, nothing starts (a sign-out stays cheap)',
      () async {
        final service = await make();
        await service.disable();
        await service.stopLocal();
        expect(adapter.calls, isEmpty);
        expect(remote.deleted, isEmpty);
      },
    );
  });

  group('messages and taps', () {
    test(
      'a news message that arrives in the app is shown by the app',
      () async {
        final service = await make();
        await service.enable(lang: 'en');
        adapter.messages.add(
          const PushMessage(
            title: 'Iron House: Closed Friday',
            body: 'We are closed.',
            data: {'type': 'announcement', 'gym_id': gymA, 'id': annA},
          ),
        );
        await pumpEventQueue();
        expect(notifier.shown, [
          'Iron House: Closed Friday|We are closed.|$gymA',
        ]);
      },
    );

    test('anything that is not exactly a news message is ignored', () async {
      final service = await make();
      await service.enable(lang: 'en');
      for (final data in <Map<String, Object?>>[
        {},
        {'type': 'promo', 'gym_id': gymA, 'id': annA},
        {'type': 'announcement', 'gym_id': 'x', 'id': annA},
        {'type': 'announcement', 'gym_id': gymA},
        {'type': 'announcement', 'gym_id': 5, 'id': annA},
      ]) {
        adapter.messages.add(PushMessage(title: 't', body: 'b', data: data));
      }
      adapter.messages.add(
        const PushMessage(
          data: {'type': 'announcement', 'gym_id': gymA, 'id': annA},
        ),
      );
      await pumpEventQueue();
      expect(notifier.shown, isEmpty);
    });

    test('very long text is cut', () async {
      final service = await make();
      await service.enable(lang: 'en');
      adapter.messages.add(
        PushMessage(
          title: 't' * 500,
          body: 'b' * 2000,
          data: const {'type': 'announcement', 'gym_id': gymA, 'id': annA},
        ),
      );
      await pumpEventQueue();
      final parts = notifier.shown.single.split('|');
      expect(parts[0].length, 140);
      expect(parts[1].length, 400);
    });

    test(
      "taps come from the system and from the app's own notification",
      () async {
        final service = await make();
        await service.enable(lang: 'en');
        final taps = <PushNewsTap>[];
        final sub = service.taps.listen(taps.add);
        adapter.opened.add({
          'type': 'announcement',
          'gym_id': gymA,
          'id': annA,
        });
        adapter.opened.add({
          'type': 'announcement',
          'gym_id': 'bad',
          'id': annA,
        });
        notifier.tapController.add(
          const PushNewsTap(gymId: gymA, announcementId: annA),
        );
        await pumpEventQueue();
        expect(taps, hasLength(2));
        expect(taps.first.gymId, gymA);
        await sub.cancel();
      },
    );

    test("launchTap: the system's first, else the app's own", () async {
      final service = await make(initial: on);
      adapter.initial = {'type': 'announcement', 'gym_id': gymA, 'id': annA};
      expect((await service.launchTap())?.announcementId, annA);
      adapter.initial = {'type': 'other'};
      expect(await service.launchTap(), isNull);
      notifier.launch = const PushNewsTap(gymId: gymA, announcementId: annA);
      expect((await service.launchTap())?.gymId, gymA);
    });

    test('after turning off, messages are not listened to', () async {
      final service = await make();
      await service.enable(lang: 'en');
      await service.disable();
      adapter.messages.add(
        const PushMessage(
          title: 't',
          body: 'b',
          data: {'type': 'announcement', 'gym_id': gymA, 'id': annA},
        ),
      );
      await pumpEventQueue();
      expect(notifier.shown, isEmpty);
    });
  });
}
