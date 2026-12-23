import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/notes/presentation/widgets/note_widgets.dart';
import 'package:gym_tracker/features/workout/domain/entities/next_workout.dart';
import 'package:gym_tracker/features/workout/presentation/cardio_format.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:intl/intl.dart';

/// "Done today" on home: the workouts finished today and their exercises.
/// With notes on, an exercise opens its notes sheet; otherwise its history.
class DoneTodayCard extends StatelessWidget {
  const new({
    required this.sessions,
    required this.latestNotes,
    required this.onOpenExercise,
    this.onNoteExercise,
    super.key,
  });

  final List<DoneToday> sessions;

  /// Each exercise's newest note (by id).
  final Map<String, String> latestNotes;

  /// Null: notes are off, a row opens the exercise's history.
  final void Function({
    required String exerciseId,
    required String dayId,
    required String name,
  })?
  onNoteExercise;
  final ValueChanged<String>? onOpenExercise;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final lang = Localizations.localeOf(context).languageCode;
    final notesOn = onNoteExercise != null;
    String time(DateTime t) => (DateFormat.jm(
      l10n.localeName,
    )..useNativeDigits = false).format(t.toLocal());

    return AppCard(
      key: const Key('done_today'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsetsDirectional.symmetric(vertical: AppDimens.sm),
            child: Row(
              spacing: AppDimens.sm,
              children: [
                Icon(AdaptiveIcons.check(context), color: palette.trendUp),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      l10n.todayDoneTitle,
                      style: AppTextStyles.title.copyWith(
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          for (final session in sessions) ...[
            Padding(
              padding: EdgeInsetsDirectional.only(bottom: AppDimens.sm),
              child: Text(
                session.dayName == null
                    ? time(session.finishedAt)
                    : l10n.todayDoneSession(
                        session.dayName!.of(lang),
                        time(session.finishedAt),
                      ),
                style: AppTextStyles.caption.copyWith(
                  color: palette.textSecondary,
                ),
              ),
            ),
            for (final done in session.exercises) ...[
              Divider(height: 1, color: palette.fillSubtle),
              _Row(
                done: done,
                note: latestNotes[done.exercise.id],
                notesOn: notesOn,
                onTap: notesOn
                    ? () => onNoteExercise!(
                        exerciseId: done.exercise.id,
                        dayId: session.dayId,
                        name: done.exercise.name.of(lang),
                      )
                    : onOpenExercise == null
                    ? null
                    : () => onOpenExercise!(done.exercise.id),
              ),
            ],
          ],
          if (notesOn)
            Padding(
              padding: EdgeInsetsDirectional.only(
                top: AppDimens.sm,
                bottom: AppDimens.xs,
              ),
              child: Text(
                l10n.todayDoneNoteHint,
                style: AppTextStyles.caption.copyWith(
                  color: palette.textSecondary,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const new({
    required this.done,
    required this.note,
    required this.notesOn,
    required this.onTap,
  });

  final DoneExercise done;
  final String? note;
  final bool notesOn;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final lang = Localizations.localeOf(context).languageCode;
    final exercise = done.exercise;
    final name = exercise.name.of(lang);
    final sets = setsText(l10n, exercise, done.sets);
    final spoken = spokenSets(l10n, exercise, done.sets);
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: AppDimens.minTouchTarget),
      child: Padding(
        padding: EdgeInsetsDirectional.symmetric(vertical: AppDimens.sm),
        child: Row(
          spacing: AppDimens.sm2,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    name,
                    style: AppTextStyles.body.copyWith(
                      fontWeight: FontWeight.w700,
                      height: 1.3,
                      color: palette.textPrimary,
                    ),
                  ),
                  Text(
                    sets,
                    style: AppTextStyles.caption.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                  if (note != null)
                    NoteLine(
                      key: Key('done_today_note_${exercise.id}'),
                      text: note!,
                    ),
                ],
              ),
            ),
            if (notesOn)
              Icon(AdaptiveIcons.note(context), color: palette.textSecondary),
          ],
        ),
      ),
    );
    return Semantics(
      button: onTap != null,
      label: notesOn
          ? l10n.todayDoneRowLabel(name, spoken ?? sets)
          : '$name, ${spoken ?? sets}',
      excludeSemantics: true,
      child: InkWell(
        key: Key('done_today_${exercise.id}'),
        onTap: onTap,
        child: row,
      ),
    );
  }
}
