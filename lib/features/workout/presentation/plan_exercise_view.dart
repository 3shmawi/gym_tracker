import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/cardio.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/usecases/edit_plan.dart';
import 'package:gym_tracker/features/workout/domain/usecases/plan_rules.dart';
import 'package:gym_tracker/features/workout/presentation/cardio_format.dart';
import 'package:gym_tracker/features/workout/presentation/plan_editor_controller.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/cardio_value_sheet.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/coach_card.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/plan_widgets.dart';
import 'package:gym_tracker/features/workout/presentation/workout_format.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// An exercise's names and targets (board 5.4). Every change is saved at
/// once. Data + callbacks only; `PlanExercisePage` wires it.
class PlanExerciseView extends StatelessWidget {
  const new({
    required this.state,
    required this.dayId,
    required this.exerciseId,
    required this.onRetry,
    required this.onRetrySave,
    required this.onBackToPlan,
    required this.onRename,
    required this.onSetTargets,
    required this.onSetSuperset,
    required this.onDelete,
    this.onOpenGuide,
    this.onSetRange,
    this.onSetCardio,
    this.isCoachSpace = true,
    super.key,
  });

  final AsyncValue<PlanEditorState> state;

  /// "Your coach" (a coach's space) or "your captain" (a gym).
  final bool isCoachSpace;
  final String dayId;
  final String exerciseId;
  final VoidCallback onRetry;
  final VoidCallback onRetrySave;
  final VoidCallback onBackToPlan;
  final ValueChanged<LocalizedName> onRename;
  final void Function({
    int? sets,
    int? reps,
    int? restSeconds,
    double? weightStep,
    ExerciseUnit? unit,
  })
  onSetTargets;
  final ValueChanged<bool> onSetSuperset;

  /// The rep range's top; null turns the range off.
  final ValueChanged<int?>? onSetRange;

  /// A cardio exercise's new target.
  final ValueChanged<CardioTarget>? onSetCardio;

  /// Called after the member confirmed.
  final VoidCallback onDelete;

  /// Opens the guide for this exercise; null when it isn't in the library
  /// and the gym has no steps, pictures or video for it (a custom exercise).
  final VoidCallback? onOpenGuide;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AppScaffold(
      title: l10n.planExerciseTitle,
      padBottom: false,
      body: switch (state) {
        AsyncData(value: PlanEditorState(saveFailure: final _?)) => EmptyView(
          icon: Icons.error_outline,
          message: l10n.planSaveFailed,
          detail: l10n.planSaveFailedBody,
          action: AppPrimaryButton(
            key: const Key('plan_retry_save'),
            label: l10n.retry,
            onPressed: onRetrySave,
          ),
        ),
        AsyncData(:final value) => _content(context, value),
        AsyncError(:final error) => ErrorView(
          failure: error is AppFailure ? error : UnknownFailure(error),
          onRetry: onRetry,
        ),
        _ => const LoadingView(),
      },
    );
  }

  Widget _content(BuildContext context, PlanEditorState editor) {
    final l10n = context.l10n;
    final day = editor.plan.dayById(dayId);
    final index = day?.exercises.indexWhere((e) => e.id == exerciseId) ?? -1;
    if (day == null || index < 0) {
      return EmptyView(
        icon: Icons.search_off,
        message: l10n.progressNotInPlan,
        action: AppSecondaryButton(
          label: l10n.planBackToPlan,
          onPressed: onBackToPlan,
        ),
      );
    }
    return _Editor(
      view: this,
      day: day,
      index: index,
      permissions: editor.permissions,
    );
  }
}

class _Editor extends StatelessWidget {
  const new({
    required this.view,
    required this.day,
    required this.index,
    required this.permissions,
  });

  final PlanExerciseView view;
  final WorkoutDay day;
  final int index;
  final PlanPermissions permissions;

  Exercise get e => day.exercises[index];

  Future<void> _delete(BuildContext context) async {
    final l10n = context.l10n;
    final lang = Localizations.localeOf(context).languageCode;
    final ok = await showPlanDeleteSheet(
      context,
      title: l10n.planDeleteExerciseTitle(e.name.of(lang)),
      body: l10n.planDeleteExerciseBody,
      confirmLabel: l10n.planDeleteExercise,
    );
    if (ok) view.onDelete();
  }

