import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/router/route_access.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_action.dart';
import 'package:gym_tracker/features/guide/presentation/guide_controller.dart';
import 'package:gym_tracker/features/guide/presentation/guide_providers.dart';
import 'package:gym_tracker/features/gym/presentation/gym_sync.dart';

ProviderContainer container({Set<String> flags = const {}}) {
  final c = ProviderContainer(
    overrides: [
      routeAccessProvider.overrideWithValue(
        RouteAccess(
          isEnabled: (flag) async => flags.contains(flag),
          isSignedIn: () => false,
        ),
      ),
      activeMembershipProvider.overrideWithValue(null),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

/// Keeps the controller alive and waits for the available actions.
Future<void> ready(ProviderContainer c) async {
  c.listen(guideControllerProvider, (_, _) {});
  await c.read(availableGuideActionsProvider.future);
}

void main() {
  test('starts empty', () async {
    final c = container();
    await c.read(availableGuideActionsProvider.future);
    final state = c.read(guideControllerProvider);
    expect(state.query, '');
    expect(state.results, isEmpty);
  });

  test('setQuery finds the available actions', () async {
    final c = container();
    await ready(c);
    c.read(guideControllerProvider.notifier).setQuery('plan');
    final state = c.read(guideControllerProvider);
    expect(state.query, 'plan');
    expect(state.results.first, GuideAction.changePlan);
  });

  test('a flag that is off keeps its action out of the results', () async {
    final c = container();
    await ready(c);
    c.read(guideControllerProvider.notifier).setQuery('note');
    expect(
      c.read(guideControllerProvider).results,
      isNot(contains(GuideAction.writeNote)),
    );
  });

  test('with the flag on the action shows', () async {
    final c = container(flags: {Flags.notes});
    await ready(c);
    c.read(guideControllerProvider.notifier).setQuery('note');
    expect(c.read(guideControllerProvider).results, [GuideAction.writeNote]);
  });

  test('nutrition and set effort are found in both languages', () async {
    final c = container(flags: {Flags.nutrition, Flags.setEffort});
    await ready(c);
    for (final (query, action) in [
      ('protein', GuideAction.trackNutrition),
      ('calories', GuideAction.trackNutrition),
      ('التغذية', GuideAction.trackNutrition),
      ('وجبات', GuideAction.trackNutrition),
      ('warm up', GuideAction.logEffort),
      ('reps left', GuideAction.logEffort),
      ('تسخين', GuideAction.logEffort),
    ]) {
      c.read(guideControllerProvider.notifier).setQuery(query);
      expect(
        c.read(guideControllerProvider).results.first,
        action,
        reason: query,
      );
    }
  });

  test('with their flags off, neither is found', () async {
    final c = container();
    await ready(c);
    for (final query in ['protein', 'التغذية', 'warmup', 'تسخين']) {
      c.read(guideControllerProvider.notifier).setQuery(query);
      final results = c.read(guideControllerProvider).results;
      expect(results, isNot(contains(GuideAction.trackNutrition)));
      expect(results, isNot(contains(GuideAction.logEffort)));
    }
  });

  test('clearing the text clears the results', () async {
    final c = container();
    await ready(c);
    final notifier = c.read(guideControllerProvider.notifier)..setQuery('plan');
    expect(c.read(guideControllerProvider).results, isNotEmpty);
    notifier.setQuery('');
    expect(c.read(guideControllerProvider).results, isEmpty);
  });

  test('the entries hold both languages for every action', () {
    final entries = container().read(guideEntriesProvider);
    expect(entries.length, GuideAction.values.length * 2);
    for (final e in entries) {
      expect(e.title, isNotEmpty);
      expect(e.steps, isNotEmpty);
      expect(e.keywords, isNotEmpty);
      expect(e.keywords.every((k) => k == k.trim() && k.isNotEmpty), isTrue);
    }
  });
}
