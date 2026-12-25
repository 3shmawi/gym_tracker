import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/analytics/analytics.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/workout/domain/entities/cardio.dart';
import 'package:gym_tracker/features/workout/domain/entities/chosen_day.dart';
import 'package:gym_tracker/features/workout/domain/entities/next_workout.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_draft.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/domain/repositories/workout_repository.dart';
import 'package:gym_tracker/features/workout/domain/usecases/get_next_workout.dart';
import 'package:gym_tracker/features/workout/domain/usecases/summarize_workout.dart';
import 'package:gym_tracker/features/workout/domain/usecases/working_sets.dart';
import 'package:gym_tracker/features/workout/domain/usecases/workout_flow.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';
import 'package:gym_tracker/features/workout/presentation/workout_analytics.dart';
import 'package:meta/meta.dart';

/// Everything the active-workout screen shows.
@immutable
class ActiveWorkout {
  const new({
    required this.day,
    required this.dayIndex,
    required this.totalDays,
    required this.draft,
    required this.previews,
    required this.cursor,
    required this.summary,
  });

  final WorkoutDay day;
  final int dayIndex;
  final int totalDays;
  final WorkoutDraft draft;

  /// Last time and the suggestion, per exercise (same order as [day]).
  final List<ExercisePreview> previews;

  /// The set to do now; null when every planned set is logged.
  final SetCursor? cursor;

  /// Sets, volume and records so far, for the finish sheet.
  final WorkoutSummary summary;

  int get plannedSets => day.totalSets;

  /// The last set logged, when it can be asked how many reps were left: a
  /// normal weight or rep set with reps, of an exercise still in the day.
  LoggedSet? get effortSet {
    final last = draft.sets.lastOrNull;
    if (last == null || last.warmup || last.isCardio || last.reps <= 0) {
      return null;
    }
    final exercise = day.exercises
        .where((e) => e.id == last.exerciseId)
        .firstOrNull;
    if (exercise == null ||
        exercise.unit == ExerciseUnit.seconds ||
        exercise.unit == ExerciseUnit.cardio) {
      return null;
    }
    return last;
  }

  /// Exercises with all their planned sets logged.
  int get exercisesDone => [
    for (final e in day.exercises)
      if (draft.countedSetsFor(e.id).length >= e.targetSets) e,
  ].length;
}

final activeWorkoutControllerProvider =
    AsyncNotifierProvider<ActiveWorkoutController, ActiveWorkout?>(
      ActiveWorkoutController.new,
      retry: (_, _) => null,
    );

/// The workout in progress; null when there is none. Every change is saved
/// to the phone right away.
class ActiveWorkoutController extends AsyncNotifier<ActiveWorkout?> {
  static const _flow = WorkoutFlow();
  static const _summarize = SummarizeWorkout();
  static const _getNext = GetNextWorkout();

  WorkoutRepository get _repo => ref.read(workoutRepositoryProvider);
  DateTime _now() => ref.read(clockProvider)();

  late List<WorkoutSession> _history;
  late WorkoutPlan _plan;

  @override
  Future<ActiveWorkout?> build() async {
    final draft = _unwrap(await _repo.loadDraft());
    if (draft == null) return null;
    final plan = _unwrap(await _repo.loadPlan());
    if (plan == null || plan.dayById(draft.dayId) == null) return null;
    _plan = plan;
    _history = _unwrap(await _repo.loadHistory());
    final kept = _keptTimer(plan, draft);
    if (!identical(kept, draft)) _unwrap(await _repo.saveDraft(kept));
    return _view(kept);
  }

  /// [draft] without a stopwatch that no longer has a round to fill: its
  /// exercise left the day, is not cardio, or has all its rounds logged.
  static WorkoutDraft _keptTimer(WorkoutPlan plan, WorkoutDraft draft) {
    final timer = draft.cardioTimer;
    if (timer == null) return draft;
    final exercise = plan
        .dayById(draft.dayId)
        ?.exercises
        .where((e) => e.id == timer.exerciseId)
        .firstOrNull;
    return exercise != null &&
            exercise.isCardio &&
            draft.countedSetsFor(exercise.id).length < exercise.targetSets
        ? draft
        : draft.copyWith(cardioTimer: () => null);
  }

