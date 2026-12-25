import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/gym/domain/entities/checkin.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_providers.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_view.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_share.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_week.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_providers.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_week.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';

import '../../../helpers/gym_fakes.dart';
import '../../../helpers/memory_body.dart';
import '../../../helpers/memory_nutrition.dart';
import '../../../helpers/pump_app.dart';
import '../../../helpers/ui_check.dart';
import '../../nutrition/presentation/samples.dart';

const counts = NutritionWeekCounts(
  followed: 3,
  partly: 2,
  notFollowed: 1,
  notLogged: 1,
);

Checkin sent({
  String id = 'c1',
  NutritionWeekCounts? nutrition = counts,
  List<String> photoIds = const [],
  DateTime? week,
}) => Checkin(
  id: id,
  weekStart: week ?? DateTime(2026, 12, 12),
  submittedAt: DateTime.utc(2026, 12, 18, 9),
  mood: 4,
  photoIds: photoIds,
  nutrition: nutrition,
);

CheckinPageData data({bool submitted = false, List<Checkin> past = const []}) =>
    CheckinPageData(
      state: openCheckinState(submitted: submitted),
      past: past,
      form: const CheckinForm(mood: 4),
    );

CheckinView view(
  CheckinPageData value, {
  NutritionWeekCounts? nutrition,
  ValueChanged<Checkin>? onRemove,
  bool enabled = true,
}) => CheckinView(
  coachName: 'Omar',
  data: AsyncData(value),
  now: DateTime.utc(2026, 12, 19, 12),
  nutrition: nutrition,
  onRemoveNutrition: enabled ? onRemove ?? (_) {} : null,
  onMood: (_) {},
  onEnergy: (_) {},
  onSleep: (_) {},
  onHunger: (_) {},
  onAdherence: (_) {},
  onNotes: (_) {},
  onShareBody: (_) {},
  onTogglePhoto: (_) {},
  loadPhotoBytes: (_) async => null,
  onDownloadPhoto: (_) async => false,
  onSubmit: () {},
  onRetry: () {},
  onRefresh: () async {},
  onStopSharing: (_) {},
);

const card = Key('checkin_nutrition_card');
const removeButton = Key('checkin_nutrition_remove');

Future<void> scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

class _On extends NutritionFlag {
  @override
  bool build() => true;
}

class _Off extends NutritionFlag {
  @override
  bool build() => false;
}

