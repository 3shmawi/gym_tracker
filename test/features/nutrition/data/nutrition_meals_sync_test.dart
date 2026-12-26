import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/nutrition/data/supabase_nutrition_remote.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/repositories/nutrition_repositories.dart';
import 'package:gym_tracker/features/nutrition/domain/usecases/sync_nutrition.dart';

import '../helpers.dart';

NutritionDay ticked({
  Map<String, String>? meals = const {'m1': 'o2'},
  int? total = 4,
  String? membershipId = coachA,
}) => NutritionDay(
  membershipId: membershipId,
  day: '2026-12-20',
  answer: NutritionAnswer.partly,
  meals: meals,
  mealsTotal: total,
  updatedAt: DateTime.utc(2026, 12, 20, 10),
);

void main() {
  late NutritionStore store;

  setUp(() async => store = await NutritionStore.open());
  tearDown(() => store.close());

  Future<NutritionDay?> stored() async =>
      ok<NutritionDay?>(await store.repo.day(coachA, '2026-12-20'));

  test('ticks are stored and read back, an empty set too', () async {
    await store.repo.saveDay(ticked());
    expect(await stored(), ticked());
    expect((await store.queue.pending()).single.meals, {'m1': 'o2'});
    await store.repo.saveDay(ticked(meals: const {}));
    expect((await stored())!.meals, isEmpty);
    expect((await stored())!.mealsTotal, 4);
  });

  test('ticks that break the rules are refused', () async {
    for (final bad in [
      ticked(total: null),
      ticked(meals: null),
      ticked(total: 9),
      ticked(total: 0),
      ticked(meals: const {'m1': 'o1', 'm2': 'o1'}, total: 1),
      ticked(meals: const {'bad id': 'o1'}),
      ticked(membershipId: null),
    ]) {
      final result = await store.repo.saveDay(bad);
      expect((result as Failed<void>).failure, isA<ValidationFailure>());
    }
  });

  test('unreadable ticks: the day without them', () async {
    await store.repo.saveDay(ticked());
    for (final (meals, total) in [
      ('not json', 4),
      ('[1]', 4),
      ('{"m1": 2}', 4),
      ('{"m1": "o1"}', 99),
      ('{"m1": "o1"}', null),
    ]) {
      await store.db.update('nutrition_days', {
        'meals': meals,
        'meals_total': total,
      });
      final day = (await stored())!;
      expect(
        (day.answer, day.meals, day.mealsTotal),
        (NutritionAnswer.partly, null, null),
        reason: meals,
      );
    }
  });

  test('sent only when the day has them', () {
    final item = SupabaseNutritionRemote.toItem(ticked());
    expect(item['meals'], {'m1': 'o2'});
    expect(item['meals_total'], 4);
    final plain = SupabaseNutritionRemote.toItem(
      ticked(meals: null, total: null),
    );
    expect(plain.containsKey('meals'), isFalse);
    expect(plain.containsKey('meals_total'), isFalse);
    expect(
      SupabaseNutritionRemote.toItem(ticked(meals: const {}))['meals'],
      isEmpty,
    );
  });

  test('read in the pull; bad ticks leave the day', () {
    Map<String, Object?> row(Object? meals, Object? total) => {
      'person_id': 'me',
      'membership_id': coachA,
      'day': '2026-12-20',
      'followed': 'partly',
      'meals': meals,
      'meals_total': total,
      'updated_at': '2026-12-20T10:00:00Z',
      'server_seq': 1,
    };
    final good = SupabaseNutritionRemote.parseDay(row({'m1': 'o2'}, 4))!;
    expect(good.meals, {'m1': 'o2'});
    expect(good.mealsTotal, 4);
    for (final (meals, total) in <(Object?, Object?)>[
      (null, null),
      ('x', 4),
      ({'m1': 1}, 4),
      ({'m1': 'o1'}, 'four'),
      ({'m1': 'o1'}, null),
      ({'m1': 'o1', 'm2': 'o1'}, 1),
    ]) {
      final day = SupabaseNutritionRemote.parseDay(row(meals, total))!;
      expect((day.meals, day.mealsTotal), (null, null), reason: '$meals');
    }
  });

  test('a shared day goes up with its ticks and comes back', () async {
    final remote = MemoryNutritionRemote()
      ..shares = [
        ...SupabaseNutritionRemote.parseShares([
          {'membership_id': coachA, 'person_id': 'p', 'since': '2026-12-01'},
        ], 'p'),
      ]
      ..pages = [
        [
          RemoteNutritionDay(
            day: ticked(meals: const {'m2': 'o1'})
                .copyAt(DateTime.utc(2026, 12, 20, 11)),
            seq: 3,
          ),
        ],
      ];
    await store.repo.saveDay(ticked());
    await SyncNutrition(
      remote: remote,
      queue: store.queue,
      backupOn: () => false,
    )();
    expect(remote.savedDays.single.single.meals, {'m1': 'o2'});
    expect((await stored())!.meals, {'m2': 'o1'});
  });
}

extension on NutritionDay {
  NutritionDay copyAt(DateTime at) => NutritionDay(
    membershipId: membershipId,
    day: this.day,
    answer: answer,
    meals: meals,
    mealsTotal: mealsTotal,
    updatedAt: at,
  );
}
