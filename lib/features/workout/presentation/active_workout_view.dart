import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/library/presentation/widgets/exercise_thumb.dart';
import 'package:gym_tracker/features/notes/presentation/widgets/note_widgets.dart';
import 'package:gym_tracker/features/workout/domain/entities/cardio.dart';
import 'package:gym_tracker/features/workout/domain/entities/next_workout.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_plan.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/domain/usecases/summarize_workout.dart';
import 'package:gym_tracker/features/workout/domain/usecases/working_sets.dart';
import 'package:gym_tracker/features/workout/presentation/active_workout_controller.dart';
import 'package:gym_tracker/features/workout/presentation/cardio_format.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/cardio_panel.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/cardio_tiles.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/cardio_value_sheet.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/coach_card.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/effort_card.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/log_panel.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/rest_panel.dart';
import 'package:gym_tracker/features/workout/presentation/workout_format.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// Callbacks of the active-workout screen.
class ActiveWorkoutActions {
  const new({
    required this.onLog,
    required this.onPick,
    required this.onEditSet,
    required this.onDeleteSet,
    required this.onAdd15,
    required this.onEndRest,
    required this.onFinish,
    required this.onClose,
    required this.onRetry,
    this.onHowTo,
    this.onNotes,
    this.onLogCardio,
    this.onEditCardio,
    this.onTimerStart,
    this.onTimerStop,
    this.onTimerReset,
    this.onEffort,
  });

  final void Function(double weight, int reps, {bool warmup}) onLog;

  /// Reps left on the last logged set; null clears the answer.
  final ValueChanged<int?>? onEffort;

  /// Logs the current cardio round.
  final void Function(int? secs, int? meters)? onLogCardio;

  /// `index` is the round's position in the workout's logged sets.
  final void Function(int index, int? secs, int? meters)? onEditCardio;

  /// The stopwatch of the current cardio exercise.
  final VoidCallback? onTimerStart;
  final VoidCallback? onTimerStop;
  final VoidCallback? onTimerReset;

  /// An exercise's notes (its id); hidden while null (the `notes` flag).
  final ValueChanged<String>? onNotes;

  /// Opens how to do an exercise (its id); the buttons are hidden while
  /// null.
  final ValueChanged<String>? onHowTo;

  /// Do the exercise at this index now, out of the planned order.
  final ValueChanged<int> onPick;

  /// `index` is the set's position in the workout's logged sets.
  final void Function(int index, double weight, int reps) onEditSet;
  final void Function(int index) onDeleteSet;
  final VoidCallback onAdd15;
  final VoidCallback onEndRest;
  final Future<void> Function() onFinish;
  final VoidCallback onClose;
  final VoidCallback onRetry;
}

/// The workout in progress. One list (done exercises collapsed, the current
/// one expanded) and a dock in the thumb zone that logs, rests or finishes.
/// Data + callbacks only; `ActiveWorkoutPage` wires it.
class ActiveWorkoutView extends StatelessWidget {
  const new({
    required this.state,
    required this.actions,
    required this.now,
    this.onDockHeight,
    this.covers = const {},
    this.latestNotes = const {},
    this.isCoachSpace = true,
    this.canMarkWarmup = false,
    this.asksEffort = false,
    super.key,
  });

  /// Offers the dock's "Warm-up set" switch (the `set_effort` flag).
  final bool canMarkWarmup;

  /// Asks how many reps were left after a set (the flag and the setting).
  final bool asksEffort;

  /// The gym's picture of each exercise (by id); the others show their
  /// bundled drawing.
  final Map<String, ImageProvider> covers;

  /// Each exercise's latest note (by id), shown under the one being done.
  final Map<String, String> latestNotes;

  /// The dock's height (logging, rest or finish) whenever it changes, so
  /// the floating video stays above it (board 4.3).
  final ValueChanged<double>? onDockHeight;

  /// The active workspace is a coach's space (not a gym).
  final bool isCoachSpace;

  /// null value: no workout in progress.
  final AsyncValue<ActiveWorkout?> state;
  final ActiveWorkoutActions actions;
  final DateTime Function() now;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final lang = Localizations.localeOf(context).languageCode;
    final workout = state.value;
    return AppScaffold(
      title: workout?.day.name.of(lang),
      // Close (the workout stays saved) replaces back, as in the design:
      // two buttons doing the same thing crowded the bar.
      leading: AppIconButton(
        key: const Key('workout_close'),
        tooltip: l10n.workoutClose,
        icon: Icons.close,
        onPressed: actions.onClose,
      ),
      // The dock pads itself, so its surface reaches the bottom edge.
      padBottom: !(state is AsyncData && workout != null),
      // Only sheets over this screen have text fields.
      resizeForKeyboard: false,
      actions: [
        if (workout != null)
          AppIconButton(
            key: const Key('workout_finish_menu'),
            tooltip: l10n.workoutFinish,
            icon: Icons.flag_outlined,
            onPressed: () => _showFinish(context, workout),
          ),
      ],
      body: switch (state) {
        AsyncData(value: final w?) => _Workout(
          workout: w,
          actions: actions,
          now: now,
          onFinish: () => _showFinish(context, w),
          onDockHeight: onDockHeight,
          covers: covers,
          latestNotes: latestNotes,
          isCoachSpace: isCoachSpace,
          canMarkWarmup: canMarkWarmup,
          asksEffort: asksEffort,
        ),
        AsyncData() => EmptyView(
          icon: Icons.fitness_center,
          message: l10n.workoutNone,
          action: AppPrimaryButton(
            key: const Key('workout_go_home'),
            label: l10n.workoutGoHome,
            onPressed: actions.onClose,
          ),
        ),
        AsyncError(:final error) => ErrorView(
          failure: error is AppFailure ? error : UnknownFailure(error),
          onRetry: actions.onRetry,
        ),
        _ => const LoadingView(),
      },
    );
  }

  Future<void> _showFinish(BuildContext context, ActiveWorkout w) async {
    final finish = await showAppSheet<bool>(
      context: context,
      builder: (sheet) => _FinishSheet(workout: w),
    );
    if (finish ?? false) await actions.onFinish();
  }
}

