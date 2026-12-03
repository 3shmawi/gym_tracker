import 'package:flutter/material.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/workout/domain/entities/level.dart';
import 'package:gym_tracker/features/workout/domain/usecases/get_level.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// The member's level on the home screen: the level figure, its name, the
/// weeks in a row and what the next level needs.
class LevelCard extends StatelessWidget {
  const new({required this.progress, super.key});

  final LevelProgress progress;

  static LevelFigure figureFor(Level level) => switch (level) {
    Level.beginner => LevelFigure.beginner,
    Level.intermediate => LevelFigure.intermediate,
    Level.pro => LevelFigure.pro,
  };

  static String nameOf(AppLocalizations l10n, Level level) => switch (level) {
    Level.beginner => l10n.levelBeginner,
    Level.intermediate => l10n.levelIntermediate,
    Level.pro => l10n.levelPro,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final next = progress.next;
    final weeksToNext = progress.weeksToNext;
    final secondary = AppTextStyles.caption.copyWith(
      color: palette.textSecondary,
    );
    return AppCard(
      key: const Key('level_card'),
      child: Row(
        spacing: AppDimens.md,
        children: [
          AzmLevelFigure(
            figure: figureFor(progress.level),
            width: AppDimens.levelFigure,
            brightness: Theme.of(context).brightness,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppDimens.xs,
              children: [
                Text(
                  '${l10n.levelTitle} · ${nameOf(l10n, progress.level)}',
                  style: AppTextStyles.label.copyWith(
                    color: palette.textPrimary,
                  ),
                ),
                Text(
                  [
                    l10n.levelStreak(progress.streakWeeks),
                    if (next == null || weeksToNext == null)
                      l10n.levelTop
                    else
                      l10n.levelNext(weeksToNext, nameOf(l10n, next)),
                    if (progress.comeback) l10n.levelComeback,
                    if (progress.streakWeeks == 0)
                      l10n.levelWeekRule(const GetLevel().workoutsPerWeek),
                  ].join(' · '),
                  style: secondary,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The home bar's title: the level figure, the screen's title and, under it,
/// "Level · Beginner". The details (weeks in a row, what the next level
/// needs) are one tap away in a sheet ([showLevelSheet]): the level is in
/// view every time the app opens instead of at the bottom of the list.
class LevelBarTitle extends StatelessWidget {
  const new({required this.title, required this.progress, super.key});

  final String title;
  final LevelProgress progress;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final level =
        '${l10n.levelTitle} · ${LevelCard.nameOf(l10n, progress.level)}';
    return Semantics(
      button: true,
      header: true,
      label: '$title, $level',
      hint: l10n.levelDetailsHint,
      excludeSemantics: true,
      child: InkWell(
        key: const Key('home_level_title'),
        borderRadius: BorderRadius.circular(AppDimens.radiusMd),
        onTap: () => showLevelSheet(context, progress),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: AppDimens.minTouchTarget,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: AppDimens.sm,
            children: [
              AzmLevelFigure(
                figure: LevelCard.figureFor(progress.level),
                width: AppDimens.scaled(28),
                brightness: Theme.of(context).brightness,
              ),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: AppTextStyles.title.copyWith(
                        color: palette.textPrimary,
                        fontWeight: FontWeight.w700,
                        height: 1.2,
                      ),
                    ),
                    Text(
                      level,
                      key: const Key('home_level_subtitle'),
                      style: AppTextStyles.caption.copyWith(
                        color: palette.textSecondary,
                        height: 1.2,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The level's details: the card that used to sit at the bottom of home.
Future<void> showLevelSheet(BuildContext context, LevelProgress progress) =>
    showAppSheet<void>(
      context: context,
      builder: (sheet) => SingleChildScrollView(
        padding: EdgeInsetsDirectional.fromSTEB(
          AppDimens.md,
          0,
          AppDimens.md,
          AppDimens.lg,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: AppDimens.sm2,
          children: [
            Semantics(
              header: true,
              child: Text(
                sheet.l10n.levelTitle,
                style: AppTextStyles.title.copyWith(
                  color: sheet.palette.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            LevelCard(progress: progress),
          ],
        ),
      ),
    );
