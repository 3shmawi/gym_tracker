import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_target.dart';
import 'package:gym_tracker/features/guide/presentation/guide_help_button.dart';
import 'package:gym_tracker/features/guide/presentation/guide_spotlight.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/usecases/plan_rules.dart';
import 'package:gym_tracker/features/workout/presentation/plan_editor_controller.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/plan_widgets.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// "Your plan": the days in order (boards 5.1, 5.2, 5.7a, 5.9). Data +
/// callbacks only; `PlanPage` wires it.
class PlanView extends StatelessWidget {
  const new({
    required this.state,
    required this.onRetry,
    required this.onRetrySave,
    required this.onOpenDay,
    required this.onAddDay,
    required this.onRenameDay,
    required this.onDeleteDay,
    required this.onMoveDay,
    this.onRefresh,
    this.onOpenHelp,
    this.helpDot = false,
    this.askLink,
    super.key,
  });

  final AsyncValue<PlanEditorState> state;

  /// Pull down to ask the gym for the plan again (members of a gym). Null:
  /// no pull-to-refresh.
  final Future<void> Function()? onRefresh;
  final VoidCallback onRetry;
  final VoidCallback onRetrySave;

  /// The help sheet (null: the `in_app_guide` flag is off, no "?" button).
  final VoidCallback? onOpenHelp;

  /// The "?" button shows the "new" dot.
  final bool helpDot;

  /// The "Not sure what to do? Ask" link for a question (null: none), put
  /// under the empty and error messages.
  final Widget? Function(String query, {required bool error})? askLink;
  final ValueChanged<String> onOpenDay;
  final ValueChanged<LocalizedName> onAddDay;
  final void Function(String dayId, LocalizedName name) onRenameDay;
  final ValueChanged<String> onDeleteDay;
  final void Function(int from, int to) onMoveDay;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AppScaffold(
      title: l10n.planTitle,
      padBottom: false,
      actions: [
        if (onOpenHelp != null)
          GuideHelpButton(
            key: const Key('plan_help_button'),
            onPressed: onOpenHelp!,
            dot: helpDot,
          ),
      ],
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
          help: askLink?.call(l10n.guideAskError, error: true),
        ),
        AsyncData(:final value)
            when value.plan.days.isEmpty &&
                !value.permissions.editStructure &&
                !value.permissions.buildOwnPlan =>
          AppRefreshable(
            onRefresh: onRefresh,
            fill: true,
            child: EmptyView(
              icon: Icons.hourglass_empty,
              message: l10n.planWaitingTitle,
              detail: l10n.planWaitingBody,
              help: askLink?.call(l10n.guideAskPlanWaiting, error: false),
            ),
          ),
        AsyncData(:final value) when value.plan.days.isEmpty => EmptyView(
          icon: Icons.fitness_center,
          message: l10n.planEmptyTitle,
          detail: l10n.planEmptyBody,
          action: AppPrimaryButton(
            key: const Key('plan_add_first_day'),
            label: l10n.planAddFirstDay,
            icon: Icons.add,
            onPressed: () => _addDay(context),
          ),
          help: askLink?.call(l10n.guideAskPlanEmpty, error: false),
        ),
        AsyncData(:final value) => _Days(
          editor: value,
          onOpenDay: onOpenDay,
          onAddDay: () => _addDay(context),
          onRenameDay: onRenameDay,
          onDeleteDay: onDeleteDay,
          onMoveDay: onMoveDay,
          onRefresh: onRefresh,
        ),
        AsyncError(:final error) => ErrorView(
          failure: error is AppFailure ? error : UnknownFailure(error),
          onRetry: onRetry,
          help: askLink?.call(l10n.guideAskError, error: true),
        ),
        _ => const LoadingView(),
      },
    );
  }

  void _addDay(BuildContext context) => unawaited(
    askName(
      context,
      title: context.l10n.planAddDay,
      confirmLabel: context.l10n.planAdd,
      onName: onAddDay,
    ),
  );
}

class _Days extends StatelessWidget {
  const new({
    required this.editor,
    required this.onOpenDay,
    required this.onAddDay,
    required this.onRenameDay,
    required this.onDeleteDay,
    required this.onMoveDay,
    required this.onRefresh,
  });