class _Workout extends StatefulWidget {
  const new({
    required this.workout,
    required this.actions,
    required this.now,
    required this.onFinish,
    this.onDockHeight,
    this.covers = const {},
    this.latestNotes = const {},
    this.isCoachSpace = true,
    this.canMarkWarmup = false,
    this.asksEffort = false,
  });

  final bool canMarkWarmup;
  final bool asksEffort;
  final bool isCoachSpace;
  final Map<String, String> latestNotes;
  final Map<String, ImageProvider> covers;
  final ValueChanged<double>? onDockHeight;
  final ActiveWorkout workout;
  final ActiveWorkoutActions actions;
  final DateTime Function() now;
  final VoidCallback onFinish;

  @override
  State<_Workout> createState() => _WorkoutState();
}

/// Keeps the current exercise at the top of the list: after each set the
/// finished ones scroll away, so a superset's A and B are both in view.
class _WorkoutState extends State<_Workout> {
  final GlobalKey _currentKey = GlobalKey();
  final GlobalKey _effortKey = GlobalKey();

  ActiveWorkout get workout => widget.workout;
  ActiveWorkoutActions get actions => widget.actions;
  DateTime Function() get now => widget.now;
  VoidCallback get onFinish => widget.onFinish;

  /// The set the effort card asks about; null when it isn't shown.
  LoggedSet? get _effortSet => widget.asksEffort ? workout.effortSet : null;

  @override
  void initState() {
    super.initState();
    _scrollToCurrent(animate: false);
  }

  @override
  void didUpdateWidget(_Workout old) {
    super.didUpdateWidget(old);
    final asked =
        _effortSet != null &&
        workout.draft.sets.length > old.workout.draft.sets.length;
    if (old.workout.cursor?.exerciseIndex != workout.cursor?.exerciseIndex ||
        asked) {
      _scrollToCurrent(animate: true);
    }
  }

