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
import 'package:gym_tracker/features/library/presentation/widgets/exercise_thumb.dart';
import 'package:gym_tracker/features/workout/domain/entities/exercise_history.dart';
import 'package:gym_tracker/features/workout/presentation/cardio_format.dart';
import 'package:gym_tracker/features/workout/presentation/progress_format.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// Every plan exercise with how far it moved since the first time: the
/// first and latest heaviest weight and the difference. Tap one for its
/// full history. Data + callbacks only; `ProgressPage` wires it.
class ProgressView extends StatelessWidget {
  const new({
    required this.state,
    required this.onRetry,
    required this.onOpen,
    this.covers = const {},
    this.bodyCard,
    this.onOpenHelp,
    this.helpDot = false,
    this.askLink,
    super.key,
  });

  /// The help sheet (null: the `in_app_guide` flag is off, no "?" button).
  final VoidCallback? onOpenHelp;

  /// The "?" button shows the "new" dot.
  final bool helpDot;

  /// The "Not sure what to do? Ask" link for a question (null: none), put
  /// under the empty and error messages.
  final Widget? Function(String query, {required bool error})? askLink;

  /// The Body card (`body_progress` flag on), shown above the lifts; null
  /// hides it.
  final Widget? bodyCard;

  /// The gym's (or the member's) picture per exercise id; others show the
  /// bundled drawing.
  final Map<String, ImageProvider> covers;

  /// null value: no plan yet.
  final AsyncValue<List<ExerciseProgress>?> state;
  final VoidCallback onRetry;

  /// Opens the exercise's history (its id).
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // The Body card stays above the empty states too: weight is tracked
    // without a plan.
    Widget withCard(Widget child) => bodyCard == null
        ? child
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsetsDirectional.fromSTEB(
                  AppDimens.md,
                  AppDimens.md,
                  AppDimens.md,
                  0,
                ),
                child: bodyCard,
              ),
              Expanded(child: child),
            ],
          );
    return AppScaffold(
      title: l10n.progressTitle,
      padBottom: false,
      actions: [
        if (onOpenHelp != null)
          GuideHelpButton(
            key: const Key('progress_help_button'),
            onPressed: onOpenHelp!,
            dot: helpDot,
          ),
      ],
      body: switch (state) {
        AsyncData(value: null) => withCard(
          EmptyView(
            icon: Icons.show_chart,
            message: l10n.progressNoPlan,
            help: askLink?.call(l10n.guideAskProgressEmpty, error: false),
          ),
        ),
        AsyncData(value: final all?) when all.every((p) => !p.started) =>
          withCard(
            EmptyView(
              icon: Icons.show_chart,
              message: l10n.progressEmpty,
              help: askLink?.call(l10n.guideAskProgressEmpty, error: false),
            ),
          ),
        AsyncData(value: final all?) => _ProgressList(
          all: all,
          onOpen: onOpen,
          covers: covers,
          bodyCard: bodyCard,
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
}

/// The day chips (All, Day 1, Day 2 …) and one card per exercise, built as
/// they scroll in. A plan day's chip shows only that day's exercises.
class _ProgressList extends StatefulWidget {
  const new({
    required this.all,
    required this.onOpen,
    required this.covers,
    this.bodyCard,
  });

  final Widget? bodyCard;
  final List<ExerciseProgress> all;
  final ValueChanged<String> onOpen;
  final Map<String, ImageProvider> covers;

  @override
  State<_ProgressList> createState() => _ProgressListState();
}

class _ProgressListState extends State<_ProgressList> {
  /// The plan day shown (1-based); null: every exercise.
  int? _day;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final days = {for (final p in widget.all) ...p.dayNumbers}.toList()..sort();
    final day = days.contains(_day) ? _day : null;
    final shown = [
      for (final p in widget.all)
        if (day == null || p.dayNumbers.contains(day)) p,
    ];
    Widget chip(int? n) => Padding(
      padding: EdgeInsetsDirectional.only(end: AppDimens.sm),
      child: AppChoiceChip(
        key: Key('progress_day_${n ?? 'all'}'),
        label: n == null ? l10n.progressAllDays : l10n.todayDayN(n),
        selected: n == day,
        onTap: () => setState(() => _day = n),
      ),
    );
    final header = <Widget>[
      if (widget.bodyCard != null)
        Padding(
          padding: EdgeInsetsDirectional.only(bottom: AppDimens.sm2),
          child: widget.bodyCard,
        ),
      if (days.length > 1)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsetsDirectional.only(bottom: AppDimens.sm2),
          child: Row(children: [chip(null), for (final n in days) chip(n)]),
        ),
    ];
    return ListView.builder(
      padding: EdgeInsetsDirectional.fromSTEB(
        AppDimens.md,
        AppDimens.md,
        AppDimens.md,
        AppDimens.md + context.bottomInset,
      ),
      itemCount: header.length + shown.length,
      itemBuilder: (context, i) {
        if (i < header.length) return header[i];
        final p = shown[i - header.length];
        final row = _ProgressRow(
          progress: p,
          cover: widget.covers[p.exercise.id],
          onTap: () => widget.onOpen(p.exercise.id),
        );
        return Padding(
          padding: EdgeInsetsDirectional.only(bottom: AppDimens.sm),
          // The guide points at the first lift: "your lifts are here".
          child: i == header.length
              ? GuideTargetMarker(target: GuideTarget.progressLifts, child: row)
              : row,
        );
      },
    );
  }
}

