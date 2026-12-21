import 'package:flutter/material.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_action.dart';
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
              textInputAction: TextInputAction.search,
              onChanged: onChanged,
            ),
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

  List<Widget> _cards(BuildContext context) => [
    for (final item in items)
      AppCard(
        key: Key('guide_item_${item.action.name}'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppDimens.sm,
          children: [
            Text(
              item.title,
              style: AppTextStyles.title.copyWith(
                color: context.palette.textPrimary,
              ),
            ),
            Text(
              item.steps,
              style: AppTextStyles.body.copyWith(
                color: context.palette.textSecondary,
              ),
            ),
            AppSecondaryButton(
              key: Key('guide_open_${item.action.name}'),
              label: context.l10n.guideOpen,
              onPressed: () => onOpen(item),
            ),
          ],
        ),
      ),
  ];
}
