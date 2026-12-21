import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/workout/domain/entities/chosen_day.dart';
import 'package:gym_tracker/features/workout/domain/entities/level.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_draft.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/domain/repositories/workout_repository.dart';

/// Wraps a repository and pretends to be the active workspace
/// [workspaceMembershipId] (a gym or coaching membership id).
class ScopedWorkoutRepository implements WorkoutRepository {
  const new(this._inner, this.workspaceMembershipId);

  final WorkoutRepository _inner;

  @override
  final String? workspaceMembershipId;

  @override
  Future<Result<WorkoutPlan?>> loadPlan() => _inner.loadPlan();

  @override
  Future<Result<void>> savePlan(WorkoutPlan plan) => _inner.savePlan(plan);

  @override
  Future<Result<List<WorkoutSession>>> loadHistory() => _inner.loadHistory();

  @override
  Future<Result<void>> saveSession(WorkoutSession session) =>
      _inner.saveSession(session);

  @override
  Future<Result<ChosenDay?>> loadChosenDay() => _inner.loadChosenDay();

  @override
  Future<Result<void>> saveChosenDay(ChosenDay? day) =>
      _inner.saveChosenDay(day);

  @override
  Future<Result<WorkoutDraft?>> loadDraft() => _inner.loadDraft();

  @override
  Future<Result<void>> saveDraft(WorkoutDraft? draft) =>
      _inner.saveDraft(draft);

  @override
  Future<Result<Level>> loadBestLevel() => _inner.loadBestLevel();

  @override
  Future<Result<void>> saveBestLevel(Level level) =>
      _inner.saveBestLevel(level);

  @override
  Future<Result<void>> clearHistory() => _inner.clearHistory();
}
