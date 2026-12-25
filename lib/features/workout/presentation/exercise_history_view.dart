import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/library/presentation/widgets/exercise_thumb.dart';
import 'package:gym_tracker/features/notes/domain/entities/note.dart';
import 'package:gym_tracker/features/workout/domain/entities/exercise_history.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/domain/usecases/estimate_best_single.dart';
import 'package:gym_tracker/features/workout/presentation/cardio_format.dart';
import 'package:gym_tracker/features/workout/presentation/progress_format.dart';
import 'package:gym_tracker/features/workout/presentation/workout_format.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:intl/intl.dart' show Bidi;

/// One exercise: how far it moved since the first time, then every time it
/// was done, newest first, with the change from the time before (design
/// 3.3b). Data + callbacks only; `ExerciseHistoryPage` wires it.
class ExerciseHistoryView extends StatelessWidget {
  const new({
    required this.state,
    required this.onRetry,
    required this.now,
    this.onHowTo,
    this.cover,
    this.notes,
    this.onAddNote,
    this.onSeeAllNotes,
    this.showEstimate = false,
    super.key,
  });

  /// The exercise's newest notes (newest first, at most 3); null hides the
  /// notes card (the `notes` flag is off).
  final List<Note>? notes;
  final VoidCallback? onAddNote;
  final VoidCallback? onSeeAllNotes;

  /// The estimated best single cards (the `set_effort` flag). Warm-ups and
  /// reps left in the rows always show.
  final bool showEstimate;

  /// null value: the exercise isn't in the plan.
  final AsyncValue<ExerciseHistory?> state;
  final VoidCallback onRetry;
  final DateTime Function() now;

  /// Opens the exercise's guide (pictures, steps, video); null when it is
  /// not a library exercise (a custom one has no guide).
  final VoidCallback? onHowTo;

  /// The gym's picture of the exercise; null: the bundled drawing.
  final ImageProvider? cover;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final lang = Localizations.localeOf(context).languageCode;
    return AppScaffold(
      title: state.value?.exercise.name.of(lang) ?? l10n.progressTitle,
      padBottom: false,
      body: switch (state) {
        AsyncData(value: null) => EmptyView(
          icon: Icons.search_off,
          message: l10n.progressNotInPlan,
        ),
        AsyncData(value: final h?) => _History(
          history: h,
          now: now(),
          onHowTo: onHowTo,
          cover: cover,
          notes: notes,
          onAddNote: onAddNote,
          onSeeAllNotes: onSeeAllNotes,
          showEstimate: showEstimate,
        ),
        AsyncError(:final error) => ErrorView(
          failure: error is AppFailure ? error : UnknownFailure(error),
          onRetry: onRetry,
        ),
        _ => const LoadingView(),
      },
    );
  }
}

/// The exercise itself: its picture, the other language's name, the plan's
/// target and rest, the days it is on, and the way to its guide.
class _AboutCard extends StatelessWidget {
  const new({required this.history, this.onHowTo, this.cover});