  ActiveWorkout _view(WorkoutDraft draft) {
    final next = _getNext(
      _plan,
      _history,
      now: _now(),
      chosenDay: ChosenDay(draft.dayId),
      workspace: _repo.workspaceMembershipId,
    );
    return ActiveWorkout(
      day: next.day,
      dayIndex: next.dayIndex,
      totalDays: next.totalDays,
      draft: draft,
      previews: next.exercises,
      cursor: _flow.next(
        next.day,
        draft.sets,
        {for (final p in next.exercises) p.exercise.id: p.lastSets},
        focus: draft.focusId,
        suggestions: {
          for (final p in next.exercises) p.exercise.id: p.suggestion,
        },
      ),
      summary: _summarize(
        draft.sets,
        _history,
        startedAt: draft.startedAt,
        now: _now(),
        units: {for (final e in next.day.exercises) e.id: e.unit},
      ),
    );
  }

  Future<void> retry() async {
    ref.invalidateSelf();
    await future.catchError((_) => null);
  }

  /// Logs the current set. Inside a superset it moves to the partner that
  /// owes the round (even after a pick out of order) and starts no rest until
  /// the round is done; otherwise it starts the exercise's rest.
  ///
  /// A [warmup] set is only added: the same set stays next, no rest starts
  /// and a superset doesn't switch.
  Future<void> logSet({
    required double weight,
    required int reps,
    bool warmup = false,
  }) async {
    final current = state.value;
    final cursor = current?.cursor;
    if (current == null || cursor == null) return;
    final exercise = current.day.exercises[cursor.exerciseIndex];
    if (exercise.isCardio) return;
    final logged = LoggedSet(
      exerciseId: exercise.id,
      weight: _cleanWeight(weight),
      reps: reps.clamp(0, maxReps),
      warmup: warmup,
    );
    if (warmup) {
      await _save(
        current.draft.copyWith(
          sets: [...current.draft.sets, logged],
          restEndsAt: () => null,
        ),
      );
      return;
    }
    await _append(current, cursor, logged);
  }

  /// How many more reps the last set had left ([rir], 0 to
  /// [LoggedSet.maxRir]); null clears it. Ignored when there is no set to
  /// ask about ([ActiveWorkout.effortSet]) or the value is out of range.
  Future<void> setEffort(int? rir) async {
    final current = state.value;
    final last = current?.effortSet;
    if (current == null || last == null) return;
    if (rir != null && (rir < 0 || rir > LoggedSet.maxRir)) return;
    if (rir == last.rir) return;
    final sets = [...current.draft.sets]
      ..last = LoggedSet(
        exerciseId: last.exerciseId,
        weight: last.weight,
        reps: last.reps,
        rir: rir,
      );
    if (rir != null) {
      unawaited(Analytics.capture('set_effort_logged', {'left': rir}));
    }
    await _save(current.draft.copyWith(sets: sets));
  }

  /// Logs the current cardio round: a time, a distance or both. Refused when
  /// there is neither or a value is out of [CardioLimits]. It clears the
  /// stopwatch of this exercise; otherwise like [logSet].
  Future<void> logCardio({int? secs, int? meters}) async {
    final current = state.value;
    final cursor = current?.cursor;
    if (current == null || cursor == null) return;
    final exercise = current.day.exercises[cursor.exerciseIndex];
    if (!exercise.isCardio ||
        !CardioTarget(secs: secs, meters: meters).isValid) {
      return;
    }
    await _append(
      current,
      cursor,
      LoggedSet.cardio(exerciseId: exercise.id, secs: secs, meters: meters),
    );
  }

