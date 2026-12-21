import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/features/guide/data/guide_discovery_store.dart';
import 'package:gym_tracker/features/guide/presentation/guide_discovery.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group(PrefsGuideDiscoveryStore, () {
    test('counts launches and keeps seen', () async {
      SharedPreferences.setMockInitialValues({});
      final store = PrefsGuideDiscoveryStore(
        await SharedPreferences.getInstance(),
      );
      expect(store.launches, 0);
      expect(store.seen, isFalse);
      await store.countLaunch();
      await store.countLaunch();
      expect(store.launches, 2);
      await store.markSeen();
      expect(store.seen, isTrue);
    });

    test('stops counting past the limit', () async {
      SharedPreferences.setMockInitialValues({});
      final store = PrefsGuideDiscoveryStore(
        await SharedPreferences.getInstance(),
      );
      for (var i = 0; i < 10; i++) {
        await store.countLaunch();
      }
      expect(store.launches, GuideDiscoveryStore.dotLaunches + 1);
    });
  });

  group(guideDiscoveryDotProvider, () {
    bool dotAfter(int launches, {bool seen = false}) {
      Dependencies.guideDiscoveryStore = InMemoryGuideDiscoveryStore(
        launches: launches,
        seen: seen,
      );
      final container = ProviderContainer();
      addTearDown(container.dispose);
      return container.read(guideDiscoveryDotProvider);
    }

    test('shows on the first 3 launches, not the 4th', () {
      expect(dotAfter(1), isTrue);
      expect(dotAfter(3), isTrue);
      expect(dotAfter(4), isFalse);
    });

    test('never once the sheet was opened', () {
      expect(dotAfter(1, seen: true), isFalse);
    });

    test('markSeen clears the dot and is kept', () async {
      final store = InMemoryGuideDiscoveryStore(launches: 1);
      Dependencies.guideDiscoveryStore = store;
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(guideDiscoveryDotProvider), isTrue);
      await container.read(guideDiscoveryDotProvider.notifier).markSeen();
      expect(container.read(guideDiscoveryDotProvider), isFalse);
      expect(store.seen, isTrue);
    });
  });
}
