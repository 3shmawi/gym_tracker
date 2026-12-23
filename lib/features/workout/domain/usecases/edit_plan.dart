import 'package:gym_tracker/features/workout/domain/entities/cardio.dart';
import 'package:gym_tracker/features/workout/domain/entities/chosen_day.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/domain/usecases/get_next_workout.dart';
import 'package:gym_tracker/features/workout/domain/usecases/plan_rules.dart';

/// Why an edit was refused.
enum PlanEditError {
  /// The day of the workout in progress can't be deleted.
  lockedDay,

  /// A plan keeps at least one day.
  lastDay,

  /// The day or exercise isn't in the plan (an old link, a stale screen).
  notFound,

  /// A name that can't be saved (empty or too long).
  invalidName,

  /// [PlanLimits.maxDays] or [PlanLimits.maxExercisesPerDay] reached.
  tooMany,

  /// The member's gym doesn't let them make this change (or took the right
  /// away while the editor was open).
  notAllowed,

  /// The day already has this exercise (the same id twice in one day is
  /// not allowed).
  duplicate,
}

class PlanEditException implements Exception {
  const new(this.reason);
  final PlanEditError reason;

  @override
  String toString() => 'PlanEditException(${reason.name})';
}

/// Every change the plan editor makes, as pure functions: plan in, new plan
/// out, or a [PlanEditException]. The day of the workout in progress can be
/// edited like any other (the workout points at ids and reloads the plan);
/// only deleting it is refused (`deleteDay`'s `lockedDayId`).
///
/// Days and exercises are found by id. Targets are clamped to
/// [PlanLimits]. The last exercise of a day never stays "superset with
/// next" (there is no next).
class EditPlan {
  const new();

  WorkoutPlan addDay(
    WorkoutPlan plan,
    LocalizedName name, {
    required String id,
  }) {
    if (plan.days.length >= PlanLimits.maxDays) {
      throw const PlanEditException(PlanEditError.tooMany);
    }
    _checkName(name);
    return WorkoutPlan(
      days: [
        ...plan.days,
        WorkoutDay(id: id, name: name, exercises: const []),
      ],
    );
  }

  WorkoutPlan renameDay(WorkoutPlan plan, String dayId, LocalizedName name) {
    _checkName(name);
    return _updateDay(plan, dayId, (day) => day.copyWith(name: name));
  }

  /// Deleting is the one edit [lockedDayId] (the day of the workout in
  /// progress) blocks: the workout would have no day.
  WorkoutPlan deleteDay(WorkoutPlan plan, String dayId, {String? lockedDayId}) {
    _dayIndex(plan, dayId);
    if (dayId == lockedDayId) {
      throw const PlanEditException(PlanEditError.lockedDay);
    }
    if (plan.days.length <= PlanLimits.minDays) {
      throw const PlanEditException(PlanEditError.lastDay);
    }
    return WorkoutPlan(days: [...plan.days.where((d) => d.id != dayId)]);
  }

  /// Moves the day at [from] so it ends up at [to] (both 0-based, [to] in
  /// the list after the move).
  WorkoutPlan moveDay(WorkoutPlan plan, int from, int to) =>
      WorkoutPlan(days: _move(plan.days, from, to));

  WorkoutPlan addExercise(
    WorkoutPlan plan,
    String dayId,
    LocalizedName name, {
    required String id,
    bool cardio = false,
  }) {
    _checkName(name);
    return _updateDay(plan, dayId, (day) {
      if (day.exercises.length >= PlanLimits.maxExercisesPerDay) {
        throw const PlanEditException(PlanEditError.tooMany);
      }
      return day.copyWith(
        exercises: [
          ...day.exercises,
          // Defaults: PlanLimits.newSets × newReps, newRest, newWeightStep;
          // cardio is one round of 20 minutes.
          if (cardio)
            Exercise(
              id: id,
              name: name,
              targetSets: 1,
              targetReps: 1,
              restSeconds: PlanLimits.newCardioRest,
              unit: ExerciseUnit.cardio,
              targetSecs: PlanLimits.newCardioSecs,
            )
          else
            Exercise(id: id, name: name),
        ],
      );
    });
  }

