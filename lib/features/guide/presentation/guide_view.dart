import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_action.dart';
import 'package:gym_tracker/features/guide/presentation/guide_consent.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// What the list under the search field shows.
enum GuideStatus {
  /// Still asking which actions this person can open.
  loading,

  /// That question failed ([GuideView.failure]); retry is offered.
  error,

  /// Nothing typed: the actions suggested for this screen.
  suggestions,

  /// Typed text that matched.
  results,

  /// Typed text that matched nothing.
  empty,
}

/// One action as the user reads it, in the app language.
class GuideItem {
  const new({required this.action, required this.title, required this.steps});

  final GuideAction action;
  final String title;
  final String steps;
}

/// The AI answer area, as the view needs it (no domain types).
sealed class GuideAiView {
  const new();

  /// Nothing asked yet.
  const factory idle() = _AiIdle;

  /// Waiting for the answer.
  const factory loading() = _AiLoading;

  /// An answer; [action] is the screen it points to, if any; [feedback] is
  /// `up` or `down` once rated.
  const factory answer({
    required String text,
    GuideItem? action,
    String? feedback,
  }) = GuideAiAnswerView;

  /// It failed; [failure] says why.
  const factory failed(AppFailure failure) = GuideAiFailedView;
}

class _AiIdle extends GuideAiView {
  const new();
}

class _AiLoading extends GuideAiView {
  const new();
}

class GuideAiAnswerView extends GuideAiView {
  const new({required this.text, this.action, this.feedback});

  final String text;
  final GuideItem? action;
  final String? feedback;
}

class GuideAiFailedView extends GuideAiView {
  const new(this.failure);

  final AppFailure failure;
}

/// The help sheet's content: a search field and a list of actions, each
/// with an Open button. Data and callbacks only.
class GuideView extends StatelessWidget {
  const new({
    required this.searchController,
    required this.status,
    required this.items,
    required this.onChanged,
    required this.onOpen,
    this.failure,
    this.onRetry,
    this.aiStatus = GuideAiStatus.hidden,
    this.ai = const GuideAiView.idle(),
    this.onAsk,
    this.onAnswerOpen,
    this.onFeedback,
    this.onAiRetry,
    super.key,
  });

  final TextEditingController searchController;
  final GuideStatus status;

  /// The suggestions or the results, depending on [status].
  final List<GuideItem> items;
  final AppFailure? failure;
  final ValueChanged<String> onChanged;
  final ValueChanged<GuideItem> onOpen;
  final VoidCallback? onRetry;

  /// Whether and why the AI part shows. [GuideAiStatus.hidden] is today's
  /// sheet: search only.
  final GuideAiStatus aiStatus;
  final GuideAiView ai;

  /// Ask the AI the typed question (the Ask button, or Send on the keyboard).
  final VoidCallback? onAsk;

  /// Open the screen the answer points to.
  final ValueChanged<GuideItem>? onAnswerOpen;