void main() {
  testWidgets('before sending: the counts from the phone, no remove', (
    tester,
  ) async {
    await tester.pumpApp(view(data(), nutrition: counts));
    await scrollTo(tester, find.byKey(card));
    expect(find.text(l10nEn.checkinNutritionTitle), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(card), matching: find.text('3')),
      findsOneWidget,
    );
    expect(find.text(l10nEn.checkinNutritionNotLogged), findsOneWidget);
    expect(find.byKey(removeButton), findsNothing);
  });

  testWidgets('nothing to count: no card', (tester) async {
    await tester.pumpApp(view(data()));
    expect(find.byKey(card), findsNothing);
  });

  testWidgets('sent: the stored counts, removed after a confirm', (
    tester,
  ) async {
    final removed = <String>[];
    await tester.pumpApp(
      view(
        data(submitted: true, past: [sent()]),
        // The phone's counts are not the stored ones.
        nutrition: const NutritionWeekCounts(
          followed: 7,
          partly: 0,
          notFollowed: 0,
          notLogged: 0,
        ),
        onRemove: (c) => removed.add(c.id),
      ),
    );
    await scrollTo(tester, find.byKey(removeButton));
    expect(find.text('7'), findsNothing);
    await tester.tap(find.byKey(removeButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('checkin_nutrition_remove_keep')));
    await tester.pumpAndSettle();
    expect(removed, isEmpty);
    await tester.tap(find.byKey(removeButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('checkin_nutrition_remove_confirm')));
    await tester.pumpAndSettle();
    expect(removed, ['c1']);
    // Not twice on the screen.
    await scrollTo(tester, find.byKey(const Key('checkin_past_c1')));
    expect(find.byKey(const Key('checkin_nutrition_c1')), findsNothing);
  });

  testWidgets('sent without counts: editing shows no card', (tester) async {
    await tester.pumpApp(
      view(
        data(submitted: true, past: [sent(nutrition: null)]),
        nutrition: counts,
      ),
    );
    await scrollTo(tester, find.byKey(const Key('checkin_past_c1')));
    expect(find.byKey(card), findsNothing);
    expect(find.text(l10nEn.checkinNutritionTitle), findsNothing);
  });

  testWidgets('an earlier check-in shows its counts with remove', (
    tester,
  ) async {
    await tester.pumpApp(
      view(
        data(
          past: [sent(id: 'c0', week: DateTime(2026, 12, 5))],
        ),
      ),
    );
    await scrollTo(tester, find.byKey(const Key('checkin_nutrition_c0')));
    expect(find.byKey(removeButton), findsOneWidget);
  });

  testWidgets('flag off: the check-in is as before', (tester) async {
    await tester.pumpApp(
      view(data(submitted: true, past: [sent()]), enabled: false),
    );
    await scrollTo(tester, find.byKey(const Key('checkin_past_c1')));
    expect(find.text(l10nEn.checkinNutritionTitle), findsNothing);
  });

  testWidgets('stop sharing says nutrition goes too', (tester) async {
    for (final (nutrition, body) in [
      (counts, l10nEn.checkinStopSharingBodyAll),
      (null, l10nEn.checkinStopSharingBodyPhotos),
    ]) {
      await tester.pumpApp(const SizedBox());
      await tester.pumpApp(
        view(
          data(
            past: [
              sent(
                nutrition: nutrition,
                photoIds: const ['aaaaaaaa-1111-4111-8111-aaaaaaaaaaaa'],
              ),
            ],
          ),
        ),
      );
      await scrollTo(tester, find.byKey(const Key('checkin_stop_c1')));
      await tester.tap(find.byKey(const Key('checkin_stop_c1')));
      await tester.pumpAndSettle();
      expect(find.text(body), findsOneWidget);
      await tester.tap(find.byKey(const Key('checkin_stop_keep')));
      await tester.pumpAndSettle();
    }
  });

  test('removing asks the server, and a failure is returned', () async {
    final gyms = FakeGymRepository();
    final c = ProviderContainer(
      overrides: [
        gymRepositoryProvider.overrideWithValue(gyms),
        bodyRepositoryProvider.overrideWithValue(MemoryBodyRepository()),
        clockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 19)),
      ],
    );
    addTearDown(c.dispose);
    final provider = checkinPageControllerProvider('cm1');
    c.listen(provider, (_, _) {});
    await c.read(provider.future);
    final controller = c.read(provider.notifier);
    final loads = gyms.checkinsLoads;
    expect(await controller.removeNutrition('c1'), isNull);
    expect(gyms.nutritionRemoved, ['c1']);
    expect(gyms.checkinsLoads, loads + 1);
    gyms.stopSharingResult = const Failed(NetworkFailure());
    expect(await controller.removeNutrition('c1'), isA<NetworkFailure>());
  });

  test('waiting nutrition days are sent before the check-in', () async {
    final gyms = FakeGymRepository();
    var sentAtSync = -1;
    FakeNutritionSync.onRun = () async => sentAtSync = gyms.checkinsSent.length;
    addTearDown(() => FakeNutritionSync.onRun = null);
    final c = ProviderContainer(
      overrides: [
        ...NutritionFakes().overrides(),
        nutritionEnabledProvider.overrideWith(_On.new),
        gymRepositoryProvider.overrideWithValue(gyms),
        bodyRepositoryProvider.overrideWithValue(MemoryBodyRepository()),
        clockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 19)),
      ],
    );
    addTearDown(c.dispose);
    final provider = checkinPageControllerProvider('cm1');
    c.listen(provider, (_, _) {});
    await c.read(provider.future);
    c.read(provider.notifier).setMood(4);
    await c.read(provider.notifier).submit();
    expect(sentAtSync, 0);
    expect(gyms.checkinsSent, hasLength(1));
  });

  test('the card needs the flag and a share of that coach', () async {
    final fakes = NutritionFakes();
    fakes.repo.plans['cm1'] = coachPlanSample;
    Future<NutritionWeekCounts?> read({bool on = true}) async {
      final c = ProviderContainer(
        overrides: [
          ...fakes.overrides(),
          nutritionEnabledProvider.overrideWith(on ? _On.new : _Off.new),
        ],
      );
      addTearDown(c.dispose);
      final provider = nutritionCheckinWeekProvider((
        membershipId: 'cm1',
        due: DateTime(2026, 12, 18),
      ));
      c.listen(provider, (_, _) {});
      return await c.read(provider.future);
    }

    expect(await read(), isNull);
    // Another coach's share changes nothing.
    fakes.repo.shared['cm2'] = const NutritionShare(
      membershipId: 'cm2',
      since: '2026-12-01',
    );
    expect(await read(), isNull);
    fakes.repo.shared['cm1'] = const NutritionShare(
      membershipId: 'cm1',
      since: '2026-12-01',
    );
    for (final d in sampleWeek.values) {
      await fakes.repo.saveDay(d);
    }
    expect(
      await read(),
      const NutritionWeekCounts(
        followed: 2,
        partly: 1,
        notFollowed: 1,
        notLogged: 3,
      ),
    );
    expect(await read(on: false), isNull);
  });

  screensUiTests({
    'checkin_nutrition': () => view(data(), nutrition: counts),
    'checkin_nutrition_sent': () => view(data(submitted: true, past: [sent()])),
  });
}