  Future<void> _append(
    ActiveWorkout current,
    SetCursor cursor,
    LoggedSet logged,
  ) async {
    final exercise = current.day.exercises[cursor.exerciseIndex];
    final sets = [...current.draft.sets, logged];
    final allDone = _flow.next(current.day, sets, const {}) == null;
    final step = _flow.afterLog(
      current.day,
      sets,
      cursor.exerciseIndex,
      focused: current.draft.focusId,
    );
    final next = step.next;
    final focusDone =
        current.draft.focusId == exercise.id &&
        countedSets(sets).where((s) => s.exerciseId == exercise.id).length >=
            exercise.targetSets;
    await _save(
      current.draft.copyWith(
        sets: sets,
        focusId: next != null
            ? () => current.day.exercises[next].id
            : focusDone
            ? () => null
            : null,
        restEndsAt: () => step.restSeconds > 0 && !allDone
            ? _now().add(Duration(seconds: step.restSeconds))
            : null,
        cardioTimer: current.draft.cardioTimer?.exerciseId == logged.exerciseId
            ? () => null
            : null,
      ),
    );
  }

  /// The exercise the stopwatch buttons act on: the cardio one being done.
  Exercise? _timed(ActiveWorkout? current) {
    final cursor = current?.cursor;
    if (current == null || cursor == null) return null;
    final exercise = current.day.exercises[cursor.exerciseIndex];
    return exercise.isCardio ? exercise : null;
  }

  /// Starts the stopwatch of the current cardio exercise, or continues it.
  /// Refused while another exercise holds one. Ends a running rest.
  Future<void> startTimer() {
    final current = state.value;
    final exercise = _timed(current);
    if (current == null || exercise == null) return Future.value();
    final timer = current.draft.cardioTimer;
    if (timer != null && (timer.exerciseId != exercise.id || timer.running)) {
      return Future.value();
    }
    return _save(
      current.draft.copyWith(
        restEndsAt: () => null,
        cardioTimer: () => CardioTimer(
          exerciseId: exercise.id,
          collectedMs: timer?.collectedMs ?? 0,
          startedAt: _now(),
        ),
      ),
    );
  }

  Future<void> stopTimer() {
    final current = state.value;
    final exercise = _timed(current);
    final timer = current?.draft.cardioTimer;
    if (current == null ||
        exercise == null ||
        timer == null ||
        timer.exerciseId != exercise.id ||
        !timer.running) {
      return Future.value();
    }
    final ran = _now().difference(timer.startedAt!).inMilliseconds;
    final collected = timer.collectedMs + (ran < 0 ? 0 : ran);
    return _save(
      current.draft.copyWith(
        cardioTimer: () => CardioTimer(
          exerciseId: exercise.id,
          collectedMs: collected > CardioTimer.maxCollectedMs
              ? CardioTimer.maxCollectedMs
              : collected,
        ),
      ),
    );
  }

  Future<void> resetTimer() {
    final current = state.value;
    final exercise = _timed(current);
    if (current == null ||
        exercise == null ||
        current.draft.cardioTimer?.exerciseId != exercise.id) {
      return Future.value();
    }
    return _save(current.draft.copyWith(cardioTimer: () => null));
  }

  /// Fixes a logged cardio round ([index] in the draft's sets).
  Future<void> editCardio(int index, {int? secs, int? meters}) {
    final current = state.value;
    final draft = current?.draft;
    if (draft == null || index < 0 || index >= draft.sets.length) {
      return Future.value();
    }
    final set = draft.sets[index];
    final cardio =
        set.isCardio ||
        current!.day.exercises.any((e) => e.id == set.exerciseId && e.isCardio);
    if (!cardio || !CardioTarget(secs: secs, meters: meters).isValid) {
      return Future.value();
    }
    final sets = [...draft.sets];
    sets[index] = LoggedSet.cardio(
      exerciseId: set.exerciseId,
      secs: secs,
      meters: meters,
    );
    return _save(draft.copyWith(sets: sets));
  }