  final ExerciseHistory history;
  final VoidCallback? onHowTo;
  final ImageProvider? cover;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final lang = Localizations.localeOf(context).languageCode;
    final e = history.exercise;
    final secondary = AppTextStyles.caption.copyWith(
      color: palette.textSecondary,
    );
    final target = targetText(l10n, e);
    final onHowTo = this.onHowTo;
    return AppCard(
      key: const Key('exercise_about'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.sm2,
        children: [
          Row(
            spacing: AppDimens.sm2,
            children: [
              ExcludeSemantics(
                child: ExerciseThumb(
                  exerciseId: e.id,
                  size: AppDimens.scaled(64),
                  cover: cover,
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(e.name.other(lang), style: secondary),
                    Text(
                      [
                        target,
                        l10n.exerciseRestSeconds(e.restSeconds),
                      ].join(' · '),
                      style: AppTextStyles.body.copyWith(
                        color: palette.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (history.days.isNotEmpty)
            // The workout it belongs to: "Chest & Back · Days 1, 4".
            Wrap(
              spacing: AppDimens.sm,
              runSpacing: AppDimens.xs,
              children: [
                for (final MapEntry(key: name, value: numbers) in _byName(
                  history.days,
                ).entries)
                  AppBadge(
                    label: _dayLabel(l10n, name.of(lang), numbers),
                    tone: AppTone.neutral,
                  ),
              ],
            ),
          if (onHowTo != null)
            AppSecondaryButton(
              key: const Key('exercise_how_to'),
              icon: Icons.menu_book_outlined,
              label: l10n.exerciseHowToLink,
              onPressed: onHowTo,
            ),
        ],
      ),
    );
  }
}

class _History extends StatelessWidget {
  const new({
    required this.history,
    required this.now,
    required this.showEstimate,
    this.onHowTo,
    this.cover,
    this.notes,
    this.onAddNote,
    this.onSeeAllNotes,
  });

  final bool showEstimate;
  final ExerciseHistory history;
  final DateTime now;
  final VoidCallback? onHowTo;
  final ImageProvider? cover;
  final List<Note>? notes;
  final VoidCallback? onAddNote;
  final VoidCallback? onSeeAllNotes;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final notes = this.notes;
    // The exercise, then (with the notes flag) what the member wrote on it.
    final top = <Widget>[
      _AboutCard(history: history, onHowTo: onHowTo, cover: cover),
      if (notes != null) ...[
        SizedBox(height: AppDimens.md),
        _NotesCard(
          notes: notes,
          now: now,
          onAdd: onAddNote,
          onSeeAll: onSeeAllNotes,
        ),
      ],
    ];
    final secondary = AppTextStyles.caption.copyWith(
      color: palette.textSecondary,
    );
    final p = history.progress;
    if (history.entries.isEmpty) {
      // Never done yet: what it is and how to do it, and where the history
      // will be.
      return ListView(
        padding: EdgeInsetsDirectional.fromSTEB(
          AppDimens.md,
          AppDimens.md,
          AppDimens.md,
          AppDimens.md + context.bottomInset,
        ),
        children: [
          ...top,
          SizedBox(height: AppDimens.md),
          AppCard(
            key: const Key('history_empty'),
            child: Row(
              spacing: AppDimens.sm2,
              children: [
                Icon(Icons.show_chart, color: palette.textSecondary),
                Expanded(
                  child: Text(
                    l10n.progressNeverDone,
                    style: AppTextStyles.body.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }
    // Cardio with only bare sets has nothing to sum up.
    final summary = !p.isCardio
        ? _summary(context, p, secondary)
        : p.best == null
        ? null
        : _cardioSummary(context, p, secondary);
    final estimate = showEstimate
        ? const EstimateBestSingle()(history, now)
        : null;
    final entries = history.entries;
    // Reps left show once any workout of this exercise has an answer.
    final anyEffort = entries.any((e) => e.effort != null);
    // One small card per workout, built as it scrolls in: a single glass card
    // as tall as the whole list used too much memory (GYM_TRACKER-12).
    final header = <Widget>[
      ...top,
      SizedBox(height: AppDimens.md),
      if (summary != null) ...[summary, SizedBox(height: AppDimens.md)],
      if (estimate != null) ...[
        _EstimateCard(estimate: estimate),
        SizedBox(height: AppDimens.md),
        const _EstimateHowCard(),
        SizedBox(height: AppDimens.md),
      ],
      AppSectionLabel(l10n.progressHistory),
      SizedBox(height: AppDimens.sm),
    ];
    return ListView.builder(
      key: const Key('history_list'),
      padding: EdgeInsetsDirectional.fromSTEB(
        AppDimens.md,
        AppDimens.md,
        AppDimens.md,
        AppDimens.md + context.bottomInset,
      ),
      itemCount: header.length + entries.length,
      itemBuilder: (context, i) {
        if (i < header.length) return header[i];
        final e = entries[i - header.length];
        return Padding(
          padding: EdgeInsetsDirectional.only(bottom: AppDimens.sm),
          child: AppCard(
            padding: EdgeInsetsDirectional.symmetric(
              horizontal: AppDimens.md,
              vertical: AppDimens.xs,
            ),
            child: _EntryRow(
              entry: e,
              now: now,
              exercise: history.exercise,
              anyEffort: anyEffort,
            ),
          ),
        );
      },
    );
  }

  Widget _cardioSummary(
    BuildContext context,
    ExerciseProgress p,
    TextStyle secondary,
  ) {
    final l10n = context.l10n;
    final palette = context.palette;
    final inMeters = history.exercise.inMeters;
    final change = p.cardioGain;
    final gain = change == null
        ? null
        : ProgressFormat.cardioChange(l10n, change, inMeters: inMeters);
    final first = p.first!.bestRound!;
    final latest = p.latest!.bestRound!;
    String result(LoggedSet s) =>
        CardioFormat.result(l10n, s, inMeters: inMeters);
    String said(LoggedSet s) => CardioFormat.spoken(
      l10n,
      secs: s.secs,
      meters: s.meters,
      inMeters: inMeters,
    );
    return AppCard(
      key: const Key('progress_summary'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppDimens.sm,
        children: [
          Text(
            l10n.progressSince(ProgressFormat.date(l10n, p.first!.date, now)),
            style: secondary,
          ),
          Row(
            spacing: AppDimens.sm2,
            children: [
              Expanded(
                child: Text(
                  l10n.progressFromTo(result(first), result(latest)),
                  semanticsLabel: l10n.progressFromTo(
                    said(first),
                    said(latest),
                  ),
                  style: AppTextStyles.numM.copyWith(
                    color: palette.textPrimary,
                  ),
                ),
              ),
              if (gain != null)
                Semantics(
                  label: gain.spoken,
                  excludeSemantics: true,
                  child: AppBadge(label: gain.label, tone: gain.tone),
                ),
            ],
          ),
          Text(
            [
              l10n.cardioBest(result(p.best!)),
              l10n.progressWorkouts(p.workouts),
            ].join(' · '),
            semanticsLabel: [
              l10n.cardioBest(said(p.best!)),
              l10n.progressWorkouts(p.workouts),
            ].join(' · '),
            style: AppTextStyles.body.copyWith(color: palette.textPrimary),
          ),
        ],
      ),
    );
  }

  Widget _summary(
    BuildContext context,
    ExerciseProgress p,
    TextStyle secondary,
  ) {
    final l10n = context.l10n;
    final palette = context.palette;
    final gain = ProgressFormat.change(l10n, p.gain!);
    final best = p.best!;
    return AppCard(
      key: const Key('progress_summary'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppDimens.sm,
        children: [
          Text(
            l10n.progressSince(ProgressFormat.date(l10n, p.first!.date, now)),
            style: secondary,
          ),
          Row(
            spacing: AppDimens.sm2,
            children: [
              Expanded(
                child: Text(
                  l10n.progressFromTo(
                    ProgressFormat.kg(
                      l10n,
                      p.first!.topWeight,
                      history.exercise.unit,
                    ),
                    ProgressFormat.kg(
                      l10n,
                      p.latest!.topWeight,
                      history.exercise.unit,
                    ),
                  ),
                  style: AppTextStyles.numM.copyWith(
                    color: palette.textPrimary,
                  ),
                ),
              ),
              AppBadge(label: gain.$1, tone: gain.$2),
            ],
          ),
          Text(
            [
              l10n.progressBest(
                WorkoutFormat.ltr(
                  WorkoutFormat.set(
                    best.weight,
                    best.reps,
                    history.exercise.unit,
                  ),
                ),
              ),
              l10n.progressWorkouts(p.workouts),
            ].join(' · '),
            style: AppTextStyles.body.copyWith(color: palette.textPrimary),
          ),
        ],
      ),
    );
  }
}

/// The estimated best single: the latest workout's, how it moved in 3
/// months, and the line. Always called an estimate.
class _EstimateCard extends StatelessWidget {
  const new({required this.estimate});

  final BestSingleEstimate estimate;

  static double _rounded(double value) => (value * 10).round() / 10;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final points = estimate.points;
    final latest = _rounded(estimate.latest);
    final first = _rounded(points.first.value);
    String kg(double v) => l10n.weightKg(WorkoutFormat.weight(v));
    // Compared as shown, so "116.7" twice is never a change.
    final change = estimate.change == null ? null : _rounded(latest - first);
    return AppCard(
      key: const Key('estimate_card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.sm,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: AppDimens.sm2,
            runSpacing: AppDimens.xs,
            children: [
              Text.rich(
                key: const Key('estimate_latest'),
                style: AppTextStyles.numXL.copyWith(color: palette.textPrimary),
                TextSpan(
                  text: latest.toStringAsFixed(1),
                  children: [
                    TextSpan(
                      text: ' ${l10n.unitKg}',
                      style: AppTextStyles.body.copyWith(
                        color: palette.textSecondary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              // Never a good-or-bad colour: it is only an estimate.
              if (change != null)
                Text(
                  change > 0
                      ? l10n.estimateUp(kg(change))
                      : change < 0
                      ? l10n.estimateDown(kg(-change))
                      : l10n.estimateNoChange,
                  key: const Key('estimate_change'),
                  style: AppTextStyles.label.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
            ],
          ),
          Text(
            l10n.estimateCaption,
            style: AppTextStyles.caption.copyWith(color: palette.textSecondary),
          ),
          AppLineChart(
            key: const Key('estimate_chart'),
            points: [for (final p in points) AppChartPoint(p.date, p.value)],
            semanticsLabel: points.length > 1
                ? l10n.estimateChart(WorkoutFormat.weight(first), kg(latest))
                : l10n.estimateChartSingle(kg(latest)),
            formatValue: (v) => l10n.weightKg(v.toStringAsFixed(1)),
          ),
        ],
      ),
    );
  }
}

/// The formula behind the estimate, in words.
class _EstimateHowCard extends StatelessWidget {
  const new();

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    return AppCard(
      key: const Key('estimate_how'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.sm,
        children: [
          Semantics(
            header: true,
            child: Text(
              l10n.estimateHowTitle,
              style: AppTextStyles.body.copyWith(
                color: palette.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Text(
            l10n.estimateHowBody,
            style: AppTextStyles.body.copyWith(color: palette.textSecondary),
          ),
        ],
      ),
    );
  }
}

/// "Chest & Back · Days 1, 4". Arabic uses the Arabic comma, so the numbers
/// read in order right to left.
String _dayLabel(AppLocalizations l10n, String name, List<int> numbers) {
  final list = numbers.join(l10n.localeName == 'ar' ? '، ' : ', ');
  return '$name · ${l10n.progressPlanDays(numbers.length, list)}';
}

/// Day numbers per day name, in plan order: a plan that repeats a day
/// (Chest & Back on days 1 and 4) shows it once.
Map<LocalizedName, List<int>> _byName(List<PlanDayRef> days) {
  final byName = <LocalizedName, List<int>>{};
  for (final d in days) {
    (byName[d.name] ??= []).add(d.number);
  }
  return byName;
}

class _EntryRow extends StatelessWidget {
  const new({
    required this.entry,
    required this.now,
    required this.exercise,
    required this.anyEffort,
  });

  /// Some workout of this exercise has reps left.
  final bool anyEffort;

  final HistoryEntry entry;
  final DateTime now;
  final Exercise exercise;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final unit = exercise.unit;
    final cardio = exercise.isCardio || entry.sets.any((s) => s.isCardio);
    final change = entry.change;
    final badge = change == null ? null : ProgressFormat.change(l10n, change);
    final rounds = entry.cardioChange;
    final cardioBadge = rounds == null
        ? null
        : ProgressFormat.cardioChange(
            l10n,
            rounds,
            inMeters: exercise.inMeters,
          );
    var date = ProgressFormat.date(l10n, entry.date, now);
    if (!cardio && entry.warmups > 0) {
      date = l10n.historyDateWarmups(date, entry.warmups);
    }
    final rir = entry.effort;
    final effortStyle = AppTextStyles.caption.copyWith(
      color: palette.textSecondary,
    );
    final effort = cardio || !anyEffort
        ? null
        : rir == null
        ? Text(l10n.historyEffortNone, style: effortStyle)
        : Text(
            effortShort(l10n, rir),
            semanticsLabel: effortSpoken(l10n, rir),
            style: effortStyle,
          );
    return MergeSemantics(
      child: Padding(
        padding: EdgeInsetsDirectional.symmetric(vertical: AppDimens.sm2),
        child: Row(
          spacing: AppDimens.sm2,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 2,
                children: [
                  Text(
                    date,
                    style: AppTextStyles.body.copyWith(
                      fontWeight: FontWeight.w700,
                      color: palette.textPrimary,
                    ),
                  ),
                  Text(
                    // Cardio: one line a round, with its pace.
                    cardio
                        ? entry.sets
                              .map(
                                (s) => CardioFormat.resultWithPace(
                                  l10n,
                                  s,
                                  inMeters: exercise.inMeters,
                                ),
                              )
                              .join('\n')
                        : WorkoutFormat.ltr(
                            entry.sets
                                .map(
                                  (s) =>
                                      WorkoutFormat.set(s.weight, s.reps, unit),
                                )
                                .join(' · '),
                          ),
                    semanticsLabel: cardio
                        ? entry.sets
                              .map(
                                (s) => CardioFormat.spokenResultWithPace(
                                  l10n,
                                  s,
                                  inMeters: exercise.inMeters,
                                ),
                              )
                              .join(', ')
                        : null,
                    style: AppTextStyles.caption.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            if (badge != null || effort != null)
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                spacing: AppDimens.xs,
                children: [
                  if (badge != null) AppBadge(label: badge.$1, tone: badge.$2),
                  ?effort,
                ],
              ),
            if (cardioBadge != null)
              Semantics(
                label: cardioBadge.spoken,
                excludeSemantics: true,
                child: AppBadge(
                  label: cardioBadge.label,
                  tone: cardioBadge.tone,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// What the member wrote about this exercise: the newest notes, "Add a
/// note" (the notes sheet) and "See all" (the exercise's thread).
class _NotesCard extends StatelessWidget {
  const new({
    required this.notes,
    required this.now,
    this.onAdd,
    this.onSeeAll,
  });

  /// Newest first.
  final List<Note> notes;
  final DateTime now;
  final VoidCallback? onAdd;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    return AppCard(
      key: const Key('exercise_notes_card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.sm,
        children: [
          Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    l10n.notesCardTitle,
                    style: AppTextStyles.body.copyWith(
                      color: palette.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              if (notes.isNotEmpty && onSeeAll != null)
                TextButton(
                  key: const Key('exercise_notes_see_all'),
                  onPressed: onSeeAll,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(
                      AppDimens.minTouchTarget,
                      AppDimens.minTouchTarget,
                    ),
                  ),
                  child: Text(l10n.notesSeeAll),
                ),
            ],
          ),
          if (notes.isEmpty)
            Text(
              l10n.notesNoneForExercise,
              style: AppTextStyles.body.copyWith(color: palette.textSecondary),
            )
          else
            for (final n in notes)
              MergeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      n.body,
                      textDirection: Bidi.detectRtlDirectionality(n.body)
                          ? TextDirection.rtl
                          : TextDirection.ltr,
                      style: AppTextStyles.body.copyWith(
                        color: palette.textPrimary,
                      ),
                    ),
                    Text(
                      ProgressFormat.date(l10n, n.createdAt, now),
                      style: AppTextStyles.caption.copyWith(
                        color: palette.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
          if (onAdd != null)
            AppSecondaryButton(
              key: const Key('exercise_notes_add'),
              icon: AdaptiveIcons.note(context),
              label: l10n.notesAdd,
              onPressed: onAdd,
            ),
        ],
      ),
    );
  }
}