  /// A unit change drops the coach's target weight: ask first.
  Future<void> _setUnit(BuildContext context, ExerciseUnit unit) async {
    if (e.targetWeight != null &&
        !await confirmCoachUnitChange(
          context,
          isCoachSpace: view.isCoachSpace,
        )) {
      return;
    }
    view.onSetTargets(unit: unit);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final lang = Localizations.localeOf(context).languageCode;
    final hasNext = index < day.exercises.length - 1;
    // Targets and structure are separate rights in a gym.
    final edit = permissions.editTargets;
    final structure = permissions.editStructure;
    final steps = {...PlanLimits.weightSteps, e.weightStep}.toList()..sort();
    const restStep = PlanLimits.restStep;

    return ListView(
      padding: EdgeInsetsDirectional.fromSTEB(
        AppDimens.md,
        AppDimens.md,
        AppDimens.md,
        AppDimens.md + context.bottomInset,
      ),
      children: [
        PlanSubtitle(
          l10n.planExerciseOf(
            day.name.of(lang),
            index + 1,
            day.exercises.length,
          ),
        ),
        SizedBox(height: AppDimens.sm),
        if (!permissions.editStructure) ...[
          PlanManagedBanner(permissions: permissions),
          SizedBox(height: AppDimens.sm),
        ],
        AppCard(
          child: Row(
            spacing: AppDimens.sm,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        e.name.of(lang),
                        style: AppTextStyles.headline.copyWith(
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                    Text(
                      e.name.other(lang),
                      style: AppTextStyles.caption.copyWith(
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (structure)
                AppIconButton(
                  key: const Key('plan_rename_exercise'),
                  tooltip: l10n.planRename,
                  icon: Icons.edit_outlined,
                  onPressed: () => unawaited(
                    askName(
                      context,
                      title: l10n.planRename,
                      confirmLabel: l10n.planSave,
                      initial: e.name,
                      onName: view.onRename,
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (view.onOpenGuide != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              key: const Key('plan_exercise_guide'),
              onPressed: view.onOpenGuide,
              icon: Icon(Icons.menu_book_outlined, size: AppDimens.iconMd),
              label: Text(l10n.exerciseHowToLink),
              style: TextButton.styleFrom(
                minimumSize: const Size(
                  AppDimens.minTouchTarget,
                  AppDimens.minTouchTarget,
                ),
                textStyle: AppTextStyles.label,
              ),
            ),
          ),
        if (e.coachNote != null ||
            e.targetWeight != null ||
            e.targetRir != null) ...[
          SizedBox(height: AppDimens.sm),
          CoachCard(
            key: const Key('coach_card'),
            note: e.coachNote,
            targetWeight: e.targetWeight,
            targetRir: e.targetRir,
            unit: e.unit,
            isCoachSpace: view.isCoachSpace,
          ),
        ],
        _Section(l10n.planTargets),
        AppCard(
          child: Column(
            children: [
              _TargetRow(
                key: const Key('plan_target_sets'),
                label: e.isCardio ? l10n.cardioRounds : l10n.planSets,
                hint: WorkoutFormat.ltr(
                  l10n.planRange(PlanLimits.minSets, PlanLimits.maxSets),
                ),
                value: '${e.targetSets}',
                unit: '',
                decrementLabel: e.isCardio
                    ? l10n.cardioRoundsLess
                    : l10n.planSetsLess,
                incrementLabel: e.isCardio
                    ? l10n.cardioRoundsMore
                    : l10n.planSetsMore,
                onDecrement: edit && e.targetSets > PlanLimits.minSets
                    ? () => view.onSetTargets(sets: e.targetSets - 1)
                    : null,
                onIncrement: edit && e.targetSets < PlanLimits.maxSets
                    ? () => view.onSetTargets(sets: e.targetSets + 1)
                    : null,
              ),
              Divider(height: 1, color: palette.fillSubtle),
              if (e.isCardio)
                _CardioTargetRows(
                  exercise: e,
                  onChanged: edit ? view.onSetCardio : null,
                )
              else ...[
                _TargetRow(
                  key: const Key('plan_target_reps'),
                  label: e.hasRange ? l10n.planRepsFrom : l10n.planReps,
                  hint: l10n.planRepsHint,
                  value: '${e.targetReps}',
                  unit: '',
                  decrementLabel: l10n.planRepsLess,
                  incrementLabel: l10n.planRepsMore,
                  onDecrement: edit && e.targetReps > PlanLimits.minReps
                      ? () => view.onSetTargets(reps: e.targetReps - 1)
                      : null,
                  onIncrement: edit && e.targetReps < PlanLimits.maxReps
                      ? () => view.onSetTargets(reps: e.targetReps + 1)
                      : null,
                ),
                if (e.repsTop case final top?) ...[
                  Divider(height: 1, color: palette.fillSubtle),
                  _TargetRow(
                    key: const Key('plan_target_top'),
                    label: l10n.planRepsUpTo,
                    hint: l10n.planRepsHint,
                    value: '$top',
                    unit: '',
                    decrementLabel: l10n.planRepsUpToLess,
                    incrementLabel: l10n.planRepsUpToMore,
                    onDecrement: edit && top > e.targetReps
                        ? () => view.onSetRange?.call(top - 1)
                        : null,
                    onIncrement: edit && top < PlanLimits.maxReps
                        ? () => view.onSetRange?.call(top + 1)
                        : null,
                  ),
                ],
                Divider(height: 1, color: palette.fillSubtle),
                AppSwitchRow(
                  key: const Key('plan_rep_range_switch'),
                  label: l10n.planRepRange,
                  detail: l10n.planRepRangeHelp,
                  value: e.hasRange,
                  onChanged: edit && view.onSetRange != null
                      ? (on) => view.onSetRange!(
                          on
                              ? math.min(
                                  e.targetReps + EditPlan.defaultRangeWidth,
                                  PlanLimits.maxReps,
                                )
                              : null,
                        )
                      : null,
                ),
              ],
              Divider(height: 1, color: palette.fillSubtle),
              _TargetRow(
                key: const Key('plan_target_rest'),
                label: l10n.planRest,
                hint: e.supersetWithNext
                    ? l10n.planRestAfterPair
                    : l10n.planRestHint(restStep),
                value: '${e.restSeconds}',
                unit: l10n.planSecondsUnit,
                decrementLabel: l10n.planRestLess(restStep),
                incrementLabel: l10n.planRestMore(restStep),
                // The first of a superset pair has no rest of its own.
                onDecrement:
                    edit &&
                        !e.supersetWithNext &&
                        e.restSeconds > PlanLimits.minRest
                    ? () => view.onSetTargets(
                        restSeconds: _down(e.restSeconds, restStep),
                      )
                    : null,
                onIncrement:
                    edit &&
                        !e.supersetWithNext &&
                        e.restSeconds < PlanLimits.maxRest
                    ? () => view.onSetTargets(
                        restSeconds: _up(e.restSeconds, restStep),
                      )
                    : null,
              ),
            ],
          ),
        ),
        if (e.unit == ExerciseUnit.kg) ...[
          _Section(l10n.planWeightStep, hint: l10n.planWeightStepHint),
          Semantics(
            label: l10n.planWeightStep,
            child: Wrap(
              spacing: AppDimens.sm,
              runSpacing: AppDimens.sm,
              children: [
                for (final step in steps)
                  AppChoiceChip(
                    key: Key('plan_step_$step'),
                    label: WorkoutFormat.weight(step),
                    semanticLabel: l10n.planWeightStepChoice(
                      WorkoutFormat.weight(step),
                    ),
                    selected: step == e.weightStep,
                    onTap: () {
                      if (edit && step != e.weightStep) {
                        view.onSetTargets(weightStep: step);
                      }
                    },
                  ),
              ],
            ),
          ),
        ],
        SizedBox(height: AppDimens.md),
        AppCard(
          child: AppSwitchRow(
            key: const Key('plan_superset_switch'),
            label: l10n.planSuperset,
            detail: hasNext
                ? l10n.planSupersetDetail(
                    day.exercises[index + 1].name.of(lang),
                  )
                : l10n.planSupersetLast,
            value: e.supersetWithNext,
            onChanged: structure && hasNext ? view.onSetSuperset : null,
          ),
        ),
        // An exercise never changes between cardio and weights.
        if (!e.isCardio) ...[
          _Section(l10n.planUnitTitle, hint: l10n.planUnitHint),
          Semantics(
            label: l10n.planUnitTitle,
            child: Wrap(
              spacing: AppDimens.sm,
              runSpacing: AppDimens.sm,
              children: [
                for (final unit in ExerciseUnit.values)
                  if (unit != ExerciseUnit.cardio)
                    AppChoiceChip(
                      key: Key('plan_unit_${unit.name}'),
                      label: switch (unit) {
                        ExerciseUnit.kg => l10n.planUnitKg,
                        ExerciseUnit.plate => l10n.planUnitPlate,
                        ExerciseUnit.reps => l10n.planUnitReps,
                        ExerciseUnit.seconds ||
                        ExerciseUnit.cardio => l10n.planUnitSeconds,
                      },
                      selected: unit == e.unit,
                      onTap: () {
                        if (edit && unit != e.unit) {
                          unawaited(_setUnit(context, unit));
                        }
                      },
                    ),
              ],
            ),
          ),
        ],
        if (structure) ...[
          SizedBox(height: AppDimens.sm),
          Center(
            child: TextButton.icon(
              key: const Key('plan_delete_exercise'),
              onPressed: () => unawaited(_delete(context)),
              icon: Icon(Icons.delete_outline, color: palette.error),
              label: Text(
                l10n.planDeleteExercise,
                style: AppTextStyles.label.copyWith(color: palette.error),
              ),
              style: TextButton.styleFrom(
                minimumSize: const Size(
                  AppDimens.minTouchTarget,
                  AppDimens.minTouchTarget,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// Rest moves on the 15 s grid (an odd value like 100 snaps first).
  static int _up(int value, int step) => ((value ~/ step) + 1) * step;
  static int _down(int value, int step) =>
      value % step == 0 ? value - step : (value ~/ step) * step;
}

/// Time and Distance of a cardio target: a switch each (the last one on
/// stays on), the value under it, and km / m for the distance.
class _CardioTargetRows extends StatelessWidget {
  const new({required this.exercise, required this.onChanged});

  final Exercise exercise;

  /// Null: the member may not change targets.
  final ValueChanged<CardioTarget>? onChanged;

  void _set({required int? secs, required int? meters, bool? inMeters}) =>
      onChanged?.call(
        CardioTarget(
          secs: secs,
          meters: meters,
          inMeters: inMeters ?? exercise.inMeters,
        ),
      );

  Future<void> _typeTime(BuildContext context) async {
    final secs = await showCardioTimeSheet(context, secs: exercise.targetSecs);
    if (secs != null) _set(secs: secs, meters: exercise.targetMeters);
  }

  Future<void> _typeDistance(BuildContext context) async {
    final meters = await showCardioDistanceSheet(
      context,
      meters: exercise.targetMeters,
      inMeters: exercise.inMeters,
    );
    if (meters != null) _set(secs: exercise.targetSecs, meters: meters);
  }

  /// km keeps the distance rounded to 10 m (at least 10 m).
  void _unit({required bool inMeters}) {
    if (inMeters == exercise.inMeters) return;
    var meters = exercise.targetMeters;
    if (!inMeters && meters != null) {
      meters = (meters / 10).round() * 10;
      if (meters < 10) meters = 10;
    }
    _set(secs: exercise.targetSecs, meters: meters, inMeters: inMeters);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final secs = exercise.targetSecs;
    final meters = exercise.targetMeters;
    final enabled = onChanged != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSwitchRow(
          key: const Key('plan_cardio_time_switch'),
          label: l10n.cardioTime,
          value: secs != null,
          onChanged: enabled && (secs == null || meters != null)
              ? (on) => _set(
                  secs: on ? PlanLimits.newCardioSecs : null,
                  meters: meters,
                )
              : null,
        ),
        if (secs != null)
          _ValueRow(
            key: const Key('plan_cardio_time_value'),
            label: l10n.cardioTime,
            value: CardioFormat.targetTime(l10n, secs),
            spoken: CardioFormat.spoken(
              l10n,
              secs: secs,
              meters: null,
              inMeters: false,
            ),
            onTap: enabled ? () => unawaited(_typeTime(context)) : null,
          ),
        Divider(height: 1, color: palette.fillSubtle),
        AppSwitchRow(
          key: const Key('plan_cardio_distance_switch'),
          label: l10n.cardioDistance,
          value: meters != null,
          onChanged: enabled && (meters == null || secs != null)
              ? (on) => _set(
                  secs: secs,
                  meters: !on
                      ? null
                      : exercise.inMeters
                      ? PlanLimits.newRowMeters
                      : PlanLimits.newCardioMeters,
                )
              : null,
        ),
        if (meters != null) ...[
          _ValueRow(
            key: const Key('plan_cardio_distance_value'),
            label: l10n.cardioDistance,
            value: CardioFormat.distance(
              l10n,
              meters,
              inMeters: exercise.inMeters,
            ),
            spoken: CardioFormat.spoken(
              l10n,
              secs: null,
              meters: meters,
              inMeters: exercise.inMeters,
            ),
            onTap: enabled ? () => unawaited(_typeDistance(context)) : null,
          ),
          Wrap(
            spacing: AppDimens.sm,
            runSpacing: AppDimens.sm,
            children: [
              AppChoiceChip(
                key: const Key('plan_cardio_km'),
                label: l10n.cardioUnitKm,
                selected: !exercise.inMeters,
                onTap: () {
                  if (enabled) _unit(inMeters: false);
                },
              ),
              AppChoiceChip(
                key: const Key('plan_cardio_m'),
                label: l10n.cardioUnitM,
                selected: exercise.inMeters,
                onTap: () {
                  if (enabled) _unit(inMeters: true);
                },
              ),
            ],
          ),
          SizedBox(height: AppDimens.sm),
        ],
      ],
    );
  }
}

/// A target value under its switch; tap to type another.
class _ValueRow extends StatelessWidget {
  const new({
    required this.label,
    required this.value,
    required this.spoken,
    required this.onTap,
    super.key,
  });

  final String label;
  final String value;
  final String spoken;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: '$label, $spoken',
      excludeSemantics: true,
      onTap: onTap,
      child: Padding(
        padding: EdgeInsetsDirectional.only(bottom: AppDimens.sm),
        child: Material(
          color: palette.fillSubtle,
          borderRadius: BorderRadius.circular(AppDimens.radiusMd),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(AppDimens.radiusMd),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: AppDimens.minTouchTarget,
              ),
              child: Padding(
                padding: EdgeInsetsDirectional.symmetric(
                  horizontal: AppDimens.md,
                  vertical: AppDimens.sm,
                ),
                child: Row(
                  spacing: AppDimens.sm,
                  children: [
                    Expanded(
                      child: Text(
                        value,
                        style: AppTextStyles.title.copyWith(
                          color: onTap == null
                              ? palette.textSecondary
                              : palette.textPrimary,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.edit_outlined,
                      size: AppDimens.iconMd,
                      color: palette.textSecondary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const new(this.title, {this.hint});

  final String title;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        AppDimens.xs,
        AppDimens.lg,
        AppDimens.xs,
        AppDimens.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: AppTextStyles.label.copyWith(color: palette.textSecondary),
            ),
          ),
          if (hint != null)
            Text(
              hint!,
              style: AppTextStyles.caption.copyWith(
                color: palette.textSecondary,
              ),
            ),
        ],
      ),
    );
  }
}

/// Label and hint at the start, an [AppStepper] at the end. On a narrow
/// screen (or large text) the stepper goes under the label.
class _TargetRow extends StatelessWidget {
  const new({
    required this.label,
    required this.hint,
    required this.value,
    required this.unit,
    required this.decrementLabel,
    required this.incrementLabel,
    required this.onDecrement,
    required this.onIncrement,
    super.key,
  });

  final String label;
  final String hint;
  final String value;
  final String unit;
  final String decrementLabel;
  final String incrementLabel;
  final VoidCallback? onDecrement;
  final VoidCallback? onIncrement;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: AppTextStyles.body.copyWith(
            fontWeight: FontWeight.w700,
            color: palette.textPrimary,
          ),
        ),
        Text(
          hint,
          style: AppTextStyles.caption.copyWith(color: palette.textSecondary),
        ),
      ],
    );
    final stepperWidth = AppDimens.scaled(200);
    final stepper = AppStepper(
      value: value,
      unit: unit,
      decrementLabel: decrementLabel,
      incrementLabel: incrementLabel,
      onDecrement: onDecrement,
      onIncrement: onIncrement,
    );
    return Padding(
      padding: EdgeInsetsDirectional.symmetric(vertical: AppDimens.sm),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final narrow =
              constraints.maxWidth < stepperWidth + AppDimens.scaled(96) ||
              MediaQuery.textScalerOf(context).scale(1) > 1.2;
          if (narrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: AppDimens.sm,
              children: [text, stepper],
            );
          }
          return Row(
            spacing: AppDimens.sm2,
            children: [
              Expanded(child: text),
              SizedBox(width: stepperWidth, child: stepper),
            ],
          );
        },
      ),
    );
  }
}