  /// Does the exercise at [index] now, out of the planned order (field test
  /// 2026-11-03: alternating a back and a bench exercise). The rest, if
  /// any, keeps running. A finished exercise can't be picked.
  Future<void> pick(int index) {
    final current = state.value;
    if (current == null || index < 0 || index >= current.day.exercises.length) {
      return Future.value();
    }
    final exercise = current.day.exercises[index];
    if (current.draft.countedSetsFor(exercise.id).length >=
            exercise.targetSets ||
        current.cursor?.exerciseIndex == index) {
      return Future.value();
    }
    unawaited(
      Analytics.capture('workout_exercise_picked', {
        'position': index + 1,
        'exercises': current.day.exercises.length,
      }),
    );
    return _save(current.draft.copyWith(focusId: () => exercise.id));
  }

  /// Fixes a logged set ([index] in the draft's sets).
  Future<void> editSet(int index, {required double weight, required int reps}) {
    final draft = state.value?.draft;
    if (draft == null || index < 0 || index >= draft.sets.length) {
      return Future.value();
    }
    if (draft.sets[index].isCardio) return Future.value();
    final sets = [...draft.sets];
    sets[index] = LoggedSet(
      exerciseId: sets[index].exerciseId,
      weight: _cleanWeight(weight),
      reps: reps.clamp(0, maxReps),
      rir: sets[index].rir,
      warmup: sets[index].warmup,
    );
    return _save(draft.copyWith(sets: sets));
  }

  Future<void> deleteSet(int index) {
    final draft = state.value?.draft;
    if (draft == null || index < 0 || index >= draft.sets.length) {
      return Future.value();
    }
    return _save(draft.copyWith(sets: [...draft.sets]..removeAt(index)));
  }

  Future<void> addRest(Duration extra) {
    final draft = state.value?.draft;
    final ends = draft?.restEndsAt;
    if (draft == null || ends == null) return Future.value();
    return _save(draft.copyWith(restEndsAt: () => ends.add(extra)));
  }

  Future<void> endRest() {
    final draft = state.value?.draft;
    if (draft == null || draft.restEndsAt == null) return Future.value();
    return _save(draft.copyWith(restEndsAt: () => null));
  }

  /// Saves the workout to history, advances the plan and clears the draft.
  /// Returns false if saving failed (the draft is kept).
  Future<bool> finish() async {
    final current = state.value;
    if (current == null) return false;
    final saved = await _repo.saveSession(
      WorkoutSession(
        dayId: current.day.id,
        finishedAt: _now(),
        sets: current.draft.sets,
        startedAt: current.draft.startedAt,
      ),
    );
    if (saved is Failed<void>) {
      state = AsyncError(saved.failure, StackTrace.current);
      return false;
    }
    await _repo.saveDraft(null);
    unawaited(
      Analytics.capture(
        'workout_finished',
        WorkoutAnalytics.finished(
          day: current.day,
          dayNumber: current.dayIndex + 1,
          sets: current.summary.sets,
          warmupSets: current.draft.sets.where((s) => s.warmup).length,
          effortSets: current.draft.sets.where((s) => s.rir != null).length,
          plannedSets: current.plannedSets,
          minutes: current.summary.duration.inMinutes,
          records: current.summary.records.length,
          cardioRounds: current.draft.sets.where((s) => s.isCardio).length,
        ),
      ),
    );
    state = const AsyncData(null);
    ref.invalidate(nextWorkoutControllerProvider);
    unawaited(ref.read(workoutFinishedHookProvider)());
    return true;
  }

  /// Highest reps accepted per set; anything above is a typo.
  static const maxReps = 999;

  /// Highest weight accepted, kg.
  static const maxWeight = 1000.0;

  static double _cleanWeight(double kg) =>
      kg.isFinite ? kg.clamp(0, maxWeight).toDouble() : 0;

  Future<void> _save(WorkoutDraft draft) async {
    final previous = state.value;
    if (previous != null) state = AsyncData(_view(draft));
    final result = await _repo.saveDraft(draft);
    if (result case Failed(:final failure)) {
      state = AsyncError(failure, StackTrace.current);
    }
  }

  static T _unwrap<T>(Result<T> result) => switch (result) {
    Success(:final value) => value,
    Failed(:final failure) => throw failure,
  };
}