  final Future<void> Function()? onRefresh;
  final PlanEditorState editor;
  final ValueChanged<String> onOpenDay;
  final VoidCallback onAddDay;
  final void Function(String dayId, LocalizedName name) onRenameDay;
  final ValueChanged<String> onDeleteDay;
  final void Function(int from, int to) onMoveDay;

  Future<void> _more(BuildContext context, int i) async {
    final l10n = context.l10n;
    final lang = Localizations.localeOf(context).languageCode;
    final days = editor.plan.days;
    final day = days[i];
    final locked = day.id == editor.lockedDayId;
    final action = await showPlanActionsSheet(
      context,
      title: day.name.of(lang),
      subtitle: locked
          ? l10n.planInProgress
          : days.length == 1
          ? l10n.planLastDay
          : l10n.todayDayOf(i + 1, days.length),
      deleteLabel: l10n.planDeleteDay,
      actions: {
        PlanAction.rename: true,
        PlanAction.moveUp: i > 0,
        PlanAction.moveDown: i < days.length - 1,
        PlanAction.delete: !locked && days.length > 1,
      },
    );
    if (!context.mounted) return;
    switch (action) {
      case PlanAction.rename:
        await askName(
          context,
          title: l10n.planRenameDay,
          confirmLabel: l10n.planSave,
          initial: day.name,
          onName: (name) => onRenameDay(day.id, name),
        );
      case PlanAction.moveUp:
        onMoveDay(i, i - 1);
      case PlanAction.moveDown:
        onMoveDay(i, i + 1);
      case PlanAction.delete:
        final ok = await showPlanDeleteSheet(
          context,
          title: l10n.planDeleteDayTitle(day.name.of(lang)),
          body: l10n.planDeleteDayBody,
          confirmLabel: l10n.planDeleteDay,
        );
        if (ok) onDeleteDay(day.id);
      case PlanAction.superset || null:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final days = editor.plan.days;
    final structure = editor.permissions.editStructure;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: AppRefreshable(
            onRefresh: onRefresh,
            child: ListView(
              physics: AppRefreshable.physics,
              padding: EdgeInsetsDirectional.fromSTEB(
                AppDimens.md,
                AppDimens.md,
                AppDimens.md,
                // The add-day dock clears the home indicator itself.
                AppDimens.md + (structure ? 0 : context.bottomInset),
              ),
              children: [
                if (!structure) ...[
                  PlanManagedBanner(permissions: editor.permissions),
                  SizedBox(height: AppDimens.sm2),
                ],
                PlanSubtitle(l10n.planAutosave),
                SizedBox(height: AppDimens.xs),
                if (structure)
                  Text(
                    l10n.planHint,
                    style: AppTextStyles.caption.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                SizedBox(height: AppDimens.sm2),
                GuideTargetMarker(
                  target: GuideTarget.planDays,
                  child: PlanReorderableCard(
                    itemCount: days.length,
                    itemId: (i) => days[i].id,
                    onReorder: onMoveDay,
                    itemBuilder: (context, i) {
                      final day = days[i];
                      return PlanRow(
                        key: Key('plan_day_${day.id}'),
                        index: i,
                        name: day.name,
                        detail: l10n.todaySummary(
                          day.exercises.length,
                          day.totalSets,
                        ),
                        badge: day.id == editor.lockedDayId
                            ? AppBadge(
                                label: l10n.planInProgress,
                                tone: AppTone.down,
                              )
                            : day.id == editor.nextDayId
                            ? AppBadge(label: l10n.planNext, tone: AppTone.keep)
                            : null,
                        locked: !structure,
                        onTap: () => onOpenDay(day.id),
                        onMore: structure
                            ? () => unawaited(_more(context, i))
                            : null,
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        if (structure)
          SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                AppDimens.md,
                AppDimens.sm,
                AppDimens.md,
                AppDimens.md,
              ),
              child: AppSecondaryButton(
                key: const Key('plan_add_day'),
                label: l10n.planAddDay,
                icon: Icons.add,
                onPressed: days.length >= PlanLimits.maxDays ? null : onAddDay,
              ),
            ),
          ),
      ],
    );
  }
}
