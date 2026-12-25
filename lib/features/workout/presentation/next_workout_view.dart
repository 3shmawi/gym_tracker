import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_target.dart';
import 'package:gym_tracker/features/guide/presentation/guide_help_button.dart';
import 'package:gym_tracker/features/guide/presentation/guide_spotlight.dart';
import 'package:gym_tracker/features/workout/domain/entities/next_workout.dart';
import 'package:gym_tracker/features/workout/presentation/home_menu_sheet.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/done_today_card.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/exercise_preview_row.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/level_card.dart';
import 'package:gym_tracker/features/workout/presentation/widgets/train_again_sheet.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:intl/intl.dart';

/// The home screen: the workout waiting for the member. Data + callbacks
/// only; `NextWorkoutPage` wires it.
class NextWorkoutView extends StatelessWidget {
  const new({
    required this.state,
    required this.onRetry,
    required this.onUseTemplate,
    required this.onOpenSettings,
    required this.onChooseDay,
    this.onStart,
    this.inProgress = false,
    this.restEndsAt,
    this.now = DateTime.now,
    this.onOpenProgress,
    this.onOpenExercise,
    this.onOpenPlan,
    this.onOpenWorkspace,
    this.onBuildPlan,
    this.onEditDay,
    this.onJoinGym,
    this.onOpenAccount,
    this.accountUnread = false,
    this.onOpenMove,
    this.nutritionCard,
    this.onOpenNotes,
    this.onOpenHelp,
    this.helpDot = false,
    this.askLink,
    this.onNoteExercise,
    this.covers = const {},
    this.latestNotes = const {},
    this.onRefresh,
    this.isCoachSpace = true,
    super.key,
  });

  /// The active workspace is a coach's space (not a gym).
  final bool isCoachSpace;

  /// Pull down to ask the gym for the plan again (members of a gym). Null:
  /// no pull-to-refresh.
  final Future<void> Function()? onRefresh;

  /// Nutrition's card under the next workout; null hides it.
  final Widget? nutritionCard;

  /// Each exercise's newest note (by id), one line under it.
  final Map<String, String> latestNotes;

  /// The notes thread, ready to write (null: the `notes` flag is off).
  final VoidCallback? onOpenNotes;

  /// The help sheet (null: the `in_app_guide` flag is off).
  final VoidCallback? onOpenHelp;

  /// The "?" button shows the "new" dot.
  final bool helpDot;

  /// The "Not sure what to do? Ask" link under the no-plan message (null:
  /// none).
  final Widget? Function(String query, {required bool error})? askLink;

  /// Opens the notes sheet of an exercise done today ("Done today" card).
  /// Null: notes are off, the row opens the exercise's history instead.
  final void Function({
    required String exerciseId,
    required String dayId,
    required String name,
  })?
  onNoteExercise;

  /// The gym's picture of each exercise (by id); the others show their
  /// bundled drawing.
  final Map<String, ImageProvider> covers;

  /// null value: no plan yet.
  final AsyncValue<NextWorkout?> state;
  final VoidCallback onRetry;
  final VoidCallback onUseTemplate;
  final VoidCallback onOpenSettings;

  /// Opens the progress screen.
  final VoidCallback? onOpenProgress;

  /// Opens one exercise's history (its id).
  final ValueChanged<String>? onOpenExercise;

  /// The member picked which plan day (0-based) is next.
  final ValueChanged<int> onChooseDay;

  /// Hidden while null (the active workout isn't available yet).
  final VoidCallback? onStart;

  /// A workout is in progress: the button says "Continue workout" and goes
  /// straight back to it. (The floating workout pill is not on this screen.)
  final bool inProgress;

  /// When the rest of the workout in progress ends (null: not resting). The
  /// countdown shows above the button, since this screen has no pill.
  final DateTime? restEndsAt;
  final DateTime Function() now;

  /// Opens the plan editor ("Your plan", the list button on the bar).
  final VoidCallback? onOpenPlan;

  /// "Build your plan" on the no-plan screen: the editor with an empty plan.
  final VoidCallback? onBuildPlan;