  /// Adds [exercise] as it is (its id, name and targets) to the day. Used by
  /// the library: the id is the library's, so the member's earlier workouts
  /// of it show up again. The same id may be in different days, not twice in
  /// one.
  WorkoutPlan addLibraryExercise(
    WorkoutPlan plan,
    String dayId,
    Exercise exercise,
  ) => _updateDay(plan, dayId, (day) {
    if (day.exercises.any((e) => e.id == exercise.id)) {
      throw const PlanEditException(PlanEditError.duplicate);
    }
    if (day.exercises.length >= PlanLimits.maxExercisesPerDay) {
      throw const PlanEditException(PlanEditError.tooMany);
    }
    return day.copyWith(exercises: [...day.exercises, exercise]);
  });

  WorkoutPlan renameExercise(
    WorkoutPlan plan,
    String dayId,
    String exerciseId,
    LocalizedName name,
  ) {
    _checkName(name);
    return _updateExercise(
      plan,
      dayId,
      exerciseId,
      (e) => e.copyWith(name: name),
    );
  }

  WorkoutPlan deleteExercise(
    WorkoutPlan plan,
    String dayId,
    String exerciseId,
  ) => _updateDay(plan, dayId, (day) {
    if (!day.exercises.any((e) => e.id == exerciseId)) {
      throw const PlanEditException(PlanEditError.notFound);
    }
    return day.copyWith(
      exercises: [...day.exercises.where((e) => e.id != exerciseId)],
    );
  });

  WorkoutPlan moveExercise(WorkoutPlan plan, String dayId, int from, int to) =>
      _updateDay(
        plan,
        dayId,
        (day) => day.copyWith(exercises: _move(day.exercises, from, to)),
      );

  WorkoutPlan setSuperset(
    WorkoutPlan plan,
    String dayId,
    String exerciseId, {
    required bool withNext,
  }) => _updateExercise(
    plan,
    dayId,
    exerciseId,
    (e) => e.copyWith(supersetWithNext: withNext),
  );

  /// Changes the targets given; each is clamped to [PlanLimits]. A weight
  /// step that isn't a finite number above 0 is refused. A rep range stays
  /// valid: raising the reps above its top raises the top with them.
  WorkoutPlan setTargets(
    WorkoutPlan plan,
    String dayId,
    String exerciseId, {
    int? sets,
    int? reps,
    int? restSeconds,
    double? weightStep,
    ExerciseUnit? unit,
  }) {
    if (weightStep != null &&
        (!weightStep.isFinite ||
            weightStep <= 0 ||
            weightStep > PlanLimits.maxWeightStep)) {
      throw const PlanEditException(PlanEditError.notFound);
    }
    return _updateExercise(plan, dayId, exerciseId, (e) {
      // The kind never changes (docs/designs/cardio_logging.md).
      if (unit != null && (unit == ExerciseUnit.cardio) != e.isCardio) {
        throw const PlanEditException(PlanEditError.notFound);
      }
      // A cardio round is always 1 rep.
      final newReps = e.isCardio ? null : reps;
      final changed = e.copyWith(
        targetSets: sets?.clamp(PlanLimits.minSets, PlanLimits.maxSets),
        targetReps: newReps?.clamp(PlanLimits.minReps, PlanLimits.maxReps),
        restSeconds: restSeconds?.clamp(PlanLimits.minRest, PlanLimits.maxRest),
        weightStep: weightStep,
        unit: unit,
      );
      final top = changed.repsTop;
      return top != null && top < changed.targetReps
          ? changed.withRange(changed.targetReps)
          : changed;
    });
  }

  /// Sets the target of a cardio exercise. Refused for another kind and for
  /// a target outside [CardioLimits].
  WorkoutPlan setCardioTarget(
    WorkoutPlan plan,
    String dayId,
    String exerciseId,
    CardioTarget target,
  ) => _updateExercise(plan, dayId, exerciseId, (e) {
    if (!e.isCardio || !target.isValid) {
      throw const PlanEditException(PlanEditError.notFound);
    }
    return e.withCardio(target);
  });

  /// The default top when a range is turned on: the current reps + 4
  /// (12 → 12–16; owner's choice, docs/designs/rep_ranges.md).
  static const defaultRangeWidth = 4;

  /// Sets the top of the exercise's rep range, clamped to
  /// `[reps, PlanLimits.maxReps]`; null removes the range.
  WorkoutPlan setRange(
    WorkoutPlan plan,
    String dayId,
    String exerciseId, {
    required int? top,
  }) => _updateExercise(plan, dayId, exerciseId, (e) {
    if (e.isCardio) {
      throw const PlanEditException(PlanEditError.notFound);
    }
    return e.withRange(top?.clamp(e.targetReps, PlanLimits.maxReps));
  });

