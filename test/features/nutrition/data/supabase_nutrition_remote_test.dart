import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/nutrition/data/supabase_nutrition_remote.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/repositories/nutrition_repositories.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../helpers.dart';

const me = '00000000-0000-4000-8000-000000000001';
const client = '00000000-0000-4000-8000-000000000002';
const String myMembership = coachA;
const String clientMembership = coachB;

Map<String, Object?> membership(
  String id,
  String person, {
  String role = 'trainee',
  String status = 'active',
  String kind = 'coach',
}) => {
  'id': id,
  'person_id': person,
  'role': role,
  'status': status,
  'gyms': {'kind': kind},
};

Map<String, Object?> dayRow(
  String person,
  int seq, {
  Object? followed = 'partly',
  Object? water = 500,
  Object? date = '2026-12-20',
}) => {
  'person_id': person,
  'membership_id': myMembership,
  'day': date,
  'followed': followed,
  'water_ml': water,
  'plan_version': 2,
  'updated_at': '2026-12-20T10:00:00.123456+00:00',
  'server_seq': seq,
};

void main() {
  final calls = <(String, Map<String, Object?>)>[];
  Object? Function(String name)? reply;

  SupabaseNutritionRemote remote({
    String? user = 'u1',
    List<Map<String, Object?>> memberships = const [],
    List<Map<String, Object?>> plans = const [],
    List<Map<String, Object?>> shares = const [],
    List<Map<String, Object?>> own = const [],
    List<Map<String, Object?>> days = const [],
  }) => SupabaseNutritionRemote(
    SupabaseClient('http://localhost', 'key'),
    retries: 0,
    userId: () => user,
    readPerson: (_) async => me,
    call: (name, params) async {
      calls.add((name, params));
      return reply!(name);
    },
    readMemberships: (_) async => memberships,
    readPlans: (ids) async => plans,
    readShares: (_) async => shares,
    readOwn: (_) async => own,
    readDays: (_, _, _) async => days,
  );

  setUp(() {
    calls.clear();
    reply = null;
  });

  test(
    'a coach who is also a client gets only their own plan, share and days',
    () async {
      final r = remote(
        memberships: [
          membership(myMembership, me),
          // A client of this person: RLS returns it to a coach.
          membership(clientMembership, client),
        ],
        plans: [
          {'membership_id': myMembership, 'version': 2, 'body': planBody()},
          {'membership_id': clientMembership, 'version': 1, 'body': planBody()},
        ],
        shares: [
          {
            'membership_id': myMembership,
            'person_id': me,
            'since': '2026-12-01',
          },
          {
            'membership_id': clientMembership,
            'person_id': client,
            'since': '2026-12-01',
          },
        ],
        days: [dayRow(me, 4), dayRow(client, 7)],
      );
      expect(
        [for (final p in ok(await r.coachPlans())) p.membershipId],
        [myMembership],
      );
      expect(
        [for (final s in ok(await r.myShares())) s.membershipId],
        [myMembership],
      );
      final page = ok(await r.pullDays(0));
      expect([for (final d in page.rows) d.seq], [4]);
      expect((page.lastSeq, page.received), (7, 2));
    },
  );

  test('only an active trainee membership of a coach counts', () {
    final ids = SupabaseNutritionRemote.parseMemberships([
      membership(myMembership, me, status: 'ended'),
      membership(myMembership, me, role: 'owner'),
      membership(myMembership, me, kind: 'gym'),
      membership('x or 1=1', me),
      {
        'id': myMembership,
        'person_id': me,
        'role': 'trainee',
        'status': 'active',
      },
    ], me);
    expect(ids, isEmpty);
  });

  test('hostile plan, share and day rows are dropped', () {
    final plans = SupabaseNutritionRemote.parsePlans(
      [
        {'membership_id': myMembership, 'version': 0, 'body': planBody()},
        {'membership_id': myMembership, 'version': 'two', 'body': planBody()},
        {'membership_id': myMembership, 'version': 1, 'body': 'text'},
        {'membership_id': 5, 'version': 1, 'body': planBody()},
      ],
      {myMembership},
    );
    expect(plans, isEmpty);
    expect(
      SupabaseNutritionRemote.parseShares([
        {'membership_id': 'x', 'person_id': me, 'since': '2026-12-01'},
        {'membership_id': myMembership, 'person_id': me, 'since': 'soon'},
        {'membership_id': myMembership, 'person_id': me, 'since': 3},
      ], me),
      isEmpty,
    );
    for (final bad in <Map<String, Object?>>[
      dayRow(me, 1, followed: 'maybe'),
      dayRow(me, 1, water: -5),
      dayRow(me, 1, water: 20001),
      dayRow(me, 1, water: 1.5),
      dayRow(me, 1, date: '2026-99-99'),
      {...dayRow(me, 1), 'updated_at': 'yesterday'},
      {...dayRow(me, 1), 'membership_id': 'nope'},
      {...dayRow(me, 1), 'plan_version': 0},
    ]) {
      expect(SupabaseNutritionRemote.parseDay(bad), isNull, reason: '$bad');
    }
    expect(
      () => SupabaseNutritionRemote.parsePage(
        [
          {'person_id': me},
        ],
        0,
        me,
      ),
      throwsFormatException,
    );
  });

  test('a day round-trips, with microseconds', () {
    final d = SupabaseNutritionRemote.parseDay(dayRow(me, 1))!;
    expect(SupabaseNutritionRemote.toItem(d), {
      'day': '2026-12-20',
      'updated_at': '2026-12-20T10:00:00.123456Z',
      'membership_id': myMembership,
      'followed': 'partly',
      'water_ml': 500,
      'plan_version': 2,
    });
    expect(
      SupabaseNutritionRemote.toItem(day('2026-12-20', answer: null)).keys,
      ['day', 'updated_at'],
    );
  });

  test('saveDays answers in order', () async {
    reply = (_) => {
      'results': [
        {'result': 'stored'},
        {'result': 'newer'},
        {'result': 'refused', 'reason': 'day_out_of_range'},
        {'result': 'what'},
        7,
      ],
    };
    final saved = ok(await remote().saveDays([day('2026-12-20')]));
    expect(
      [for (final s in saved) s.result],
      [
        NutritionDayResult.stored,
        NutritionDayResult.newer,
        NutritionDayResult.refused,
        null,
        null,
      ],
    );
    expect(saved[2].reason, 'day_out_of_range');
    expect(calls.single.$1, 'save_nutrition_days');
    reply = (_) => 'no';
    expect(await remote().saveDays([day('2026-12-20')]), isA<Failed<Object>>());
    expect(
      await remote().saveDays(List.generate(101, (_) => day('2026-12-20'))),
      isA<Failed<Object>>(),
    );
    expect(ok(await remote().saveDays([])), isEmpty);
  });

  test('own targets: save, plan_changed, unreadable rows', () async {
    reply = (_) => {'version': 3, 'updated_at': '2026-12-20T10:00:00Z'};
    final stored = ok(await remote().saveOwnTargets(2, targets));
    expect((stored as OwnTargetsStored).version, 3);
    expect(calls.single.$2, {
      'p_base_version': 2,
      'p_body': {
        'targets': {
          'protein_g': 160,
          'carbs_g': 210,
          'fat_g': 69,
          'water_ml': 3000,
        },
      },
    });
    reply = (_) =>
        throw const PostgrestException(message: 'plan_changed', code: 'P0001');
    expect(
      ok(await remote().saveOwnTargets(2, targets)),
      isA<OwnTargetsChanged>(),
    );

    expect(ok(await remote().ownTargets()), isNull);
    final row = <String, Object?>{
      'person_id': me,
      'body': planBody(),
      'version': 2,
      'updated_at': '2026-12-20T10:00:00Z',
    };
    expect(ok(await remote(own: [row]).ownTargets())!.version, 2);
    final bad = await remote(
      own: [
        {...row, 'body': <String, Object?>{}},
      ],
    ).ownTargets();
    expect((bad as Failed<Object?>).failure, isA<ValidationFailure>());
  });

  test("setShare sends the phone's day", () async {
    reply = (_) => {'on': true, 'since': '2026-12-20'};
    final on = await remote().setShare(
      myMembership,
      on: true,
      today: '2026-12-20',
    );
    expect(ok(on), '2026-12-20');
    expect(calls.single.$2, {
      'p_membership': myMembership,
      'p_on': true,
      'p_today': '2026-12-20',
    });
    reply = (_) => {'on': false, 'since': null};
    expect(
      ok(await remote().setShare(myMembership, on: false, today: 'x')),
      isNull,
    );
    reply = (_) => {'on': true};
    expect(
      await remote().setShare(myMembership, on: true, today: '2026-12-20'),
      isA<Failed<String?>>(),
    );
  });

  test('signed out: nothing is read or sent', () async {
    final r = remote(user: null);
    for (final result in [
      await r.coachPlans(),
      await r.myShares(),
      await r.saveDays([day('2026-12-20', answer: NutritionAnswer.partly)]),
      await r.pullDays(0),
      await r.ownTargets(),
      await r.saveOwnTargets(0, targets),
    ]) {
      expect((result as Failed<Object?>).failure, isA<UnauthorizedFailure>());
    }
    expect(calls, isEmpty);
  });

  test('personId is the own person', () async {
    expect(ok(await remote().personId()), me);
    expect(await remote(user: null).personId(), isA<Failed<String>>());
  });

  test('unconfigured: everything is unauthorized', () async {
    const r = UnconfiguredNutritionRemote();
    expect(await r.personId(), isA<Failed<String>>());
    expect(await r.coachPlans(), isA<Failed<Object>>());
    expect(await r.pullDays(0), isA<Failed<Object>>());
    expect(
      await r.setShare('m', on: true, today: '2026-12-20'),
      isA<Failed<String?>>(),
    );
  });
}
