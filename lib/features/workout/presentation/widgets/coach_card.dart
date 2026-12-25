import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/presentation/workout_format.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:intl/intl.dart' show Bidi;

/// What the coach (or a gym's captain) wrote on an exercise: the target
/// weight, the reps to leave and the note, read-only. Its own label and icon
/// set it apart from the member's own notes. Nothing when all are null.
class CoachCard extends StatelessWidget {
  const new({
    required this.note,
    required this.targetWeight,
    required this.targetRir,
    required this.unit,
    required this.isCoachSpace,
    this.nested = false,
    super.key,
  });

  final String? note;
  final double? targetWeight;

  /// Reps to leave at the end of each set; 5 means 5 or more.
  final int? targetRir;
  final ExerciseUnit unit;

  /// A coach's space ("your coach"); false: a gym ("your captain").
  final bool isCoachSpace;

  /// Inside another card (the workout's current exercise): no card of its own.
  final bool nested;

  @override
  Widget build(BuildContext context) {
    if (note == null && targetWeight == null && targetRir == null) {
      return const SizedBox.shrink();
    }
    final content = _Content(this);
    return nested ? content : AppCard(child: content);
  }
}

class _Content extends StatelessWidget {
  const new(this.card);

  final CoachCard card;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final note = card.note;
    final weight = card.targetWeight;
    final amount = weight == null
        ? null
        : card.unit == ExerciseUnit.plate
        ? l10n.weightPlate(WorkoutFormat.weight(weight))
        : l10n.weightKg(WorkoutFormat.weight(weight));
    final rir = card.targetRir;
    final left = rir == null ? null : effortShort(l10n, rir);
    final target = amount != null && left != null
        ? l10n.effortJoin(amount, left)
        : amount ?? left;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppDimens.xs,
      children: [
        Row(
          spacing: AppDimens.xs,
          children: [
            ExcludeSemantics(
              child: Icon(
                AdaptiveIcons.coach(context),
                // Grows with the system text size, like its label.
                size: MediaQuery.textScalerOf(context).scale(16),
                color: palette.textSecondary,
              ),
            ),
            Flexible(
              child: Semantics(
                header: true,
                child: Text(
                  card.isCoachSpace
                      ? l10n.coachCardTitle
                      : l10n.captainCardTitle,
                  style: AppTextStyles.label.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
              ),
            ),
          ],
        ),
        if (target != null)
          Text(
            l10n.coachTarget(target),
            style: AppTextStyles.body.copyWith(
              color: palette.textPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
        if (note != null)
          Semantics(
            container: true,
            label: card.isCoachSpace
                ? l10n.coachNoteLabel(note)
                : l10n.captainNoteLabel(note),
            excludeSemantics: true,
            child: Text(
              note,
              // The note's own first strong letter decides, not the app's
              // language; with none (digits only) the screen's direction.
              textDirection: Bidi.startsWithRtl(note)
                  ? TextDirection.rtl
                  : Bidi.startsWithLtr(note)
                  ? TextDirection.ltr
                  : null,
              style: AppTextStyles.body.copyWith(color: palette.textPrimary),
            ),
          ),
      ],
    );
  }
}

/// Asks before a unit change that removes the coach's target weight. True:
/// change it.
Future<bool> confirmCoachUnitChange(
  BuildContext context, {
  required bool isCoachSpace,
}) async {
  final l10n = context.l10n;
  final go = await showAppSheet<bool>(
    context: context,
    builder: (sheet) => Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        AppDimens.md,
        0,
        AppDimens.md,
        AppDimens.lg,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppDimens.sm2,
          children: [
            Semantics(
              header: true,
              child: Text(
                l10n.coachUnitChangeTitle,
                style: AppTextStyles.title.copyWith(
                  color: sheet.palette.textPrimary,
                ),
              ),
            ),
            Text(
              isCoachSpace
                  ? l10n.coachUnitChangeBody
                  : l10n.captainUnitChangeBody,
              style: AppTextStyles.body.copyWith(
                color: sheet.palette.textSecondary,
              ),
            ),
            AppPrimaryButton(
              key: const Key('coach_unit_confirm'),
              label: l10n.coachUnitChangeConfirm,
              onPressed: () => Navigator.of(sheet).pop(true),
            ),
            AppSecondaryButton(
              key: const Key('coach_unit_cancel'),
              label: l10n.planCancel,
              onPressed: () => Navigator.of(sheet).pop(false),
            ),
          ],
        ),
      ),
    ),
  );
  return go ?? false;
}
