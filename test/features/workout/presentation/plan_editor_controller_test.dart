import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/workout/data/datasources/plan_templates.dart';
import 'package:gym_tracker/features/workout/data/repositories/local_workout_repository.dart';
import 'package:gym_tracker/features/workout/domain/entities/chosen_day.dart';
import 'package:gym_tracker/features/workout/domain/entities/level.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_draft.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/domain/repositories/workout_repository.dart';
import 'package:gym_tracker/features/workout/domain/usecases/edit_plan.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/features/workout/presentation/plan_editor_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/scoped_workout_repository.dart';

/// Fails saving the plan [saveFailures] times, then delegates.
class _FailingSaves implements WorkoutRepository {
  new(this._inner);

  final WorkoutRepository _inner;

  @override
  String? get workspaceMembershipId => _inner.workspaceMembershipId;

  int saveFailures = 1;
  bool failLoad = false;

  @override
  Future<Result<void>> savePlan(WorkoutPlan plan) async {
    if (saveFailures > 0) {
      saveFailures--;
      return const Failed(UnknownFailure('disk full'));
    }
    return await _inner.savePlan(plan);
  }

  @override
  Future<Result<WorkoutPlan?>> loadPlan() async =>
      failLoad ? const Failed(ValidationFailure()) : await _inner.loadPlan();

  @override
  Future<Result<List<WorkoutSession>>> loadHistory() => _inner.loadHistory();
  @override
  Future<Result<void>> saveSession(WorkoutSession s) => _inner.saveSession(s);
  @override
  Future<Result<ChosenDay?>> loadChosenDay() => _inner.loadChosenDay();
  @override
  Future<Result<void>> saveChosenDay(ChosenDay? d) => _inner.saveChosenDay(d);
  @override
  Future<Result<WorkoutDraft?>> loadDraft() => _inner.loadDraft();
  @override
  Future<Result<void>> saveDraft(WorkoutDraft? d) => _inner.saveDraft(d);
  @override
  Future<Result<Level>> loadBestLevel() => _inner.loadBestLevel();
  @override
  Future<Result<void>> saveBestLevel(Level l) => _inner.saveBestLevel(l);
  @override
  Future<Result<void>> clearHistory() => _inner.clearHistory();
}

/// Holds every plan save until the test releases it, newest or oldest first.
class _SlowSaves extends _FailingSaves {
  new(super._inner);

  final List<WorkoutPlan> sent = [];
  final List<Completer<void>> gates = [];

  @override
  Future<Result<void>> savePlan(WorkoutPlan plan) async {
    sent.add(plan);
    final gate = Completer<void>();
    gates.add(gate);
    await gate.future;
    return await _inner.savePlan(plan);
  }
}

const _chest = LocalizedName(ar: 'صدر', en: 'Chest');
const _bench = LocalizedName(ar: 'بنش', en: 'Bench');
const _fly = LocalizedName(ar: 'فراشة', en: 'Fly');

T _ok<T>(Result<T> r) => (r as Success<T>).value;