  void _scrollToCurrent({required bool animate}) {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final duration = animate && !MediaQuery.disableAnimationsOf(context)
          ? const Duration(milliseconds: 260)
          : Duration.zero;
      final current = _currentKey.currentContext;
      if (current != null) {
        await Scrollable.ensureVisible(
          current,
          duration: duration,
          curve: Curves.easeInOutCubic,
        );
      }
      // Then the question under it, if it is below the fold.
      final effort = _effortKey.currentContext;
      if (!mounted || effort == null || !effort.mounted) return;
      await Scrollable.ensureVisible(
        effort,
        duration: duration,
        curve: Curves.easeInOutCubic,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  /// The effort card and where it goes: under the exercise being done, or,
  /// with every set logged, under the line of the one just logged.
  (int, Widget)? _effort(BuildContext context) {
    final set = _effortSet;
    if (set == null) return null;
    final exercises = workout.day.exercises;
    final logged = exercises.indexWhere((e) => e.id == set.exerciseId);
    final current = workout.cursor?.exerciseIndex;
    final number = workout.draft.countedSetsFor(set.exerciseId).length;
    final l10n = context.l10n;
    return (
      current ?? logged,
      Padding(
        key: _effortKey,
        padding: EdgeInsetsDirectional.only(bottom: AppDimens.sm),
        child: EffortCard(
          title: current == logged
              ? l10n.effortTitle(number)
              : l10n.effortTitleOther(
                  exercises[logged].name.of(
                    Localizations.localeOf(context).languageCode,
                  ),
                  number,
                ),
          selected: set.rir,
          onEffort: (rir) => actions.onEffort?.call(rir),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final cursor = workout.cursor;
    final exercises = workout.day.exercises;
    final current = cursor?.exerciseIndex;
    final partner = cursor?.supersetPartner;
    final effort = _effort(context);

    Widget screen(double maxDockHeight) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsetsDirectional.symmetric(
            horizontal: AppDimens.md,
            vertical: AppDimens.xs,
          ),
          child: AppSegmentedProgress(
            total: exercises.length,
            current: workout.exercisesDone.toDouble(),
            semanticLabel: l10n.workoutExercisesDone(
              workout.exercisesDone,
              exercises.length,
            ),
          ),
        ),
        Expanded(
          child: ListView(
            // Build every row so the current one can always be scrolled to.
            scrollCacheExtent: const ScrollCacheExtent.pixels(10000),
            padding: EdgeInsets.all(AppDimens.md),
            children: [
              if (workout.previews.indexed.any(
                (e) => e.$1 != current && e.$1 != partner && !_done(e.$2),
              ))
                Padding(
                  padding: EdgeInsetsDirectional.only(
                    start: AppDimens.xs,
                    bottom: AppDimens.xs,
                  ),
                  child: Text(
                    l10n.workoutPickHint,
                    style: AppTextStyles.caption.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                ),
              for (final (i, preview) in workout.previews.indexed) ...[
                Padding(
                  key: i == current ? _currentKey : null,
                  padding: EdgeInsetsDirectional.only(bottom: AppDimens.sm),
                  child: i == current || i == partner
                      ? _CurrentExercise(
                          number: i + 1,
                          preview: preview,
                          workout: workout,
                          isNow: i == current,
                          cover: widget.covers[preview.exercise.id],
                          onEditSet: (index) => _edit(context, index),
                          onHowTo: actions.onHowTo == null
                              ? null
                              : () => actions.onHowTo!(preview.exercise.id),
                          latestNote: widget.latestNotes[preview.exercise.id],
                          isCoachSpace: widget.isCoachSpace,
                          onNotes: actions.onNotes == null
                              ? null
                              : () => actions.onNotes!(preview.exercise.id),
                        )
                      : _ExerciseLine(
                          key: Key('exercise_line_${preview.exercise.id}'),
                          number: i + 1,
                          preview: preview,
                          logged: workout.draft.countedSetsFor(
                            preview.exercise.id,
                          ),
                          cover: widget.covers[preview.exercise.id],
                          onPick: _done(preview)
                              ? null
                              : () => actions.onPick(i),
                          onHowTo: actions.onHowTo == null
                              ? null
                              : () => actions.onHowTo!(preview.exercise.id),
                        ),
                ),
                if (effort != null && effort.$1 == i) effort.$2,
              ],
            ],
          ),
        ),
        _ReportHeight(
          onHeight: widget.onDockHeight,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: palette.surfaceSolid,
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(AppDimens.radiusSheet),
              ),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: EdgeInsets.all(AppDimens.md),
                child: _scrollable(
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: _dock(context),
                  ),
                  maxDockHeight,
                ),
              ),
            ),
          ),
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) =>
          screen(constraints.maxHeight - AppDimens.scaled(96)),
    );
  }

  /// With the warm-up switch the dock is taller: with huge text on a small
  /// phone it scrolls instead of running off the screen.
  Widget _scrollable(Widget dock, double maxHeight) => widget.canMarkWarmup
      ? ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SingleChildScrollView(child: dock),
        )
      : dock;

  bool _done(ExercisePreview p) =>
      workout.draft.countedSetsFor(p.exercise.id).length >=
      p.exercise.targetSets;

  Widget _dock(BuildContext context) {
    final l10n = context.l10n;
    final lang = Localizations.localeOf(context).languageCode;
    final cursor = workout.cursor;
    final restEnds = workout.draft.restEndsAt;
    if (cursor == null) {
      return Column(
        key: const ValueKey('done'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.sm2,
        children: [
          Text(
            l10n.workoutAllDone,
            textAlign: TextAlign.center,
            style: AppTextStyles.title.copyWith(
              color: context.palette.textPrimary,
            ),
          ),
          AppPrimaryButton(
            key: const Key('finish_button'),
            icon: Icons.flag,
            label: l10n.workoutFinish,
            onPressed: onFinish,
          ),
        ],
      );
    }
    final exercise = workout.day.exercises[cursor.exerciseIndex];
    if (restEnds != null && restEnds.isAfter(now())) {
      final last = workout.draft.sets.lastOrNull;
      final lastExercise = workout.day.exercises
          .where((e) => e.id == last?.exerciseId)
          .firstOrNull;
      return RestPanel(
        key: ValueKey('rest-${workout.draft.sets.length}'),
        endsAt: restEnds,
        totalSeconds: lastExercise?.restSeconds ?? exercise.restSeconds,
        now: now,
        nextLabel: l10n.workoutNext(
          exercise.name.of(lang),
          exercise.isCardio
              ? CardioFormat.values(
                      l10n,
                      secs: cursor.secs,
                      meters: cursor.meters,
                      inMeters: exercise.inMeters,
                    ) ??
                    CardioFormat.target(l10n, exercise.copyWith(targetSets: 1))
              : WorkoutFormat.weightTimesReps(
                  cursor.weight,
                  cursor.reps,
                  exercise.unit,
                ),
        ),
        onAdd15: actions.onAdd15,
        onSkip: actions.onEndRest,
        onRestOver: actions.onEndRest,
      );
    }
    final partner = cursor.supersetPartner;
    final panelKey = ValueKey(
      'log-${cursor.exerciseIndex}-${cursor.setNumber}-'
      '${workout.draft.sets.length}',
    );
    final partnerName = partner != null && cursor.restAfter == 0
        ? workout.day.exercises[partner].name.of(lang)
        : null;
    if (exercise.isCardio) {
      final timer = workout.draft.cardioTimer;
      return CardioPanel(
        key: panelKey,
        exercise: exercise,
        round: cursor.setNumber,
        secs: cursor.secs,
        meters: cursor.meters,
        timer: timer,
        timerOwner: workout.day.exercises
            .where((e) => e.id == timer?.exerciseId && e.id != exercise.id)
            .firstOrNull
            ?.name
            .of(lang),
        partnerName: partnerName,
        now: now,
        onLog: (secs, meters) => actions.onLogCardio?.call(secs, meters),
        onTimerStart: () => actions.onTimerStart?.call(),
        onTimerStop: () => actions.onTimerStop?.call(),
        onTimerReset: () => actions.onTimerReset?.call(),
      );
    }
    return LogPanel(
      key: panelKey,
      setNumber: cursor.setNumber,
      totalSets: exercise.targetSets,
      targetReps: exercise.targetReps,
      repsTop: exercise.repsTop,
      weight: cursor.weight,
      reps: cursor.reps,
      weightStep: exercise.step,
      unit: exercise.unit,
      partnerName: partnerName,
      onLog: actions.onLog,
      canMarkWarmup: widget.canMarkWarmup,
    );
  }

  Future<void> _edit(BuildContext context, int index) async {
    if (index < 0 || index >= workout.draft.sets.length) return;
    final set = workout.draft.sets[index];
    final exercise = workout.day.exercises
        .where((e) => e.id == set.exerciseId)
        .firstOrNull;
    // The exercise was deleted from the plan mid-workout: its sets stay in
    // the draft (and are saved) but there is no row to fix them from.
    if (exercise == null) return;
    final number = countedSets(workout.draft.sets.take(index + 1))
        .where((s) => s.exerciseId == set.exerciseId)
        .length;
    if (exercise.isCardio) {
      final result = await showAppSheet<_CardioEdit>(
        context: context,
        builder: (_) => _EditRoundSheet(
          round: number,
          secs: set.secs,
          meters: set.meters,
          inMeters: exercise.inMeters,
        ),
      );
      switch (result) {
        case _CardioEdit(delete: true):
          actions.onDeleteSet(index);
        case _CardioEdit(:final secs, :final meters):
          actions.onEditCardio?.call(index, secs, meters);
        case null:
          break;
      }
      return;
    }
    final result = await showAppSheet<_EditResult>(
      context: context,
      builder: (_) => _EditSetSheet(
        setNumber: number,
        warmup: set.warmup,
        weight: set.weight,
        reps: set.reps,
        weightStep: exercise.step,
        unit: exercise.unit,
      ),
    );
    switch (result) {
      case _EditResult(delete: true):
        actions.onDeleteSet(index);
      case _EditResult(:final weight, :final reps):
        actions.onEditSet(index, weight, reps);
      case null:
        break;
    }
  }
}

