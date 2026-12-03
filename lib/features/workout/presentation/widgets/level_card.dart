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

  static const _lineHeight = 1.2;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final level =
        '${l10n.levelTitle} · ${LevelCard.nameOf(l10n, progress.level)}';
    final titleStyle = AppTextStyles.title.copyWith(
      color: palette.textPrimary,
      fontWeight: FontWeight.w700,
      height: _lineHeight,
    );
    final subtitleStyle = AppTextStyles.caption.copyWith(
      color: palette.textSecondary,
      height: _lineHeight,
    );
    // The figure is as tall as the two lines next to it (also with large
    // text): at a fixed 28 wide it looked smaller than the words.
    final scaler = MediaQuery.textScalerOf(context);
    final textHeight =
        (scaler.scale(titleStyle.fontSize!) +
            scaler.scale(subtitleStyle.fontSize!)) *
        _lineHeight;
    final figureWidth =
        textHeight * textHeight / AzmLevelFigure.heightFor(textHeight);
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
          // The figure and text centred in the touch area.
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                // Level with the first line if a long title ever wraps.
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppDimens.sm,
                children: [
                  AzmLevelFigure(
                    figure: LevelCard.figureFor(progress.level),
                    width: figureWidth,
                    brightness: Theme.of(context).brightness,
                  ),
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: titleStyle),
                        Text(
                          level,
                          key: const Key('home_level_subtitle'),
                          style: subtitleStyle,
                        ),
                      ],
                    ),
                  ),
                ],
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