  /// Rate the answer: `up` or `down`.
  final ValueChanged<String>? onFeedback;
  final VoidCallback? onAiRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsetsDirectional.fromSTEB(
          AppDimens.md,
          0,
          AppDimens.md,
          AppDimens.md,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppDimens.sm2,
          children: [
            Semantics(
              header: true,
              child: Text(
                l10n.guideTitle,
                style: AppTextStyles.title.copyWith(color: palette.textPrimary),
              ),
            ),
            AppTextField(
              key: const Key('guide_search'),
              label: l10n.guideSearchHint,
              controller: searchController,
              maxLength: 300,
              // The limit is rarely near: the counter shows only close to it.
              counterFrom: 250,
              // Voice input is the keyboard's own mic: no speech package and
              // no microphone permission in the app.
              helper: aiStatus == GuideAiStatus.ready
                  ? l10n.guideVoiceTip
                  : null,
              textInputAction: aiStatus == GuideAiStatus.ready
                  ? TextInputAction.send
                  : TextInputAction.search,
              onChanged: onChanged,
              onSubmitted: aiStatus == GuideAiStatus.ready
                  ? (_) => onAsk?.call()
                  : null,
            ),
            ..._aiArea(context),
            ...switch (status) {
              GuideStatus.loading => const [
                LoadingView(size: LoadingSize.card),
              ],
              GuideStatus.error => [
                ErrorView(
                  failure: failure ?? const UnknownFailure(),
                  onRetry: onRetry,
                ),
              ],
              GuideStatus.empty => [
                EmptyView(
                  icon: Icons.search_off,
                  message: l10n.guideNoResults,
                  detail: l10n.guideNoResultsDetail,
                ),
              ],
              GuideStatus.suggestions => [
                Text(
                  l10n.guideSuggested,
                  style: AppTextStyles.label.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
                ..._cards(context),
              ],
              GuideStatus.results => _cards(context),
            },
          ],
        ),
      ),
    );
  }

  List<Widget> _aiArea(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    Widget note(String text) => Text(
      text,
      key: const Key('guide_ai_note'),
      style: AppTextStyles.label.copyWith(color: palette.textSecondary),
    );
    return switch (aiStatus) {
      GuideAiStatus.hidden => const [],
      GuideAiStatus.signedOut => [note(l10n.guideAiSignedOut)],
      GuideAiStatus.region => [note(l10n.guideAiRegion)],
      GuideAiStatus.offline => [note(l10n.guideAiOffline)],
      GuideAiStatus.declined => [note(l10n.guideAiDeclined)],
      GuideAiStatus.ready => [
        if (searchController.text.trim().isNotEmpty)
          AppPrimaryButton(
            key: const Key('guide_ask'),
            label: l10n.guideAsk,
            onPressed: ai is _AiLoading ? null : onAsk,
          ),
        ...switch (ai) {
          _AiIdle() => const <Widget>[],
          _AiLoading() => const [LoadingView(size: LoadingSize.card)],
          final GuideAiAnswerView a => [_answer(context, a)],
          GuideAiFailedView(:final failure) => [_failure(context, failure)],
        },
      ],
    };
  }

  Widget _failure(BuildContext context, AppFailure failure) {
    final retry = switch (failure) {
      GuideFailure(:final problem) =>
        problem == GuideProblem.busy || problem == GuideProblem.failed
            ? onAiRetry
            : null,
      _ => onAiRetry,
    };
    if (failure is! GuideFailure) {
      return ErrorView(failure: failure, onRetry: retry);
    }
    return Column(
      key: const Key('guide_ai_error'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppDimens.sm,
      children: [
        Text(
          failure.message(context.l10n),
          style: AppTextStyles.body.copyWith(
            color: context.palette.textSecondary,
          ),
        ),
        if (retry != null)
          AppSecondaryButton(
            key: const Key('guide_ai_retry'),
            label: context.l10n.retry,
            onPressed: retry,
          ),
      ],
    );
  }

  Widget _answer(BuildContext context, GuideAiAnswerView a) {
    final l10n = context.l10n;
    final palette = context.palette;
    final action = a.action;
    final rated = a.feedback != null;
    return AppCard(
      key: const Key('guide_ai_answer'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.sm,
        children: [
          Text(
            a.text,
            style: AppTextStyles.body.copyWith(color: palette.textPrimary),
          ),
          // The screen to open, as a compact row like the results.
          if (action != null)
            AppMenuRow(
              key: const Key('guide_ai_open'),
              icon: guideIconOf(context, action.action),
              label: action.title,
              onTap: () => onAnswerOpen?.call(action),
            ),
          Row(
            spacing: AppDimens.xs,
            children: [
              Expanded(
                child: Text(
                  l10n.guideAiDisclaimer,
                  style: AppTextStyles.label.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
              ),
              AppIconButton(
                key: const Key('guide_feedback_up'),
                icon: AdaptiveIcons.thumbUp(context),
                tooltip: l10n.guideAiFeedbackUp,
                onPressed: () {
                  if (!rated) onFeedback?.call('up');
                },
              ),
              AppIconButton(
                key: const Key('guide_feedback_down'),
                icon: AdaptiveIcons.thumbDown(context),
                tooltip: l10n.guideAiFeedbackDown,
                onPressed: () {
                  if (!rated) onFeedback?.call('down');
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// The actions as one list of compact rows (the Settings row layout):
  /// title, the steps as the detail line, a chevron; the whole row opens.
  List<Widget> _cards(BuildContext context) => [
    if (items.isNotEmpty)
      AppMenuCard(
        rows: [
          for (final item in items)
            KeyedSubtree(
              key: Key('guide_item_${item.action.name}'),
              child: AppMenuRow(
                key: Key('guide_open_${item.action.name}'),
                icon: guideIconOf(context, item.action),
                label: item.title,
                detail: item.steps,
                onTap: () => onOpen(item),
              ),
            ),
        ],
      ),
  ];
}

/// The icon of an action's row, from the app's icon set.
IconData guideIconOf(BuildContext context, GuideAction action) =>
    switch (action) {
      GuideAction.changePlan => AdaptiveIcons.edit(context),
      GuideAction.startWorkout => AdaptiveIcons.nextWorkout(context),
      GuideAction.seeProgress => AdaptiveIcons.chart(context),
      GuideAction.exerciseHistory => AdaptiveIcons.clock(context),
      GuideAction.howToExercise => AdaptiveIcons.video(context),
      GuideAction.browseLibrary => AdaptiveIcons.planList(context),
      GuideAction.writeNote => AdaptiveIcons.note(context),
      GuideAction.trackBody => AdaptiveIcons.body(context),
      GuideAction.backUp => AdaptiveIcons.cloudUpload(context),
      GuideAction.changeLanguage => AdaptiveIcons.language(context),
      GuideAction.changeTheme => AdaptiveIcons.theme(context),
      GuideAction.myProfile => AdaptiveIcons.person(context),
      GuideAction.gymNews => AdaptiveIcons.megaphone(context),
      GuideAction.gymCard => AdaptiveIcons.gymCard(context),
      GuideAction.joinGym => AdaptiveIcons.scanQr(context),
      GuideAction.moveGames => AdaptiveIcons.move(context),
      GuideAction.trackNutrition => AdaptiveIcons.nutrition(context),
      GuideAction.logEffort => AdaptiveIcons.nextWorkout(context),
    };
