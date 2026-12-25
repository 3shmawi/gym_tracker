import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/gym/domain/entities/workspace.dart';
import 'package:gym_tracker/features/gym/domain/usecases/refresh_memberships.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/repositories/nutrition_repositories.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_controller.dart';
import 'package:gym_tracker/features/nutrition/presentation/nutrition_home.dart';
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

/// A plan with the meals [ids]; lunch (`m2`) has two options.
Map<String, Object?> mealBody([List<String> ids = const ['m1', 'm2', 'm3']]) =>
    {
      ...planBody(),
      'meals': [
        for (final id in ids)
          {
            'id': id,
            'name': 'Meal $id',
            'options': [
              {'id': 'o1', 'name': 'First'},
              if (id == 'm2') {'id': 'o2', 'name': 'Second'},
            ],
          },
      ],
    };

void main() {
  late NutritionStore store;

  setUp(() async {
    store = await NutritionStore.open();
    FakeNutritionSync.nudges = 0;
  });
  tearDown(() => store.close());

  Future<void> plan(Map<String, Object?> body, {int version = 1}) =>
      store.queue.replaceCoachPlans([
        RemoteCoachPlan(membershipId: coachA, version: version, body: body),
      ]);

  Future<ProviderContainer> app() async {
    final c = ProviderContainer(
      overrides: [
        gymControllerProvider.overrideWith(
          () => _Gym(
            GymSnapshot(
              memberships: [coachMember(id: coachA)],
              workspace: const GymWorkspace(coachA),
            ),
          ),
        ),
        nutritionRepositoryProvider.overrideWithValue(store.repo),
        nutritionQueueProvider.overrideWithValue(store.queue),
        nutritionRemoteProvider.overrideWithValue(MemoryNutritionRemote()),
        nutritionSyncProvider.overrideWith(FakeNutritionSync.new),
        clockProvider.overrideWithValue(() => DateTime(2026, 12, 20, 9)),
        nutritionEnabledProvider.overrideWith(_On.new),
      ],
    );
    addTearDown(c.dispose);
    c.listen(nutritionControllerProvider, (_, _) {});
    await c.read(nutritionControllerProvider.future);
    return c;
  }

  NutritionData data(ProviderContainer c) =>
      c.read(nutritionControllerProvider).value!;
  NutritionController controller(ProviderContainer c) =>
      c.read(nutritionControllerProvider.notifier);

  Future<NutritionDay?> stored([String date = '2026-12-20']) async =>
      ok<NutritionDay?>(await store.repo.day(coachA, date));

  /// (answer, ticks, total) as text: a record compares maps by identity.
  Future<String> today([String date = '2026-12-20']) async {
    final d = (await stored(date))!;
    return '${d.answer?.wire} ${d.meals} ${d.mealsTotal}';
  }

  test('ticking gives the answer; unticking takes it back', () async {
    await plan(mealBody());
    final c = await app();
    final first = await controller(c).toggleMeal('m1');
    expect(first.askShare, isTrue);
    expect(await today(), 'partly {m1: o1} 3');
    await controller(c).toggleMeal('m2');
    await controller(c).toggleMeal('m3');
    expect((await stored())!.answer, NutritionAnswer.followed);
    for (final id in ['m1', 'm2', 'm3']) {
      await controller(c).toggleMeal(id);
    }
    expect(await today(), 'null {} 3');
    await controller(c).toggleMeal('gone');
    expect(FakeNutritionSync.nudges, 6);
  });

  test('a picked option is kept after unticking', () async {
    await plan(mealBody());
    final c = await app();
    await controller(c).pickOption('m2', 'o2');
    expect((await stored())!.meals, {'m2': 'o2'});
    await controller(c).toggleMeal('m2');
    expect((await stored())!.meals, isEmpty);
    expect(data(c).optionOf(data(c).meals[1]).id, 'o2');
    await controller(c).toggleMeal('m2');
    expect((await stored())!.meals, {'m2': 'o2'});
    // Another day starts from the first option again.
    controller(c).selectDay('2026-12-19');
    expect(data(c).optionOf(data(c).meals[1]).id, 'o1');
    await controller(c).pickOption('m2', 'nope');
    expect(await stored('2026-12-19'), isNull);
  });

  test('after a plan change only current meals are kept', () async {
    await plan(mealBody());
    final first = await app();
    await controller(first).toggleMeal('m1');
    await controller(first).toggleMeal('m2');
    await controller(first).toggleMeal('m3');
    await plan(mealBody(['m2', 'm4']), version: 2);
    final c = await app();
    expect(data(c).ticks, {'m2': 'o1'});
    await controller(c).addWater(250);
    expect(await today(), 'followed {m1: o1, m2: o1, m3: o1} 3');
    expect((await stored())!.planVersion, 1, reason: 'water changes no answer');
    await controller(c).toggleMeal('m4');
    await controller(c).toggleMeal('m4');
    final day = (await stored())!;
    expect(await today(), 'partly {m2: o1} 2');
    expect(day.planVersion, 2);
  });

  test('a plan that lost its meals drops the ticks', () async {
    await plan(mealBody());
    final first = await app();
    await controller(first).toggleMeal('m1');
    await plan(planBody(), version: 2);
    final c = await app();
    expect(data(c).meals, isEmpty);
    await controller(c).answer(NutritionAnswer.followed);
    expect(await today(), 'followed null null');
  });

  test('not followed: clears the ticks, again clears the answer', () async {
    await plan(mealBody());
    final c = await app();
    await controller(c).toggleMeal('m1');
    await controller(c).toggleNotFollowed();
    expect(await today(), 'not_followed {} 3');
    await controller(c).addWater(250);
    expect((await stored())!.answer, NutritionAnswer.notFollowed);
    await controller(c).toggleNotFollowed();
    expect((await stored())!.answer, isNull);
    await controller(c).toggleNotFollowed();
    await controller(c).toggleMeal('m1');
    expect(await today(), 'partly {m1: o1} 3');
  });

  test('a day answered before the meals keeps its answer', () async {
    await plan(planBody());
    final first = await app();
    controller(first).selectDay('2026-12-18');
    await controller(first).answer(NutritionAnswer.followed);
    await plan(mealBody(), version: 2);
    final c = await app();
    controller(c).selectDay('2026-12-18');
    await controller(c).addWater(250);
    expect(await today('2026-12-18'), 'followed null null');
    await controller(c).toggleMeal('m1');
    expect((await stored('2026-12-18'))!.answer, NutritionAnswer.partly);
    expect(await stored(), isNull);
  });

  test('water alone adds no ticks', () async {
    await plan(mealBody());
    final c = await app();
    await controller(c).addWater(250);
    expect(await today(), 'null null null');
  });

  test('the home card counts ticked meals', () async {
    await plan(mealBody());
    final c = await app();
    Future<NutritionHome> home() async {
      c.invalidate(nutritionHomeProvider);
      final sub = c.listen(nutritionHomeProvider, (_, _) {});
      final value = await c.read(nutritionHomeProvider.future);
      sub.close();
      return value!;
    }

    expect(((await home()).mealsDone, (await home()).mealsTotal), (0, 3));
    await controller(c).toggleMeal('m1');
    expect((await home()).mealsDone, 1);
    await controller(c).toggleNotFollowed();
    final said = await home();
    expect((said.mealsTotal, said.answer), (null, NutritionAnswer.notFollowed));
  });
}

class _On extends NutritionFlag {
  @override
  bool build() => true;
}