/// A done or upcoming exercise: one line. An unfinished one is a button:
/// tapping it makes it the exercise to do now.
class _ExerciseLine extends StatelessWidget {
  const new({
    required this.number,
    required this.preview,
    required this.logged,
    this.onPick,
    this.onHowTo,
    this.cover,
    super.key,
  });

  final int number;
  final ExercisePreview preview;
  final List<LoggedSet> logged;
  final VoidCallback? onPick;
  final VoidCallback? onHowTo;
  final ImageProvider? cover;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final lang = Localizations.localeOf(context).languageCode;
    final exercise = preview.exercise;
    final done = logged.length >= exercise.targetSets;
    final weight = preview.suggestion.weight;
    final line = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: AppDimens.minTouchTarget),
      child: Padding(
        padding: EdgeInsetsDirectional.symmetric(horizontal: AppDimens.xs),
        child: Row(
          spacing: AppDimens.sm2,
          children: [
            _LineThumb(exercise: exercise, cover: cover, done: done),
            Expanded(
              child: Text(
                exercise.name.of(lang),
                style: AppTextStyles.body.copyWith(
                  color: done ? palette.textPrimary : palette.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (exercise.isCardio)
              Flexible(
                child: Text(
                  logged.isEmpty
                      ? targetText(context.l10n, exercise)
                      : setsText(context.l10n, exercise, logged),
                  semanticsLabel: logged.isEmpty
                      ? spokenTarget(context.l10n, exercise)
                      : spokenSets(context.l10n, exercise, logged),
                  textAlign: TextAlign.end,
                  style: AppTextStyles.caption.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
              )
            else if (done || logged.isNotEmpty)
              Text(
                setsText(context.l10n, exercise, logged),
                style: AppTextStyles.caption.copyWith(
                  color: palette.textSecondary,
                ),
              )
            else if (weight != null && exercise.unit.hasWeight)
              Text(
                WorkoutFormat.ltr(WorkoutFormat.amount(weight, exercise.unit)),
                style: AppTextStyles.label.copyWith(
                  color: palette.textSecondary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
          ],
        ),
      ),
    );
    final pick = onPick;
    final row = MergeSemantics(
      child: pick == null
          ? line
          : Semantics(
              button: true,
              hint: context.l10n.workoutDoNow,
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppDimens.radiusSm),
                  onTap: pick,
                  child: line,
                ),
              ),
            ),
    );
    final howTo = onHowTo;
    if (howTo == null) return row;
    // Its own button, outside the row's merged label: "How to do <name>".
    // (Notes are on the exercise being done: a second button here left
    // no room for the name on a small phone with large text.)
    return Row(
      children: [
        Expanded(child: row),
        AppIconButton(
          key: Key('how_to_${exercise.id}'),
          icon: Icons.play_circle_outline,
          tooltip: context.l10n.workoutHowToLabel(exercise.name.of(lang)),
          onPressed: howTo,
          plain: true,
        ),
      ],
    );
  }
}

/// A workout line's picture (40): green when the exercise is done, with a
/// check in the corner.
class _LineThumb extends StatelessWidget {
  const new({required this.exercise, required this.done, this.cover});

