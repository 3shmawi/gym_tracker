import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/di/dependencies.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_plan.dart';
import 'package:gym_tracker/features/workout/data/datasources/plan_templates.dart';
import 'package:gym_tracker/features/workout/domain/entities/chosen_day.dart';
import 'package:gym_tracker/features/workout/domain/entities/level.dart';
import 'package:gym_tracker/features/workout/domain/entities/next_workout.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_draft.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/domain/repositories/workout_repository.dart';
import 'package:gym_tracker/features/workout/domain/usecases/get_level.dart';
import 'package:gym_tracker/features/workout/domain/usecases/get_next_workout.dart';
import 'package:meta/meta.dart';

/// The workouts on this phone, whatever the workspace.
final localWorkoutRepositoryProvider = Provider<WorkoutRepository>(
  (ref) => Dependencies.workoutRepository,
);

/// What the screens use. Override in tests:
/// `workoutRepositoryProvider.overrideWithValue(fake)`. In a gym workspace
/// the app replaces it with one whose plan comes from the gym (`App`).
final workoutRepositoryProvider = Provider<WorkoutRepository>(
  (ref) => ref.watch(localWorkoutRepositoryProvider),
);

/// Runs after a workout is saved (the app uploads it and applies a plan
/// change that waited for it). Replaced by the gym feature.
final workoutFinishedHookProvider = Provider<Future<void> Function()>(
  (ref) => () async {},
);

/// What the member may change in the plan; everything, unless a gym says
/// otherwise. Replaced by the gym feature.
final planPermissionsProvider = Provider<PlanPermissions>(
  (ref) => PlanPermissions.solo,
);

/// "Now", injectable so tests can pin dates (missed-day logic).
final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// No automatic retry: the repository already retries with backoff, and
/// the error screen has a Try again button.
final nextWorkoutControllerProvider =
    AsyncNotifierProvider<NextWorkoutController, NextWorkout?>(
      NextWorkoutController.new,
      retry: (_, _) => null,
    );

/// What [NextWorkoutController.chooseDay] did.
@immutable
class DayChange {
  const new({this.left = false}) : setsToLose = 0;
  const new unchanged() : left = false, setsToLose = 0;
  const new needsLeave(this.setsToLose) : left = false;

  /// A workout in progress (with nothing logged, or confirmed) was left.
  final bool left;

  /// More than 0: nothing changed, because leaving the workout in progress
  /// would drop this many logged sets. Ask, then call again with
  /// `leaveWorkout: true`.
  final int setsToLose;
}

/// The workout waiting for the member; null when they have no plan.
/// Errors carry an `AppFailure`, for `ErrorView`.
class NextWorkoutController extends AsyncNotifier<NextWorkout?> {
  static const _getNext = GetNextWorkout();
  static const _getLevel = GetLevel();

  WorkoutRepository get _repo => ref.read(workoutRepositoryProvider);

  @override
  Future<NextWorkout?> build() async {
    final plan = _unwrap(await _repo.loadPlan());
    if (plan == null || plan.days.isEmpty) return null;
    final history = _unwrap(await _repo.loadHistory());
    final chosen = _unwrap(await _repo.loadChosenDay());
    final now = ref.read(clockProvider)();
    final draft = switch (await _repo.loadDraft()) {
      Success(:final value) => value,
      Failed() => null,
    };
    // A workout in progress: home shows its day, the one Continue opens
    // (not the next day of the plan, which may differ).
    final inProgressDay = draft != null && plan.dayById(draft.dayId) != null
        ? ChosenDay(draft.dayId)
        : null;
    return _getNext(
      plan,
      history,
      now: now,
      chosenDay: inProgressDay ?? chosen,
      // Resuming a workout started today isn't "another workout".
      workoutInProgress: draft != null,
      level: await _level(history, now),
      workspace: _repo.workspaceMembershipId,
    );
  }

  /// The level from the history. A new best level is saved (so a comeback
  /// stays fast after old history is trimmed) and counted once; if saving
  /// fails it is worked out again next time.
  Future<LevelProgress> _level(
    List<WorkoutSession> history,
    DateTime now,
  ) async {
    final stored = switch (await _repo.loadBestLevel()) {
      Success(:final value) => value,
      Failed() => Level.beginner,
    };
    final progress = _getLevel(history, now: now, best: stored);
    if (progress.best.index > stored.index &&
        await _repo.saveBestLevel(progress.best) is Success<void>) {
      unawaited(
        Analytics.capture('level_reached', {'level': progress.best.name}),
      );
    }
    return progress;
  }

  Future<void> retry() async {
    ref.invalidateSelf();
    await future.catchError((_) => null);
  }

  /// Saves the ready plan [template] and shows its first workout.
  Future<void> useTemplate([
    PlanTemplateId template = PlanTemplateId.split5,
  ]) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      _unwrap(await _repo.savePlan(template.plan));
      unawaited(
        Analytics.capture('plan_created', {
          'source': 'template',
          'template': template.id,
          'days': template.plan.days.length,
        }),
      );
      return await build();
    });
  }

  /// Makes the day at [dayIndex] the next workout (until a workout is
  /// finished). A workout in progress on another day is left: at once when
  /// nothing was logged yet; when sets were logged only with
  /// [leaveWorkout] (the screen asks first), otherwise nothing changes and
  /// [DayChange.setsToLose] says how many sets would go.
  Future<DayChange> chooseDay(int dayIndex, {bool leaveWorkout = false}) async {
    final days = state.value?.days;
    if (days == null || dayIndex < 0 || dayIndex >= days.length) {
      return const DayChange.unchanged();
    }
    final dayId = days[dayIndex].id;
    final draft = switch (await _repo.loadDraft()) {
      Success(:final value) => value,
      Failed() => null,
    };
    final leaving = draft != null && draft.dayId != dayId;
    if (leaving && draft.sets.isNotEmpty && !leaveWorkout) {
      return DayChange.needsLeave(draft.sets.length);
    }
    state = await AsyncValue.guard(() async {
      if (leaving) {
        _unwrap(await _repo.saveDraft(null));
        unawaited(
          Analytics.capture('workout_left', {'sets': draft.sets.length}),
        );
      }
      _unwrap(await _repo.saveChosenDay(ChosenDay(dayId)));
      unawaited(Analytics.capture('next_day_chosen', {'day': dayIndex + 1}));
      return await build();
    });
    return DayChange(left: leaving);
  }

  /// Starts the shown workout (or resumes one in progress). Returns false
  /// when it could not be saved.
  Future<bool> startWorkout() async {
    final next = state.value;
    if (next == null) return false;
    final existing = await _repo.loadDraft();
    if (existing case Success(value: final _?)) return true;
    final saved = await _repo.saveDraft(
      WorkoutDraft(dayId: next.day.id, startedAt: ref.read(clockProvider)()),
    );
    if (saved is Failed<void>) return false;
    unawaited(Analytics.capture('workout_started', {'day': next.dayIndex + 1}));
    return true;
  }

  static T _unwrap<T>(Result<T> result) => switch (result) {
    Success(:final value) => value,
    Failed(:final failure) => throw failure,
  };
}
