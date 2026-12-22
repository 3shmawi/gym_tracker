import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/data/repositories/gym_workout_repository.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_plan.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/workout/data/datasources/plan_templates.dart';
import 'package:gym_tracker/features/workout/data/repositories/local_workout_repository.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_draft.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/repositories/workout_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../helpers/gym_fakes.dart';
import '../../../../helpers/plan_sync_fakes.dart';

/// A server that keeps every save in flight until the test opens its gate.
class _GatedServer extends FakePlanServer {
  final List<Completer<void>> gates = [];
  final List<WorkoutPlan> received = [];

  @override
  Future<Result<GymPlan>> save(
    String membershipId,
    int baseVersion,
    WorkoutPlan next,
  ) async {
    final gate = Completer<void>();
    gates.add(gate);
    await gate.future;
    received.add(next);
    return await super.save(membershipId, baseVersion, next);
  }
}

WorkoutPlan _named(String en) => WorkoutPlan(
  days: [
    WorkoutDay(
      id: 'day-1',
      name: LocalizedName(ar: en, en: en),
      exercises: const [],
    ),
  ],
);

void main() {
  late _GatedServer server;
  late MemoryPlanStore store;
  late LocalWorkoutRepository local;

  GymWorkoutRepository repo({String id = 'm1'}) => GymWorkoutRepository(
    inner: local,
    remote: server,
    store: store,
    outbox: MemoryOutbox(),
    membership: member(id: id),
  );

  Future<void> pump() async {
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    local = LocalWorkoutRepository(await SharedPreferences.getInstance());
    server = _GatedServer()..plan = gymPlan();
    store = MemoryPlanStore()
      ..data['m1'] = const StoredGymPlan(
        plan: PlanTemplates.fiveDaySplit,
        version: 1,
        seenVersion: 1,
      );
  });

  test('three quick saves: the server gets the first and the last', () async {
    final a = repo().savePlan(_named('A'));
    await pump();
    final b = repo().savePlan(_named('B'));
    final c = repo().savePlan(_named('C'));
    await pump();
    expect(server.gates, hasLength(1));
    server.gates[0].complete();
    await pump();
    expect(server.gates, hasLength(2));
    server.gates[1].complete();
    final results = await Future.wait([a, b, c]);

    expect(results.every((r) => r is Success<void>), isTrue);
    expect(server.received.map((p) => p.days.first.name.en), ['A', 'C']);
    expect(server.plan!.version, 3);
    final stored = store.data['m1']!;
    expect(stored.plan.days.first.name.en, 'C');
    expect(stored.version, 3);
    expect(stored.unsynced, isFalse);
  });

  test('a real change by the captain still wins', () async {
    final a = repo().savePlan(_named('A'));
    await pump();
    // The captain saves while the member's save is in flight.
    server.plan = gymPlan(version: 2, updatedBy: 'captain');
    server.gates[0].complete();
    final result = await a;
    expect(result, isA<Failed<void>>());
    expect((result as Failed<void>).failure, isA<PlanChangedFailure>());
    // The captain's plan replaced the member's.
    expect(store.data['m1']!.version, 2);
  });

  test('offline: kept on the phone as before', () async {
    server.failSave = const NetworkFailure();
    final a = repo().savePlan(_named('A'));
    await pump();
    server.gates[0].complete();
    expect(await a, isA<Success<void>>());
    final stored = store.data['m1']!;
    expect(stored.unsynced, isTrue);
    expect(stored.version, 1);
    expect(stored.plan.days.first.name.en, 'A');
  });

  test('the workspace is the membership id; solo has none', () {
    expect(repo(id: 'm-coach').workspaceMembershipId, 'm-coach');
    expect(local.workspaceMembershipId, isNull);
  });

  test('two memberships do not wait for each other', () async {
    store.data['m2'] = const StoredGymPlan(
      plan: PlanTemplates.fiveDaySplit,
      version: 0,
    );
    final a = repo().savePlan(_named('A'));
    final b = repo(id: 'm2').savePlan(_named('B'));
    await pump();
    expect(server.gates, hasLength(2));
    server.gates[0].complete();
    server.gates[1].complete();
    await Future.wait([a, b]);
  });

  test('without the right to save nothing is sent', () async {
    final r = GymWorkoutRepository(
      inner: local,
      remote: server,
      store: store,
      outbox: MemoryOutbox(),
      membership: member(status: MembershipStatus.ended),
    );
    expect(await r.savePlan(_named('A')), isA<Failed<void>>());
    expect(server.gates, isEmpty);
  });

  test('a workout in progress in the gym is not the solo one', () async {
    final gym = GymWorkoutRepository(
      inner: local.forWorkspace('m1'),
      remote: server,
      store: store,
      outbox: MemoryOutbox(),
      membership: member(),
    );
    Future<String?> day(WorkoutRepository r) async =>
        ((await r.loadDraft()) as Success<WorkoutDraft?>).value?.dayId;
    final at = DateTime.utc(2026, 11, 5);

    await gym.saveDraft(WorkoutDraft(dayId: 'day-1', startedAt: at));
    expect(await day(local), isNull);
    await local.saveDraft(WorkoutDraft(dayId: 'day-2', startedAt: at));
    expect(await day(gym), 'day-1');
    expect(await day(local), 'day-2');
  });
}