void main() {
  late LocalWorkoutRepository repo;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    repo = LocalWorkoutRepository(await SharedPreferences.getInstance());
  });

  ProviderContainer container(WorkoutRepository r) {
    final c = ProviderContainer(
      overrides: [
        workoutRepositoryProvider.overrideWithValue(r),
        clockProvider.overrideWithValue(() => DateTime(2026, 11, 5, 18)),
      ],
    );
    addTearDown(c.dispose);
    // Keep the auto-disposed editor alive for the test.
    c.listen(planEditorControllerProvider, (_, _) {});
    return c;
  }

  Future<PlanEditorController> editor(ProviderContainer c) => c
      .read(planEditorControllerProvider.future)
      .then((_) => c.read(planEditorControllerProvider.notifier));

  PlanEditorState state(ProviderContainer c) =>
      c.read(planEditorControllerProvider).requireValue;

  test('no plan: an empty plan, nothing saved yet', () async {
    final c = container(repo);
    await editor(c);
    expect(state(c).plan.days, isEmpty);
    expect(_ok(await repo.loadPlan()), isNull);
  });

  test('build a plan from nothing: it is saved and becomes next', () async {
    final c = container(repo);
    final e = await editor(c);
    final dayId = await e.addDay(_chest);
    expect(dayId, startsWith('day-'));
    final benchId = await e.addExercise(dayId!, _bench);
    final flyId = await e.addExercise(dayId, _fly);
    expect(benchId, isNot(flyId));
    await e.setTargets(dayId, benchId!, sets: 4);
    await e.setTargets(dayId, benchId, weightStep: 1.25);

    final saved = _ok(await repo.loadPlan())!;
    expect(saved.days.single.name, _chest);
    final bench = saved.days.single.exercises.first;
    expect(bench.targetSets, 4);
    expect(bench.weightStep, 1.25);
    expect(bench.repsTop, isNull);
    expect(state(c).nextDayId, dayId);

    // A rep range is saved on the phone, and turned off again.
    expect(await e.setRange(dayId, benchId, top: 16), isNull);
    expect(_ok(await repo.loadPlan())!.days.single.exercises.first.repsTop, 16);
    expect(await e.setRange(dayId, benchId, top: null), isNull);
    expect(
      _ok(await repo.loadPlan())!.days.single.exercises.first.repsTop,
      isNull,
    );

    final next = await c.read(nextWorkoutControllerProvider.future);
    expect(next!.day.name, _chest);
    expect(next.exercises, hasLength(2));
  });

  test('new exercise ids never reuse ids from the history', () async {
    await repo.savePlan(PlanTemplates.fiveDaySplit);
    final c = container(repo);
    final e = await editor(c);
    final taken = takenIds(PlanTemplates.fiveDaySplit, const []);
    final id = await e.addExercise('day-1', _bench);
    expect(taken, isNot(contains(id)));
    // Delete it and add again: a different id.
    await e.deleteExercise('day-1', id!);
    final again = await e.addExercise('day-1', _bench);
    expect(again, isNot(id));
  });

  test('renaming keeps the id, so the history stays', () async {
    await repo.savePlan(PlanTemplates.fiveDaySplit);
    final c = container(repo);
    final e = await editor(c);
    await e.renameExercise(
      'day-1',
      'flat_db_press',
      const LocalizedName(ar: 'بنش دمبل', en: 'DB Bench'),
    );
    final first = _ok(await repo.loadPlan())!.days.first.exercises.first;
    expect(first.id, 'flat_db_press');
    expect(first.name.en, 'DB Bench');
  });

  test('reordering days keeps the waiting workout', () async {
    await repo.savePlan(PlanTemplates.fiveDaySplit);
    await repo.saveSession(
      WorkoutSession(
        dayId: 'day-1',
        finishedAt: DateTime(2026, 11, 4, 19),
        sets: const [],
      ),
    );
    final c = container(repo);
    final e = await editor(c);
    expect(state(c).nextDayId, 'day-2');
    // Legs (day 3) between day 1 and day 2: the history alone would now
    // say legs.
    await e.moveDay(2, 1);
    expect(state(c).nextDayId, 'day-2');
    expect(
      _ok(await repo.loadChosenDay()),
      const ChosenDay('day-2', byEdit: true),
    );
    final next = await c.read(nextWorkoutControllerProvider.future);
    expect(next!.day.id, 'day-2');
  });

  test('deleting the waiting day: the day after it waits', () async {
    await repo.savePlan(PlanTemplates.fiveDaySplit);
    await repo.saveSession(
      WorkoutSession(
        dayId: 'day-1',
        finishedAt: DateTime(2026, 11, 4, 19),
        sets: const [],
      ),
    );
    final c = container(repo);
    final e = await editor(c);
    await e.deleteDay('day-2');
    final next = await c.read(nextWorkoutControllerProvider.future);
    expect(next!.day.id, 'day-3');
  });

  test(
    'the day of the workout in progress can be edited, not deleted',
    () async {
      await repo.savePlan(PlanTemplates.fiveDaySplit);
      await repo.saveDraft(
        WorkoutDraft(dayId: 'day-1', startedAt: DateTime(2026, 11, 5, 17)),
      );
      final c = container(repo);
      final e = await editor(c);
      expect(state(c).lockedDayId, 'day-1');
      expect(await e.deleteDay('day-1'), PlanEditError.lockedDay);
      expect(_ok(await repo.loadPlan())!.days, hasLength(5));
      expect(await e.setTargets('day-1', 'flat_db_press', sets: 5), isNull);
      expect(
        await e.renameDay('day-1', const LocalizedName(ar: 'أ', en: 'A')),
        isNull,
      );
      expect(await e.moveDay(0, 1), isNull);
      final saved = _ok(await repo.loadPlan())!;
      expect(saved.days[1].id, 'day-1');
      expect(saved.dayById('day-1')!.name.en, 'A');
      expect(
        saved
            .dayById('day-1')!
            .exercises
            .firstWhere((x) => x.id == 'flat_db_press')
            .targetSets,
        5,
      );
      // Other days stay editable.
      expect(await e.deleteDay('day-5'), isNull);
    },
  );

  test('a failed save keeps the change on screen; retry saves it', () async {
    await repo.savePlan(PlanTemplates.fiveDaySplit);
    final flaky = _FailingSaves(repo);
    final c = container(flaky);
    final e = await editor(c);
    await e.renameDay('day-3', const LocalizedName(ar: 'أرجل', en: 'Leg day'));
    expect(state(c).saveFailure, isA<UnknownFailure>());
    expect(state(c).plan.days[2].name.en, 'Leg day');
    expect(_ok(await repo.loadPlan())!.days[2].name.en, 'Legs');

    await e.retrySave();
    expect(state(c).saveFailure, isNull);
    expect(_ok(await repo.loadPlan())!.days[2].name.en, 'Leg day');
  });

  test('a load failure is an error with retry', () async {
    final flaky = _FailingSaves(repo)..failLoad = true;
    final c = container(flaky);
    await expectLater(
      c.read(planEditorControllerProvider.future),
      throwsA(isA<ValidationFailure>()),
    );
    flaky.failLoad = false;
    await c.read(planEditorControllerProvider.notifier).retry();
    expect(c.read(planEditorControllerProvider).hasError, isFalse);
  });

  test('refused edits change nothing', () async {
    await repo.savePlan(
      const WorkoutPlan(
        days: [WorkoutDay(id: 'only', name: _chest, exercises: [])],
      ),
    );
    final c = container(repo);
    final e = await editor(c);
    expect(await e.deleteDay('only'), PlanEditError.lastDay);
    expect(
      await e.renameDay('only', const LocalizedName(ar: '', en: '')),
      PlanEditError.invalidName,
    );
    expect(await e.addExercise('nope', _bench), isNull);
    expect(state(c).plan.days.single.name, _chest);
  });

  test('hostile names are saved as text', () async {
    final c = container(repo);
    final e = await editor(c);
    const hostile = LocalizedName(
      ar: "'; DROP TABLE plan;--",
      en: r'<img src=x onerror=alert(1)> ${x}',
    );
    final id = await e.addDay(hostile);
    expect(id, isNotNull);
    expect(_ok(await repo.loadPlan())!.days.single.name, hostile);
  });

  test('rapid edits: the screen never goes back to an older plan', () async {
    await repo.savePlan(PlanTemplates.fiveDaySplit);
    final slow = _SlowSaves(repo);
    final c = container(slow);
    final e = await editor(c);
    const one = LocalizedName(ar: 'واحد', en: 'One');
    const two = LocalizedName(ar: 'اتنين', en: 'Two');
    final first = e.renameDay('day-1', one);
    final second = e.renameDay('day-1', two);
    await Future<void>.delayed(Duration.zero);
    expect(state(c).plan.days.first.name, two);
    // The older save returns after the newer edit: it changes nothing.
    slow.gates[0].complete();
    await first;
    expect(state(c).plan.days.first.name, two);
    expect(state(c).saveFailure, isNull);
    slow.gates[1].complete();
    await second;
    expect(state(c).plan.days.first.name, two);
    expect(slow.sent.last.days.first.name, two);
    expect(_ok(await repo.loadPlan())!.days.first.name, two);
  });

  test('rapid edits: an old save failing does not show an error', () async {
    await repo.savePlan(PlanTemplates.fiveDaySplit);
    final c = container(_SlowSaves(repo)..saveFailures = 0);
    final e = await editor(c);
    final slow = c.read(workoutRepositoryProvider) as _SlowSaves;
    final first = e.renameDay('day-1', const LocalizedName(ar: 'أ', en: 'A'));
    final second = e.renameDay('day-1', const LocalizedName(ar: 'ب', en: 'B'));
    await Future<void>.delayed(Duration.zero);
    slow.gates[1].complete();
    await second;
    slow.gates[0].complete();
    await first;
    expect(state(c).plan.days.first.name.en, 'B');
    expect(state(c).saveFailure, isNull);
  });

  group('per workspace', () {
    Future<void> gymWorkout() async {
      await repo.savePlan(PlanTemplates.fiveDaySplit);
      await repo.saveSession(
        WorkoutSession(
          dayId: legacyDayId(0),
          finishedAt: DateTime(2026, 11, 4, 9),
          sets: const [],
          membershipId: 'm-gym',
        ),
      );
    }

    test("the next day ignores another workspace's workouts", () async {
      await gymWorkout();
      final c = container(ScopedWorkoutRepository(repo, 'm-coach'));
      await editor(c);
      expect(state(c).nextDayId, legacyDayId(0));
    });

    test("the next day follows this workspace's workouts", () async {
      await gymWorkout();
      final c = container(ScopedWorkoutRepository(repo, 'm-gym'));
      await editor(c);
      expect(state(c).nextDayId, legacyDayId(1));
    });
  });
}
