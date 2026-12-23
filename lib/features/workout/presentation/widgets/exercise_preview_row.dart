import 'package:flutter/material.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/library/presentation/widgets/exercise_thumb.dart';
import 'package:gym_tracker/features/notes/presentation/widgets/note_widgets.dart';
import 'package:gym_tracker/features/workout/domain/entities/next_workout.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/presentation/cardio_format.dart';
import 'package:gym_tracker/features/workout/presentation/workout_format.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// One exercise on the next-workout list: its picture with the number,
/// name (both languages),
/// target and last time; the suggested weight and its trend at the end.
class ExercisePreviewRow extends StatelessWidget {
  const new({
    required this.number,
    required this.preview,
    this.onTap,
    this.cover,
    this.note,
    this.isCoachSpace = true,
    super.key,
  });

  /// The exercise's newest note, as one line ("Seat on 4").
  final String? note;

  /// The gym's picture of the exercise; null: the bundled drawing.
  final ImageProvider? cover;

  final int number;
  final ExercisePreview preview;

  /// Names the badge on a coach's target: "Coach's" or "Captain's weight".
  final bool isCoachSpace;

  /// Opens the exercise's history; null: not tappable.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final lang = Localizations.localeOf(context).languageCode;
    final exercise = preview.exercise;
    final suggestion = preview.suggestion;
    final meta = [
      targetText(l10n, exercise),
      if (preview.lastSets.isNotEmpty)
        l10n.exerciseLast(setsText(l10n, exercise, preview.lastSets)),
    ].join(' · ');
    final spokenMeta = exercise.isCardio
        ? [
            spokenTarget(l10n, exercise)!,
            if (preview.lastSets.isNotEmpty)
              l10n.exerciseLast(spokenSets(l10n, exercise, preview.lastSets)!),
          ].join(', ')
        : null;

    final row = MergeSemantics(
      child: Padding(
        padding: EdgeInsetsDirectional.symmetric(vertical: AppDimens.sm2),
        child: Row(
          spacing: AppDimens.sm2,
          children: [
            NumberedExerciseThumb(
              number: number,
              exerciseId: exercise.id,
              cover: cover,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    exercise.name.of(lang),
                    style: AppTextStyles.body.copyWith(
                      fontWeight: FontWeight.w700,
                      height: 1.3,
                      color: palette.textPrimary,
                    ),
                  ),
                  Text(
                    exercise.name.other(lang),
                    style: AppTextStyles.caption.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                  Text(
                    meta,
                    semanticsLabel: spokenMeta,
                    style: AppTextStyles.caption.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                  if (note != null)
                    NoteLine(
                      key: Key('home_note_line_${exercise.id}'),
                      text: note!,
                    ),
                  if (exercise.supersetWithNext)
                    Row(
                      spacing: AppDimens.xs,
                      children: [
                        Icon(
                          Icons.swap_vert,
                          // Grows with the system text size, like its label.
                          size: MediaQuery.textScalerOf(context).scale(16),
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        Flexible(
                          child: Text(
                            l10n.exerciseSuperset,
                            style: AppTextStyles.caption.copyWith(
                              color: Theme.of(context).colorScheme.primary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: AppDimens.xs,
              children: [
                if (suggestion.weight != null && exercise.unit.hasWeight)
                  Text(
                    exercise.unit == ExerciseUnit.plate
                        ? l10n.weightPlate(
                            WorkoutFormat.weight(suggestion.weight!),
                          )
                        : l10n.weightKg(
                            WorkoutFormat.weight(suggestion.weight!),
                          ),
                    style: AppTextStyles.numM.copyWith(
                      color: palette.textPrimary,
                    ),
                  ),
                // "Captain's weight" is longer than a trend word: it wraps
                // instead of squeezing the name off a small screen.
                if (suggestion.trend != Trend.none)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: suggestion.trend == Trend.coach
                          ? AppDimens.scaled(128)
                          : double.infinity,
                    ),
                    child: AppBadge(
                      label: switch (suggestion.trend) {
                        Trend.up => l10n.trendUp,
                        Trend.keep => l10n.trendKeep,
                        Trend.down => l10n.trendDown,
                        Trend.firstTime => l10n.trendFirstTime,
                        Trend.coach =>
                          isCoachSpace
                              ? l10n.trendCoachWeight
                              : l10n.trendCaptainWeight,
                        Trend.none => '',
                      },
                      tone: switch (suggestion.trend) {
                        Trend.up => AppTone.up,
                        Trend.keep => AppTone.keep,
                        Trend.down => AppTone.down,
                        Trend.firstTime => AppTone.fresh,
                        Trend.coach || Trend.none => AppTone.neutral,
                      },
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
    if (onTap == null) return row;
    return Semantics(
      button: true,
      hint: l10n.progressOpenHint,
      child: InkWell(
        key: Key('exercise_row_${exercise.id}'),
        onTap: onTap,
        child: row,
      ),
    );
  }
}
