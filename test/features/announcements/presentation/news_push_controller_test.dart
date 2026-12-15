import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/push/push_service.dart';
import 'package:gym_tracker/features/announcements/presentation/announcements_view.dart';
import 'package:gym_tracker/features/announcements/presentation/news_push_controller.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';

import '../../../helpers/push_fakes.dart';

void main() {
  ProviderContainer container(FakePushService push) {
    final c = ProviderContainer(
      overrides: [pushServiceProvider.overrideWithValue(push)],
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<NewsPushState> settled(ProviderContainer c) async {
    final sub = c.listen(newsPushControllerProvider, (_, _) {});
    addTearDown(sub.close);
    await pumpEventQueue();
    final state = c.read(newsPushControllerProvider);
    return state;
  }

  setUp(() => Dependencies.flagCache = InMemoryFlagCache());
  tearDown(FeatureFlags.overrides.clear);

  group('gymPushEnabledProvider', () {
    test('follows the flag', () async {
      FeatureFlags.overrides[Flags.gymPush] = true;
      final c = container(FakePushService());
      // Starts from the phone's copy (empty), then follows PostHog.
      expect(c.read(gymPushEnabledProvider), isFalse);
      await pumpEventQueue();
      expect(c.read(gymPushEnabledProvider), isTrue);
    });

    test('is off without a value', () {
      final c = container(FakePushService());
      expect(c.read(gymPushEnabledProvider), isFalse);
    });
  });

  group('newsPushControllerProvider', () {
    test('reads whether the phone has it on', () async {
      expect((await settled(container(FakePushService()))).enabled, isFalse);
      expect(
        (await settled(container(FakePushService(enabled: true)))).enabled,
        isTrue,
      );
    });

    test('enable turns it on', () async {
      final push = FakePushService();
      final c = container(push);
      await settled(c);
      await c.read(newsPushControllerProvider.notifier).enable(lang: 'ar');
      expect(push.calls, ['enable:ar']);
      final state = c.read(newsPushControllerProvider);
      expect(state.enabled, isTrue);
      expect(state.busy, isFalse);
      expect(state.notice, isNull);
    });

    test('a "no" and a failure leave a notice, nothing on', () async {
      for (final (result, notice) in [
        (PushEnableResult.denied, NewsPushNotice.denied),
        (PushEnableResult.failed, NewsPushNotice.failed),
        (PushEnableResult.unavailable, NewsPushNotice.failed),
      ]) {
        final c = container(FakePushService(enableResult: result));
        await settled(c);
        await c.read(newsPushControllerProvider.notifier).enable(lang: 'en');
        final state = c.read(newsPushControllerProvider);
        expect(state.enabled, isFalse, reason: '$result');
        expect(state.notice, notice);
      }
    });

    test('disable turns it off, even when the service throws', () async {
      final push = FakePushService(enabled: true, failDisable: true);
      final c = container(push);
      await settled(c);
      await c.read(newsPushControllerProvider.notifier).disable();
      expect(c.read(newsPushControllerProvider).enabled, isFalse);
      expect(push.calls, ['disable']);
    });

    test('a second tap while busy does nothing', () async {
      final push = FakePushService();
      final c = container(push);
      await settled(c);
      final notifier = c.read(newsPushControllerProvider.notifier);
      final first = notifier.enable(lang: 'en');
      final second = notifier.enable(lang: 'en');
      await Future.wait([first, second]);
      expect(push.calls, ['enable:en']);
    });
  });

  group('newsPushPanel', () {
    const known = NewsPushState(enabled: false);
    test('the offer needs the flag, an available phone and "not on"', () {
      expect(
        newsPushPanel(flagOn: true, available: true, state: known),
        NewsPushPanel.offer,
      );
      expect(
        newsPushPanel(flagOn: false, available: true, state: known),
        NewsPushPanel.none,
      );
      expect(
        newsPushPanel(flagOn: true, available: false, state: known),
        NewsPushPanel.none,
      );
    });

    test('a phone that has it on always gets the way to turn it off', () {
      expect(
        newsPushPanel(
          flagOn: false,
          available: true,
          state: const NewsPushState(enabled: true),
        ),
        NewsPushPanel.on,
      );
    });

    test('nothing until the phone has answered', () {
      expect(
        newsPushPanel(
          flagOn: true,
          available: true,
          state: const NewsPushState(),
        ),
        NewsPushPanel.none,
      );
    });
  });
}