class _ProgressRow extends StatelessWidget {
  const new({required this.progress, required this.onTap, this.cover});

  final ExerciseProgress progress;
  final VoidCallback onTap;
  final ImageProvider? cover;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final lang = Localizations.localeOf(context).languageCode;
    final p = progress;
    final gain = p.gain;
    final badge = gain == null ? null : ProgressFormat.change(l10n, gain);
    final rounds = p.cardioGain;
    final cardioBadge = rounds == null
        ? null
        : ProgressFormat.cardioChange(
            l10n,
            rounds,
            inMeters: p.exercise.inMeters,
          );
    // Cardio: the latest best round, never a weight.
    final latestRound = p.started && p.isCardio
        ? [p.latest!.bestRound ?? p.latest!.sets.last]
        : null;
    final spoken = latestRound == null
        ? null
        : [
            ?spokenSets(l10n, p.exercise, latestRound),
            l10n.progressWorkouts(p.workouts),
          ].join(' · ');
    final detail = latestRound != null
        ? [
            setsText(l10n, p.exercise, latestRound),
            l10n.progressWorkouts(p.workouts),
          ].join(' · ')
        : p.started
        ? [
            l10n.progressFromTo(
              ProgressFormat.kg(l10n, p.first!.topWeight, p.exercise.unit),
              ProgressFormat.kg(l10n, p.latest!.topWeight, p.exercise.unit),
            ),
            l10n.progressWorkouts(p.workouts),
          ].join(' · ')
        : l10n.progressNotDone;
    return MergeSemantics(
      child: Semantics(
        button: true,
        hint: l10n.progressOpenHint,
        child: AppCard(
          padding: EdgeInsets.zero,
          child: InkWell(
            key: Key('progress_${p.exercise.id}'),
            onTap: onTap,
            borderRadius: BorderRadius.circular(AppDimens.radiusMd),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: AppDimens.minTouchTarget,
              ),
              child: Padding(
                padding: EdgeInsetsDirectional.symmetric(
                  horizontal: AppDimens.sm2,
                  vertical: AppDimens.sm2,
                ),
                child: Row(
                  spacing: AppDimens.sm2,
                  children: [
                    ExcludeSemantics(
                      child: ExerciseThumb(
                        exerciseId: p.exercise.id,
                        size: AppDimens.scaled(48),
                        cover: cover,
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 2,
                        children: [
                          Text(
                            p.exercise.name.of(lang),
                            style: AppTextStyles.body.copyWith(
                              fontWeight: FontWeight.w700,
                              height: 1.3,
                              color: palette.textPrimary,
                            ),
                          ),
                          Text(
                            detail,
                            semanticsLabel: spoken,
                            style: AppTextStyles.caption.copyWith(
                              color: palette.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (badge != null)
                      AppBadge(label: badge.$1, tone: badge.$2),
                    if (cardioBadge != null)
                      Semantics(
                        label: cardioBadge.spoken,
                        excludeSemantics: true,
                        child: AppBadge(
                          label: cardioBadge.label,
                          tone: cardioBadge.tone,
                        ),
                      ),
                    Icon(Icons.chevron_right, color: palette.textSecondary),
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