  static void _checkName(LocalizedName name) {
    if (!PlanNames.isValid(name)) {
      throw const PlanEditException(PlanEditError.invalidName);
    }
  }

  static int _dayIndex(WorkoutPlan plan, String dayId) {
    final i = plan.indexOfDay(dayId);
    if (i < 0) throw const PlanEditException(PlanEditError.notFound);
    return i;
  }

  static WorkoutPlan _updateDay(
    WorkoutPlan plan,
    String dayId,
    WorkoutDay Function(WorkoutDay day) change,
  ) {
    final i = _dayIndex(plan, dayId);
    final days = [...plan.days];
    days[i] = _endSupersets(change(days[i]));
    return WorkoutPlan(days: days);
  }

  static WorkoutPlan _updateExercise(
    WorkoutPlan plan,
    String dayId,
    String exerciseId,
    Exercise Function(Exercise exercise) change,
  ) => _updateDay(plan, dayId, (day) {
    final i = day.exercises.indexWhere((e) => e.id == exerciseId);
    if (i < 0) throw const PlanEditException(PlanEditError.notFound);
    final exercises = [...day.exercises];
    exercises[i] = change(exercises[i]);
    return day.copyWith(exercises: exercises);
  });

  /// The last exercise has no "next" to superset with.
  static WorkoutDay _endSupersets(WorkoutDay day) {
    final last = day.exercises.lastOrNull;
    if (last == null || !last.supersetWithNext) return day;
    return day.copyWith(
      exercises: [
        ...day.exercises.take(day.exercises.length - 1),
        last.copyWith(supersetWithNext: false),
      ],
    );
  }

  static List<T> _move<T>(List<T> items, int from, int to) {
    if (from < 0 || from >= items.length || to < 0 || to >= items.length) {
      throw const PlanEditException(PlanEditError.notFound);
    }
    final list = [...items];
    final item = list.removeAt(from);
    list.insert(to, item);
    return list;
  }
}

/// After a plan edit, the workout that was waiting stays waiting: adding,
/// renaming, reordering or deleting other days never changes "next". If
/// the waiting day itself was deleted, the next day after it (in the old
/// order) that still exists waits instead.
///
/// Returns the [ChosenDay] to save with the edited plan: the member's own
/// choice when it still holds, a pin (`byEdit`) when the history alone
/// would now point elsewhere, or null when it already points there.
class KeepNextWorkout {
  const new({this.getNext = const GetNextWorkout()});

  final GetNextWorkout getNext;

  ChosenDay? call({
    required WorkoutPlan? before,
    required WorkoutPlan after,
    required List<WorkoutSession> history,
    required ChosenDay? chosen,
    required DateTime now,
    required String? workspace,
  }) {
    if (after.days.isEmpty) return null;
    if (before == null || before.days.isEmpty) return null;
    final waiting = getNext(
      before,
      history,
      now: now,
      chosenDay: chosen,
      workspace: workspace,
    ).day;
    final target = _survivor(before, after, waiting.id);
    if (chosen != null && !chosen.byEdit && chosen.dayId == target) {
      return chosen;
    }
    final natural = getNext(
      after,
      history,
      now: now,
      workspace: workspace,
    ).day.id;
    return natural == target ? null : ChosenDay(target, byEdit: true);
  }

  /// [dayId] if [after] still has it, else the next day after it in
  /// [before] that [after] has, else [after]'s first day.
  static String _survivor(WorkoutPlan before, WorkoutPlan after, String dayId) {
    final start = before.indexOfDay(dayId);
    for (var k = 0; k < before.days.length; k++) {
      final id = before.days[(start + k) % before.days.length].id;
      if (after.indexOfDay(id) >= 0) return id;
    }
    return after.days.first.id;
  }
}

/// Every id the plan and history use, so a new id never repeats one.
Set<String> takenIds(WorkoutPlan plan, List<WorkoutSession> history) => {
  for (final d in plan.days) ...[d.id, for (final e in d.exercises) e.id],
  for (final s in history) ...[
    s.dayId,
    for (final set in s.sets) set.exerciseId,
  ],
};