  /// Opens a plan day in the editor (its id): "Add exercises" when the
  /// waiting day has none.
  final ValueChanged<String>? onEditDay;

  /// "Where are you training?": only for people with a gym account.
  final VoidCallback? onOpenWorkspace;

  /// "Join your gym": for people training alone (no gym account yet).
  final VoidCallback? onJoinGym;

  /// Opens My account (signed in to a gym); the menu row is hidden while null.
  final VoidCallback? onOpenAccount;

  /// Something new in My account (gym news, coach messages): a dot on its
  /// menu row.
  final bool accountUnread;

  /// Move games: the card under the level (not during a workout) and a
  /// menu row; `fromCard` says which, for analytics. Null: flag off.
  final void Function({required bool fromCard})? onOpenMove;

  List<HomeMenuEntry> _menuEntries(
    AppLocalizations l10n,
    BuildContext context,
  ) => [
    if (onOpenAccount != null)
      HomeMenuEntry(
        key: const Key('home_account_button'),
        icon: AdaptiveIcons.account(context),
        label: l10n.settingsMyAccount,
        detail: l10n.homeMenuAccountDetail,
        secondary: true,
        badgeLabel: accountUnread ? l10n.homeMenuAccountUnread : null,
        badgeKey: const Key('home_account_dot'),
        onTap: onOpenAccount!,
      ),
    if (onOpenWorkspace != null)
      HomeMenuEntry(
        key: const Key('home_workspace_button'),
        icon: AdaptiveIcons.swap(context),
        label: l10n.homeMenuWorkspace,
        detail: l10n.homeMenuWorkspaceDetail,
        secondary: true,
        onTap: onOpenWorkspace!,
      )
    else if (onJoinGym != null)
      HomeMenuEntry(
        key: const Key('home_join_gym_button'),
        icon: AdaptiveIcons.scanQr(context),
        label: l10n.settingsJoinGym,
        detail: l10n.homeMenuJoinGymDetail,
        secondary: true,
        onTap: onJoinGym!,
      ),
    if (onOpenPlan != null && state.value != null)
      HomeMenuEntry(
        key: const Key('home_plan_button'),
        icon: AdaptiveIcons.planList(context),
        label: l10n.planTitle,
        detail: l10n.homeMenuPlanDetail,
        onTap: onOpenPlan!,
      ),
    if (onOpenProgress != null)
      HomeMenuEntry(
        key: const Key('home_progress_button'),
        icon: AdaptiveIcons.chart(context),
        label: l10n.progressTitle,
        detail: l10n.homeMenuProgressDetail,
        onTap: onOpenProgress!,
      ),
    if (onOpenMove != null)
      HomeMenuEntry(
        key: const Key('home_move_button'),
        icon: AdaptiveIcons.move(context),
        label: l10n.homeMenuMove,
        detail: l10n.homeMenuMoveDetail,
        onTap: () => onOpenMove!(fromCard: false),
      ),
    HomeMenuEntry(
      key: const Key('home_settings_button'),
      icon: AdaptiveIcons.settings(context),
      label: l10n.settingsTitle,
      detail: l10n.homeMenuSettingsDetail,
      secondary: true,
      onTap: onOpenSettings,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final level = state.value?.level;
    return AppScaffold(
      title: l10n.todayTitle,
      padBottom: false,
      // The level in view every time home opens (owner, 2026-12-03); its
      // details are a tap away.
      titleWidget: level == null
          ? null
          : LevelBarTitle(title: l10n.todayTitle, progress: level),
      // One menu button instead of four icons: what a member needs is a
      // tap away and named, and a new destination is one more entry. Notes
      // are the exception (owner, 2026-12-02): writing one must be one tap.
      actions: [
        if (onOpenHelp != null)
          GuideHelpButton(
            key: const Key('home_help_button'),
            onPressed: onOpenHelp!,
            dot: helpDot,
          ),
        if (onOpenNotes != null) ...[
          AppIconButton(
            key: const Key('home_notes_button'),
            tooltip: l10n.notesHomeButton,
            icon: AdaptiveIcons.note(context),
            onPressed: onOpenNotes!,
          ),
          // The bar already spaces its actions: no extra gap (owner,
          // 2026-12-03).
        ],
        AppIconButton(
          key: const Key('home_menu_button'),
          tooltip: l10n.homeMenuTitle,
          icon: AdaptiveIcons.menu(context),
          onPressed: () =>
              unawaited(showHomeMenu(context, _menuEntries(l10n, context))),
        ),
      ],
      body: switch (state) {
        AsyncData(value: final next?) => _Workout(
          next: next,
          onStart: onStart,
          inProgress: inProgress,
          restEndsAt: restEndsAt,
          now: now,
          onChooseDay: onChooseDay,
          onOpenExercise: onOpenExercise,
          onEditDay: onEditDay,
          onNoteExercise: onNoteExercise,
          onOpenMove: inProgress || onOpenMove == null
              ? null
              : () => onOpenMove!(fromCard: true),
          nutritionCard: nutritionCard,
          covers: covers,
          latestNotes: latestNotes,
          onRefresh: onRefresh,
          isCoachSpace: isCoachSpace,
        ),
        AsyncData() => EmptyView(
          icon: Icons.fitness_center,
          message: l10n.todayNoPlan,
          help: askLink?.call(l10n.guideAskHomeEmpty, error: false),
          action: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: AppDimens.sm,
            children: [
              if (onBuildPlan != null)
                AppPrimaryButton(
                  key: const Key('build_plan_button'),
                  label: l10n.planBuild,
                  onPressed: onBuildPlan,
                ),
              if (onBuildPlan != null)
                AppSecondaryButton(
                  key: const Key('use_template_button'),
                  label: l10n.todayUseTemplate,
                  onPressed: onUseTemplate,
                )
              else
                AppPrimaryButton(
                  key: const Key('use_template_button'),
                  label: l10n.todayUseTemplate,
                  onPressed: onUseTemplate,
                ),
            ],
          ),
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

class _Workout extends StatelessWidget {
  const new({
    required this.next,
    required this.onStart,
    required this.onChooseDay,
    this.inProgress = false,
    this.restEndsAt,
    this.now = DateTime.now,
    this.onOpenExercise,
    this.onEditDay,
    this.onNoteExercise,
    this.onOpenMove,
    this.nutritionCard,
    this.covers = const {},
    this.latestNotes = const {},
    this.onRefresh,
    this.isCoachSpace = true,
  });

  final bool isCoachSpace;
  final Future<void> Function()? onRefresh;
  final NextWorkout next;

  /// The Move card (null: flag off, or a workout in progress).
  final VoidCallback? onOpenMove;
  final Widget? nutritionCard;
  final Map<String, String> latestNotes;
  final Map<String, ImageProvider> covers;
  final ValueChanged<String>? onEditDay;
  final void Function({
    required String exerciseId,
    required String dayId,
    required String name,
  })?
  onNoteExercise;
  final ValueChanged<String>? onOpenExercise;
  final VoidCallback? onStart;
  final bool inProgress;
  final DateTime? restEndsAt;
  final DateTime Function() now;
  final ValueChanged<int> onChooseDay;

  Future<void> _pickDay(BuildContext context) async {
    final l10n = context.l10n;
    final lang = Localizations.localeOf(context).languageCode;
    final picked = await showAppSheet<int>(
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
          children: [
            Semantics(
              header: true,
              child: Text(
                l10n.todayChooseDay,
                style: AppTextStyles.title.copyWith(
                  color: sheet.palette.textPrimary,
                ),
              ),
            ),
            SizedBox(height: AppDimens.xs),
            Text(
              l10n.todayChooseDayHint,
              style: AppTextStyles.caption.copyWith(
                color: sheet.palette.textSecondary,
              ),
            ),
            SizedBox(height: AppDimens.sm),
            for (final (i, day) in next.days.indexed)
              AppChoiceRow(
                key: Key('choose_day_$i'),
                label: l10n.todayDayN(i + 1),
                detail: day.name.of(lang),
                selected: i == next.dayIndex,
                onTap: () => Navigator.of(sheet).pop(i),
              ),
          ],
        ),
      ),
    );
    if (picked != null && picked != next.dayIndex) onChooseDay(picked);
  }

  /// Starts right away, or asks first when a workout was already finished
  /// today (a second session is allowed, never blocked). Going back to a
  /// workout in progress never asks: that was answered when it started.
  Future<void> _start(BuildContext context) async {
    if (inProgress || !next.trainedToday) return onStart?.call();
    if (await confirmTrainAgain(context)) onStart?.call();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final lang = Localizations.localeOf(context).languageCode;
    final waitingSince = next.waitingSince;
    final dayOf = l10n.todayDayOf(next.dayIndex + 1, next.totalDays);
    final empty = next.exercises.isEmpty;
    // A dock (start / add exercises) clears the home indicator itself; the
    // list does when there is none.
    final dock = empty ? onEditDay != null : onStart != null;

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
                AppDimens.md + (dock ? 0 : context.bottomInset),
              ),
              children: [
                if (waitingSince != null) ...[
                  AppCard(
                    child: Row(
                      spacing: AppDimens.sm2,
                      children: [
                        Icon(Icons.schedule, color: palette.trendDown),
                        Expanded(
                          child: Text(
                            l10n.todayWaiting(
                              DateFormat.EEEE(l10n.localeName)
                                  .format(waitingSince),
                            ),
                            style: AppTextStyles.body.copyWith(
                              color: palette.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(height: AppDimens.md),
                ],
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        dayOf,
                        style: AppTextStyles.label.copyWith(
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      key: const Key('change_day_button'),
                      onPressed: () => _pickDay(context),
                      icon: const Icon(Icons.swap_horiz),
                      label: Text(l10n.todayChangeDay),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(
                          AppDimens.minTouchTarget,
                          AppDimens.minTouchTarget,
                        ),
                        textStyle: AppTextStyles.label,
                      ),
                    ),
                  ],
                ),
                Semantics(
                  header: true,
                  child: Text(
                    next.day.name.of(lang),
                    style: AppTextStyles.display.copyWith(
                      color: palette.textPrimary,
                    ),
                  ),
                ),
                SizedBox(height: AppDimens.xs),
                Text(
                  l10n.todaySummary(next.exercises.length, next.day.totalSets),
                  style: AppTextStyles.caption.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
                SizedBox(height: AppDimens.sm2),
                AppSegmentedProgress(
                  total: next.totalDays,
                  current: next.dayIndex + 1,
                  semanticLabel: dayOf,
                ),
                SizedBox(height: AppDimens.md),
                // Under the waiting day's header (the next workout reads
                // first), above its exercise list.
                if (next.doneToday.isNotEmpty) ...[
                  DoneTodayCard(
                    sessions: next.doneToday,
                    latestNotes: latestNotes,
                    onOpenExercise: onOpenExercise,
                    onNoteExercise: onNoteExercise,
                  ),
                  SizedBox(height: AppDimens.md),
                ],
                if (empty)
                  AppCard(
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: AppDimens.sm),
                      child: Column(
                        spacing: AppDimens.xs,
                        children: [
                          Icon(
                            Icons.format_list_bulleted,
                            color: palette.textSecondary,
                          ),
                          Text(
                            l10n.todayDayEmptyTitle,
                            textAlign: TextAlign.center,
                            style: AppTextStyles.title.copyWith(
                              color: palette.textPrimary,
                            ),
                          ),
                          Text(
                            l10n.todayDayEmptyBody,
                            textAlign: TextAlign.center,
                            style: AppTextStyles.caption.copyWith(
                              color: palette.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  AppCard(
                    child: Column(
                      children: [
                        for (final (i, preview) in next.exercises.indexed) ...[
                          if (i > 0)
                            Divider(height: 1, color: palette.fillSubtle),
                          ExercisePreviewRow(
                            number: i + 1,
                            preview: preview,
                            isCoachSpace: isCoachSpace,
                            cover: covers[preview.exercise.id],
                            note: latestNotes[preview.exercise.id],
                            onTap: onOpenExercise == null
                                ? null
                                : () => onOpenExercise!(preview.exercise.id),
                          ),
                        ],
                      ],
                    ),
                  ),
                if (nutritionCard != null) ...[
                  SizedBox(height: AppDimens.md),
                  nutritionCard!,
                ],
                if (onOpenMove != null) ...[
                  SizedBox(height: AppDimens.md),
                  _MoveCard(onTap: onOpenMove!),
                ],
              ],
            ),
          ),
        ),
        if (empty && onEditDay != null)
          SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                AppDimens.md,
                AppDimens.sm,
                AppDimens.md,
                AppDimens.md,
              ),
              child: AppPrimaryButton(
                key: const Key('home_add_exercises'),
                label: l10n.todayAddExercises,
                icon: Icons.add,
                onPressed: () => onEditDay!(next.day.id),
              ),
            ),
          )
        else if (onStart != null && !empty)
          SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                AppDimens.md,
                AppDimens.sm,
                AppDimens.md,
                AppDimens.md,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: AppDimens.sm,
                children: [
                  if (inProgress && restEndsAt != null)
                    HomeRestLine(endsAt: restEndsAt!, now: now),
                  GuideTargetMarker(
                    target: GuideTarget.homeStart,
                    child: AppPrimaryButton(
                      key: const Key('home_start_button'),
                      label: inProgress ? l10n.todayContinue : l10n.todayStart,
                      icon: Icons.play_arrow_rounded,
                      onPressed: () => _start(context),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// The rest of the workout in progress, counting down above the home
/// screen's Continue button; "Rest is over" once it has run out. Only this
/// line repaints, once a second, and only while a rest is running.
class HomeRestLine extends StatefulWidget {
  const new({required this.endsAt, required this.now, super.key});

  final DateTime endsAt;
  final DateTime Function() now;

  @override
  State<HomeRestLine> createState() => _HomeRestLineState();
}

class _HomeRestLineState extends State<HomeRestLine> {
  Timer? _tick;

  int get _left =>
      (widget.endsAt.difference(widget.now()).inMilliseconds / 1000)
          .ceil()
          .clamp(0, 5999);

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(HomeRestLine old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (_left > 0) {
      _tick ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() {});
        if (_left == 0) _stop();
      });
    } else {
      _stop();
    }
  }

  void _stop() {
    _tick?.cancel();
    _tick = null;
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final left = _left;
    final clock = '${left ~/ 60}:${(left % 60).toString().padLeft(2, '0')}';
    return Text(
      left > 0 ? l10n.todayRest(clock) : l10n.todayRestOver,
      key: const Key('home_rest_line'),
      textAlign: TextAlign.center,
      style: AppTextStyles.label.copyWith(
        color: palette.textPrimary,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

/// "Move · Push-up game" under the level (design board 1.1).
class _MoveCard extends StatelessWidget {
  const new({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    return Semantics(
      button: true,
      label: '${l10n.todayMoveTitle}. ${l10n.todayMoveBody}',
      excludeSemantics: true,
      child: AppCard(
        child: InkWell(
          key: const Key('home_move_card'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppDimens.radiusLg),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: AppDimens.minTouchTarget,
            ),
            child: Row(
              spacing: AppDimens.sm2,
              children: [
                Container(
                  width: AppDimens.scaled(52),
                  height: AppDimens.scaled(52),
                  decoration: BoxDecoration(
                    color: palette.brandTint,
                    borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                  ),
                  child: Icon(
                    Icons.sports_gymnastics,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.todayMoveLabel,
                        style: AppTextStyles.caption.copyWith(
                          color: Theme.of(context).colorScheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        l10n.todayMoveTitle,
                        style: AppTextStyles.title.copyWith(
                          color: palette.textPrimary,
                        ),
                      ),
                      Text(
                        l10n.todayMoveBody,
                        style: AppTextStyles.caption.copyWith(
                          color: palette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, color: palette.textSecondary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