  final Exercise exercise;
  final bool done;
  final ImageProvider? cover;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scheme = Theme.of(context).colorScheme;
    final size = AppDimens.exerciseThumbSmall;
    final check = AppDimens.scaled(16);
    return SizedBox.square(
      dimension: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          ExerciseThumb(
            exerciseId: exercise.id,
            size: size,
            cover: cover,
            color: done ? palette.textPrimary : palette.textSecondary,
            background: done ? scheme.primary.withValues(alpha: 0.2) : null,
          ),
          if (done)
            PositionedDirectional(
              bottom: -AppDimens.xs / 2,
              end: -AppDimens.xs / 2,
              child: Container(
                width: check,
                height: check,
                decoration: BoxDecoration(
                  color: scheme.primary,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.check,
                  size: check * 0.75,
                  color: scheme.onPrimary,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The exercise being done (and its superset partner): name, last time,
/// trend, and a chip per set. Logged chips open the edit sheet.
class _CurrentExercise extends StatelessWidget {
  const new({
    required this.number,
    required this.preview,
    required this.workout,
    required this.isNow,
    required this.onEditSet,
    this.onHowTo,
    this.onNotes,
    this.latestNote,
    this.cover,
    this.isCoachSpace = true,
  });

  final bool isCoachSpace;

  final int number;
  final ExercisePreview preview;
  final ActiveWorkout workout;
  final bool isNow;
  final ValueChanged<int> onEditSet;

  /// "How to do it"; hidden while null.
  final VoidCallback? onHowTo;

  /// The exercise's notes; hidden while null.
  final VoidCallback? onNotes;

  /// The exercise's newest note, as one line (read at the moment it
  /// matters: "Seat on 4").
  final String? latestNote;
  final ImageProvider? cover;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final lang = Localizations.localeOf(context).languageCode;
    final exercise = preview.exercise;
    final indexes = [
      for (final (i, s) in workout.draft.sets.indexed)
        if (s.exerciseId == exercise.id) i,
    ];
    // Warm-ups have no number: the sets and rounds are numbered without them.
    final warmups = [
      for (final i in indexes)
        if (workout.draft.sets[i].warmup) i,
    ];
    final counted = indexes.length - warmups.length;
    final total = counted > exercise.targetSets ? counted : exercise.targetSets;
    final nowSet = isNow ? workout.cursor?.setNumber : null;

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppDimens.xs,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AppDimens.sm2,
            children: [
              ExerciseThumb(
                exerciseId: exercise.id,
                size: AppDimens.exerciseThumbLarge,
                cover: cover,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.workoutExerciseOf(
                        number,
                        workout.day.exercises.length,
                      ),
                      style: AppTextStyles.caption.copyWith(
                        color: palette.trendUp,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      exercise.name.of(lang),
                      style: AppTextStyles.headline.copyWith(
                        color: palette.textPrimary,
                        height: 1.2,
                      ),
                    ),
                    Text(
                      exercise.name.other(lang),
                      style: AppTextStyles.caption.copyWith(
                        color: palette.textSecondary,
                      ),
                    ),
                    // Under the name: beside the picture it had no room
                    // on a small phone with large text.
                    SizedBox(height: AppDimens.xs),
                    if (preview.suggestion.trend != Trend.none)
                      AppBadge(
                        label: switch (preview.suggestion.trend) {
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
                        tone: switch (preview.suggestion.trend) {
                          Trend.up => AppTone.up,
                          Trend.keep => AppTone.keep,
                          Trend.down => AppTone.down,
                          Trend.firstTime => AppTone.fresh,
                          Trend.coach || Trend.none => AppTone.neutral,
                        },
                      ),
                  ],
                ),
              ),
              if (onNotes != null && !isNow)
                AppIconButton(
                  key: Key('note_${exercise.id}'),
                  icon: AdaptiveIcons.note(context),
                  tooltip: l10n.notesForExercise(exercise.name.of(lang)),
                  onPressed: onNotes!,
                  plain: true,
                ),
              if (onHowTo != null && !isNow)
                AppIconButton(
                  key: Key('how_to_${exercise.id}'),
                  icon: Icons.play_circle_outline,
                  tooltip: l10n.workoutHowToLabel(exercise.name.of(lang)),
                  onPressed: onHowTo!,
                  plain: true,
                ),
            ],
          ),
          if (workout.cursor?.supersetPartner != null)
            Row(
              spacing: AppDimens.xs,
              children: [
                Icon(
                  Icons.swap_vert,
                  size: MediaQuery.textScalerOf(context).scale(16),
                  color: Theme.of(context).colorScheme.primary,
                ),
                Flexible(
                  child: Text(
                    l10n.workoutSupersetLabel,
                    style: AppTextStyles.caption.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          if (preview.lastSets.isNotEmpty)
            Text(
              l10n.exerciseLast(setsText(l10n, exercise, preview.lastSets)),
              style: AppTextStyles.caption.copyWith(
                color: palette.textSecondary,
              ),
            ),
          // The coach's part comes before the member's own note.
          if (exercise.coachNote != null ||
              exercise.targetWeight != null ||
              exercise.targetRir != null)
            CoachCard(
              key: Key('coach_block_${exercise.id}'),
              note: exercise.coachNote,
              targetWeight: exercise.targetWeight,
              targetRir: exercise.targetRir,
              unit: exercise.unit,
              isCoachSpace: isCoachSpace,
              nested: true,
            ),
          if (latestNote != null)
            NoteLine(key: Key('note_line_${exercise.id}'), text: latestNote!),
          Wrap(
            spacing: AppDimens.xs + 2,
            children: _chips(l10n, exercise, indexes, total, nowSet),
          ),
          // The full button on the exercise being done; its superset
          // partner keeps it small, so both cards stay in view.
          if (isNow && (onHowTo != null || onNotes != null)) ...[
            SizedBox(height: AppDimens.xs),
            Row(
              spacing: AppDimens.sm,
              children: [
                if (onHowTo != null)
                  Expanded(
                    child: AppSecondaryButton(
                      key: Key('how_to_current_${exercise.id}'),
                      icon: Icons.play_circle_outline,
                      label: l10n.workoutHowTo,
                      onPressed: onHowTo,
                      // Side by side with Notes: one line each.
                      compact: true,
                    ),
                  ),
                if (onNotes != null)
                  Expanded(
                    child: AppSecondaryButton(
                      key: Key('note_current_${exercise.id}'),
                      icon: AdaptiveIcons.note(context),
                      label: l10n.notesTitle,
                      onPressed: onNotes,
                      compact: true,
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// The logged sets in the order done (warm-ups look pending and are not
  /// numbered), then the sets to do, up to [total].
  List<Widget> _chips(
    AppLocalizations l10n,
    Exercise exercise,
    List<int> indexes,
    int total,
    int? nowSet,
  ) {
    final chips = <Widget>[];
    var n = 0;
    var warmups = 0;
    for (final index in indexes) {
      final set = workout.draft.sets[index];
      if (set.warmup) {
        chips.add(_warmupChip(l10n, exercise, ++warmups, index));
      } else {
        n++;
        chips.add(
          exercise.isCardio
              ? _roundChip(l10n, exercise, n, index: index, isNow: false)
              : _setChip(l10n, exercise, n, index),
        );
      }
    }
    for (n++; n <= total; n++) {
      final isNow = n == nowSet;
      chips.add(
        exercise.isCardio
            ? _roundChip(l10n, exercise, n, index: null, isNow: isNow)
            : AppSetChip(
                label: isNow ? l10n.workoutSetChip(n) : '$n',
                state: isNow ? AppSetState.current : AppSetState.pending,
                semanticLabel: isNow
                    ? l10n.workoutSetNowLabel(n)
                    : l10n.workoutSetLaterLabel(n),
              ),
      );
    }
    return chips;
  }

  /// A logged set: "100×5", or "100×5, 3 left".
  Widget _setChip(AppLocalizations l10n, Exercise exercise, int n, int index) {
    final set = workout.draft.sets[index];
    final w = WorkoutFormat.weight(set.weight);
    final value = WorkoutFormat.set(set.weight, set.reps, exercise.unit);
    final spoken = switch (exercise.unit) {
      ExerciseUnit.kg => l10n.workoutSetDoneLabel(n, w, set.reps),
      ExerciseUnit.plate => l10n.workoutSetDonePlateLabel(n, w, set.reps),
      ExerciseUnit.reps => l10n.workoutSetDoneRepsLabel(n, set.reps),
      ExerciseUnit.seconds ||
      ExerciseUnit.cardio => l10n.workoutSetDoneSecondsLabel(n, set.reps),
    };
    final rir = set.rir;
    return AppSetChip(
      key: Key('set_chip_${exercise.id}_$n'),
      label: rir == null
          ? value
          : l10n.effortJoin(WorkoutFormat.ltr(value), effortShort(l10n, rir)),
      hasWords: rir != null,
      state: AppSetState.done,
      semanticLabel: rir == null
          ? spoken
          : l10n.effortJoin(spoken, effortSpoken(l10n, rir)),
      onTap: () => onEditSet(index),
    );
  }

  Widget _warmupChip(
    AppLocalizations l10n,
    Exercise exercise,
    int n,
    int index,
  ) {
    final set = workout.draft.sets[index];
    final w = WorkoutFormat.weight(set.weight);
    return AppSetChip(
      key: Key('warmup_chip_${exercise.id}_$n'),
      label: l10n.warmupChip(
        WorkoutFormat.ltr(
          WorkoutFormat.set(set.weight, set.reps, exercise.unit),
        ),
      ),
      hasWords: true,
      state: AppSetState.pending,
      semanticLabel: switch (exercise.unit) {
        ExerciseUnit.plate => l10n.warmupDonePlateLabel(w, set.reps),
        ExerciseUnit.reps => l10n.warmupDoneRepsLabel(set.reps),
        ExerciseUnit.seconds => l10n.warmupDoneSecondsLabel(set.reps),
        ExerciseUnit.kg ||
        ExerciseUnit.cardio => l10n.warmupDoneLabel(w, set.reps),
      },
      onTap: () => onEditSet(index),
    );
  }

  /// A cardio round's chip: its result when logged.
  Widget _roundChip(
    AppLocalizations l10n,
    Exercise exercise,
    int n, {
    required int? index,
    required bool isNow,
  }) {
    if (index == null) {
      return AppSetChip(
        label: isNow ? l10n.cardioRoundChip(n) : '$n',
        state: isNow ? AppSetState.current : AppSetState.pending,
        semanticLabel: isNow
            ? l10n.cardioRoundNow(n)
            : l10n.cardioRoundLater(n),
      );
    }
    final set = workout.draft.sets[index];
    final spoken = set.isCardio
        ? CardioFormat.spoken(
            l10n,
            secs: set.secs,
            meters: set.meters,
            inMeters: exercise.inMeters,
          )
        : l10n.cardioDone;
    return AppSetChip(
      key: Key('set_chip_${exercise.id}_$n'),
      label: CardioFormat.result(l10n, set, inMeters: exercise.inMeters),
      state: AppSetState.done,
      semanticLabel: l10n.cardioRoundDone(n, spoken),
      onTap: () => onEditSet(index),
    );
  }
}

class _CardioEdit {
  const new({this.secs, this.meters, this.delete = false});

  final int? secs;
  final int? meters;
  final bool delete;
}

/// Fixes a logged cardio round: the same two fields, save and delete.
class _EditRoundSheet extends StatefulWidget {
  const new({
    required this.round,
    required this.secs,
    required this.meters,
    required this.inMeters,
  });

  final int round;
  final int? secs;
  final int? meters;
  final bool inMeters;

  @override
  State<_EditRoundSheet> createState() => _EditRoundSheetState();
}

class _EditRoundSheetState extends State<_EditRoundSheet> {
  late int? _secs = widget.secs;
  late int? _meters = widget.meters;
  bool _confirmDelete = false;

  Future<void> _time() async {
    final secs = await showCardioTimeSheet(context, secs: _secs);
    if (secs != null && mounted) setState(() => _secs = secs);
  }

  Future<void> _distance() async {
    final meters = await showCardioDistanceSheet(
      context,
      meters: _meters,
      inMeters: widget.inMeters,
    );
    if (meters != null && mounted) setState(() => _meters = meters);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    return SingleChildScrollView(
      padding: EdgeInsetsDirectional.fromSTEB(
        AppDimens.md,
        0,
        AppDimens.md,
        AppDimens.lg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.sm2,
        children: [
          Semantics(
            header: true,
            child: Text(
              l10n.cardioEditRound(widget.round),
              style: AppTextStyles.title.copyWith(color: palette.textPrimary),
            ),
          ),
          CardioTiles(
            secs: _secs,
            meters: _meters,
            inMeters: widget.inMeters,
            onTime: () => unawaited(_time()),
            onDistance: () => unawaited(_distance()),
          ),
          AppPrimaryButton(
            key: const Key('edit_save'),
            label: l10n.workoutSave,
            onPressed: _secs == null && _meters == null
                ? null
                : () =>
                      Navigator.of(context)
                          .pop(_CardioEdit(secs: _secs, meters: _meters)),
          ),
          AppSecondaryButton(
            key: const Key('edit_delete'),
            icon: Icons.delete_outline,
            label: _confirmDelete
                ? l10n.workoutDeleteConfirm
                : l10n.workoutDeleteSet,
            onPressed: () {
              if (_confirmDelete) {
                Navigator.of(context).pop(const _CardioEdit(delete: true));
              } else {
                setState(() => _confirmDelete = true);
              }
            },
          ),
        ],
      ),
    );
  }
}

class _EditResult {
  const new({required this.weight, required this.reps, this.delete = false});

  final double weight;
  final int reps;
  final bool delete;
}

class _EditSetSheet extends StatefulWidget {
  const new({
    required this.setNumber,
    required this.warmup,
    required this.weight,
    required this.reps,
    required this.weightStep,
    required this.unit,
  });

  /// A warm-up has no set number.
  final bool warmup;

  final int setNumber;
  final double weight;
  final int reps;
  final double weightStep;
  final ExerciseUnit unit;

  @override
  State<_EditSetSheet> createState() => _EditSetSheetState();
}

class _EditSetSheetState extends State<_EditSetSheet> {
  late double _weight = widget.weight;
  late int _reps = widget.reps;
  bool _confirmDelete = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    return SingleChildScrollView(
      padding: EdgeInsetsDirectional.fromSTEB(
        AppDimens.md,
        0,
        AppDimens.md,
        AppDimens.lg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.sm2,
        children: [
          Semantics(
            header: true,
            child: Text(
              widget.warmup
                  ? l10n.warmupEdit
                  : l10n.workoutEditSet(widget.setNumber),
              style: AppTextStyles.title.copyWith(color: palette.textPrimary),
            ),
          ),
          SetSteppers(
            weight: _weight,
            reps: _reps,
            weightStep: widget.weightStep,
            unit: widget.unit,
            onWeight: (w) => setState(() => _weight = w),
            onReps: (r) => setState(() => _reps = r),
          ),
          AppPrimaryButton(
            key: const Key('edit_save'),
            label: l10n.workoutSave,
            onPressed: () =>
                Navigator.of(context)
                    .pop(_EditResult(weight: _weight, reps: _reps)),
          ),
          AppSecondaryButton(
            key: const Key('edit_delete'),
            icon: Icons.delete_outline,
            label: _confirmDelete
                ? l10n.workoutDeleteConfirm
                : l10n.workoutDeleteSet,
            onPressed: () {
              if (_confirmDelete) {
                Navigator.of(
                  context,
                ).pop(_EditResult(weight: _weight, reps: _reps, delete: true));
              } else {
                setState(() => _confirmDelete = true);
              }
            },
          ),
        ],
      ),
    );
  }
}

/// Confirmation and a short summary in one sheet: sets, volume, records.
class _FinishSheet extends StatelessWidget {
  const new({required this.workout});

  final ActiveWorkout workout;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final lang = Localizations.localeOf(context).languageCode;
    final summary = workout.summary;
    final left = workout.plannedSets - summary.sets;
    final names = {
      for (final e in workout.day.exercises) e.id: e.name.of(lang),
    };
    final units = {for (final e in workout.day.exercises) e.id: e.unit};
    final inMeters = {
      for (final e in workout.day.exercises)
        if (e.inMeters) e.id,
    };
    // Cardio takes the volume tile only when there is no weight volume.
    final cardioTile = summary.hasCardio && !summary.hasWeightVolume;
    final cardioTotal = [
      if (summary.cardioSecs > 0)
        CardioFormat.targetTime(l10n, summary.cardioSecs),
      if (summary.cardioMeters > 0)
        CardioFormat.distance(l10n, summary.cardioMeters, inMeters: false),
    ].join(' · ');

    Widget stat(String label, String value, {Color? color}) => Expanded(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: palette.fillSubtle,
          borderRadius: BorderRadius.circular(AppDimens.radiusMd),
        ),
        child: Padding(
          padding: EdgeInsets.all(AppDimens.sm2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Text(
                label,
                style: AppTextStyles.caption.copyWith(
                  color: palette.textSecondary,
                ),
              ),
              Directionality(
                textDirection: TextDirection.ltr,
                child: Text(
                  value,
                  style: AppTextStyles.numL.copyWith(
                    color: color ?? palette.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return SingleChildScrollView(
      padding: EdgeInsetsDirectional.fromSTEB(
        AppDimens.md,
        0,
        AppDimens.md,
        AppDimens.lg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.sm2,
        children: [
          Semantics(
            header: true,
            child: Text(
              left > 0
                  ? l10n.workoutSetsLeft(left)
                  : l10n.workoutDoneTitle(workout.day.name.of(lang)),
              textAlign: TextAlign.center,
              style: AppTextStyles.headline.copyWith(
                color: palette.textPrimary,
              ),
            ),
          ),
          Text(
            '${l10n.todayDayOf(workout.dayIndex + 1, workout.totalDays)} · '
            '${l10n.workoutMinutes(summary.duration.inMinutes)}',
            textAlign: TextAlign.center,
            style: AppTextStyles.caption.copyWith(color: palette.textSecondary),
          ),
          Row(
            spacing: AppDimens.sm,
            children: [
              stat(
                l10n.workoutStatSets,
                '${summary.sets}/${workout.plannedSets}',
              ),
              if (cardioTile)
                stat(
                  l10n.kindCardio,
                  summary.cardioSecs > 0
                      ? CardioFormat.clock(summary.cardioSecs)
                      : CardioFormat.distance(
                          l10n,
                          summary.cardioMeters,
                          inMeters: false,
                        ),
                )
              else
                stat(
                  l10n.workoutStatVolume,
                  WorkoutFormat.weight(summary.volume),
                ),
              stat(
                l10n.workoutStatRecords,
                '${summary.records.length}',
                color: summary.records.isEmpty ? null : palette.trendUp,
              ),
            ],
          ),
          if (summary.hasCardio && !cardioTile)
            Text(
              l10n.cardioTotal(cardioTotal),
              key: const Key('finish_cardio_total'),
              textAlign: TextAlign.center,
              style: AppTextStyles.body.copyWith(color: palette.textPrimary),
            ),
          if (workout.draft.cardioTimer != null)
            Text(
              l10n.cardioTimerNotLogged,
              key: const Key('finish_timer_not_logged'),
              textAlign: TextAlign.center,
              style: AppTextStyles.caption.copyWith(
                color: palette.textSecondary,
              ),
            ),
          for (final r in summary.records)
            _RecordLine(
              record: r,
              name: names[r.exerciseId] ?? r.exerciseId,
              unit: units[r.exerciseId] ?? ExerciseUnit.kg,
              inMeters: inMeters.contains(r.exerciseId),
            ),
          AppPrimaryButton(
            key: const Key('finish_confirm'),
            icon: Icons.flag,
            label: left > 0 ? l10n.workoutFinishAnyway : l10n.workoutFinish,
            onPressed: () => Navigator.of(context).pop(true),
          ),
          AppSecondaryButton(
            key: const Key('finish_keep_going'),
            label: l10n.workoutKeepGoing,
            onPressed: () => Navigator.of(context).pop(false),
          ),
        ],
      ),
    );
  }
}

/// "New record · Outdoor run · 5 km · 29:40". A cardio value is long, so it
/// moves under the name when both don't fit; a screen reader hears which
/// record it is.
class _RecordLine extends StatelessWidget {
  const new({
    required this.record,
    required this.name,
    required this.unit,
    required this.inMeters,
  });

  final PersonalRecord record;
  final String name;
  final ExerciseUnit unit;
  final bool inMeters;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final kind = switch (record.kind) {
      RecordKind.weight => null,
      RecordKind.longestDistance => l10n.cardioRecordDistance,
      RecordKind.fastestTime => l10n.cardioRecordFastest,
      RecordKind.longestTime => l10n.cardioRecordLongest,
    };
    final nameText = Text(
      name,
      style: AppTextStyles.body.copyWith(color: palette.textPrimary),
    );
    final value = Text(
      kind == null
          ? WorkoutFormat.ltr(
              WorkoutFormat.set(record.weight, record.reps, unit),
            )
          : CardioFormat.values(
                  l10n,
                  secs: record.secs,
                  meters: record.meters,
                  inMeters: inMeters,
                ) ??
                '',
      semanticsLabel: kind == null
          ? null
          : [
              kind,
              CardioFormat.spoken(
                l10n,
                secs: record.secs,
                meters: record.meters,
                inMeters: inMeters,
              ),
            ].join(', '),
      style: AppTextStyles.label.copyWith(color: palette.textPrimary),
    );
    return Row(
      spacing: AppDimens.sm,
      children: [
        AppBadge(label: l10n.workoutRecord, tone: AppTone.up),
        if (kind == null) ...[
          Expanded(child: nameText),
          value,
        ] else
          Expanded(
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: AppDimens.sm,
              runSpacing: AppDimens.xs,
              children: [nameText, value],
            ),
          ),
      ],
    );
  }
}

/// Calls [onHeight] after layout whenever [child]'s height changes.
class _ReportHeight extends StatefulWidget {
  const new({required this.child, this.onHeight});

  final Widget child;
  final ValueChanged<double>? onHeight;

  @override
  State<_ReportHeight> createState() => _ReportHeightState();
}

class _ReportHeightState extends State<_ReportHeight> {
  double? _last;

  @override
  Widget build(BuildContext context) {
    final onHeight = widget.onHeight;
    if (onHeight != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final h = mounted ? context.size?.height : null;
        if (h != null && h != _last) {
          _last = h;
          onHeight(h);
        }
      });
    }
    return widget.child;
  }
}
