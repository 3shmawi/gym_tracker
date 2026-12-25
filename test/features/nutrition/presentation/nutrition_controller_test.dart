import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/features/gym/domain/entities/workspace.dart';
import 'package:gym_tracker/features/gym/domain/usecases/refresh_memberships.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/repositories/nutrition_repositories.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_controller.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_providers.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_sync.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';

import '../../../helpers/gym_fakes.dart';
import '../../../helpers/memory_nutrition.dart' show FakeNutritionSync;
import '../helpers.dart';

class _Gym extends GymController {
  new(this.snapshot);

  final GymSnapshot snapshot;

  @override
  Future<GymSnapshot> build() async => snapshot;
}

void main() {
  late NutritionStore store;
  late MemoryNutritionRemote remote;
  var now = DateTime(2026, 12, 20, 9);

  setUp(() async {
    store = await NutritionStore.open();
    remote = MemoryNutritionRemote();
    now = DateTime(2026, 12, 20, 9);
    FakeNutritionSync.nudges = 0;
  });
  tearDown(() => store.close());

  GymSnapshot coachSpace() => GymSnapshot(
    memberships: [coachMember(id: coachA)],
    workspace: const GymWorkspace(coachA),
  );

  Future<ProviderContainer> app([GymSnapshot? gyms]) async {
    final c = ProviderContainer(
      overrides: [
        gymControllerProvider.overrideWith(
          () => _Gym(gyms ?? const GymSnapshot()),
        ),
        nutritionRepositoryProvider.overrideWithValue(store.repo),
        nutritionQueueProvider.overrideWithValue(store.queue),
        nutritionRemoteProvider.overrideWithValue(remote),
        nutritionSyncProvider.overrideWith(FakeNutritionSync.new),
        clockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(c.dispose);
    c.listen(nutritionControllerProvider, (_, _) {});
    await c.read(nutritionControllerProvider.future);
    return c;
  }

  Future<void> coachPlan({int version = 1}) => store.queue.replaceCoachPlans([
    RemoteCoachPlan(membershipId: coachA, version: version, body: planBody()),
  ]);

  NutritionData data(ProviderContainer c) =>
      c.read(nutritionControllerProvider).value!;
  NutritionController controller(ProviderContainer c) =>
      c.read(nutritionControllerProvider.notifier);

  Future<NutritionDay?> stored(String? m, String date) async =>
      ok<NutritionDay?>(await store.repo.day(m, date));

  test('own targets alone: seven days, today last and picked', () async {
    await store.repo.saveOwnTargets(targets);
    final c = await app();
    expect(data(c).membershipId, isNull);
    expect(data(c).days.first, '2026-12-14');
    expect(data(c).today, '2026-12-20');
    expect(data(c).selected, '2026-12-20');
    expect(data(c).plan!.targets, targets);
  });

  test('a gym space shows own targets; a coach space the coach', () async {
    await coachPlan();
    final gym = await app(
      GymSnapshot(memberships: [member()], workspace: const GymWorkspace('m1')),
    );
    expect(data(gym).membershipId, isNull);
    expect(data(gym).plan, isNull);
    final c = await app(coachSpace());
    expect(data(c).membershipId, coachA);
    expect(data(c).coachGym, 'Sara Ali');
    expect(data(c).plan, isNotNull);
  });

  test('the answer is saved; the picked one again clears it', () async {
    await coachPlan(version: 3);
    final c = await app(coachSpace());
    await controller(c).answer(NutritionAnswer.partly);
    var day = (await stored(coachA, '2026-12-20'))!;
    expect((day.answer, day.planVersion), (NutritionAnswer.partly, 3));
    await controller(c).answer(NutritionAnswer.partly);
    day = (await stored(coachA, '2026-12-20'))!;
    expect(day.answer, isNull);
    expect(FakeNutritionSync.nudges, 2);
  });

  test('water adds and takes 250 ml, never below 0 or over the cap', () async {
    await store.repo.saveOwnTargets(targets);
    final c = await app();
    await controller(c).addWater(-250);
    expect(await stored(null, '2026-12-20'), isNull);
    await controller(c).addWater(250);
    await controller(c).addWater(250);
    var day = (await stored(null, '2026-12-20'))!;
    // Own targets the account doesn't have carry no version.
    expect((day.waterMl, day.planVersion), (500, null));
    await controller(c).addWater(-500);
    day = (await stored(null, '2026-12-20'))!;
    expect(day.waterMl, isNull);
    await controller(c).addWater(100000);
    day = (await stored(null, '2026-12-20'))!;
    expect(day.waterMl, NutritionDay.maxWaterMl);
  });

  test('two quick taps both count', () async {
    await store.repo.saveOwnTargets(targets);
    final c = await app();
    await Future.wait([
      controller(c).addWater(250),
      controller(c).addWater(250),
    ]);
    expect((await stored(null, '2026-12-20'))!.waterMl, 500);
  });

  test('an earlier day changes that day', () async {
    await store.repo.saveOwnTargets(targets);
    final c = await app();
    controller(c).selectDay('2026-12-16');
    controller(c).selectDay('2026-01-01');
    await controller(c).answer(NutritionAnswer.notFollowed);
    expect(await stored(null, '2026-12-20'), isNull);
    expect(
      (await stored(null, '2026-12-16'))!.answer,
      NutritionAnswer.notFollowed,
    );
    expect(data(c).selected, '2026-12-16');
  });

  test('a save that fails says why and keeps what was there', () async {
    await store.repo.saveOwnTargets(targets);
    final c = await app();
    await store.db.execute('DROP TABLE nutrition_days');
    final write = await controller(c).answer(NutritionAnswer.followed);
    expect(write.failure, isNotNull);
    expect(write.askShare, isFalse);
  });

  test('the share question: once a run, not after an answer to it', () async {
    await coachPlan();
    final c = await app(coachSpace());
    expect(
      (await controller(c).answer(NutritionAnswer.followed)).askShare,
      isTrue,
    );
    // Swiped away: not again in this run.
    expect((await controller(c).addWater(250)).askShare, isFalse);
    // The next run asks again.
    final next = await app(coachSpace());
    expect((await controller(next).addWater(250)).askShare, isTrue);
    await controller(next).keepOnPhone();
    final third = await app(coachSpace());
    expect((await controller(third).addWater(250)).askShare, isFalse);
    expect(remote.shareCalls, isEmpty);
  });

  test('no question alone, when clearing, or once shared', () async {
    await store.repo.saveOwnTargets(targets);
    final own = await app();
    expect((await controller(own).addWater(250)).askShare, isFalse);
    await coachPlan();
    final c = await app(coachSpace());
    expect(await controller(c).shareYes(), isNull);
    final shared = await app(coachSpace());
    expect((await controller(shared).addWater(250)).askShare, isFalse);
    expect(remote.shareCalls, [(coachA, true, '2026-12-20')]);
    expect(data(shared).share!.since, '2026-12-20');
  });

  test('a share that fails stays unasked', () async {
    await coachPlan();
    final c = await app(coachSpace());
    remote.failWith = const NetworkFailure();
    expect(await controller(c).shareYes(), isNotNull);
    expect(ok(await store.repo.shareAsked(coachA)), isFalse);
  });

  test('a first plan is seen; a newer one is news until Got it', () async {
    await coachPlan();
    await app(coachSpace());
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await coachPlan(version: 2);
    final c = await app(coachSpace());
    expect(data(c).planUpdated, isTrue);
    await controller(c).gotIt();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(data(c).planUpdated, isFalse);
  });

  test('hide calories, and a new calendar day on resume', () async {
    await store.repo.saveOwnTargets(targets);
    final c = await app();
    await controller(c).setHideCalories(value: true);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(data(c).hideCalories, isTrue);
    controller(c).selectDay('2026-12-15');
    await controller(c).onResume();
    expect(data(c).selected, '2026-12-15');
    now = DateTime(2026, 12, 21, 0, 5);
    await controller(c).onResume();
    expect(data(c).today, '2026-12-21');
    expect(data(c).selected, '2026-12-21');
  });
}
