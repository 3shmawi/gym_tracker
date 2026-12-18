import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/announcements/domain/entities/announcement.dart';
import 'package:gym_tracker/features/announcements/presentation/announcements_controller.dart';
import 'package:gym_tracker/features/announcements/presentation/news_push_controller.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:intl/intl.dart' show DateFormat;

/// What the top of the list says about notifications.
enum NewsPushPanel {
  /// Nothing: not in this build or on this phone, or the flag is off.
  none,

  /// "Get gym news as notifications".
  offer,

  /// "Notifications on · Turn off".
  on,
}

/// Which [NewsPushPanel] to show: the offer needs the flag and a phone that
/// can do push; a phone that has it on always gets the way to turn it off.
NewsPushPanel newsPushPanel({
  required bool flagOn,
  required bool available,
  required NewsPushState state,
}) {
  if (!available || state.enabled == null) return NewsPushPanel.none;
  if (state.enabled!) return NewsPushPanel.on;
  return flagOn ? NewsPushPanel.offer : NewsPushPanel.none;
}

/// The gym's news, newest first. Text is plain (no links are detected).
class AnnouncementsView extends StatelessWidget {
  const new({
    required this.state,
    required this.now,
    required this.onRetry,
    this.pushPanel = NewsPushPanel.none,
    this.pushBusy = false,
    this.pushNotice,
    this.onEnablePush,
    this.onDisablePush,
    this.onRefresh,
    super.key,
  });

  final AsyncValue<NewsLoad> state;

  /// Pull down to read the news again. Null: no pull-to-refresh.
  final Future<void> Function()? onRefresh;
  final DateTime now;
  final VoidCallback onRetry;
  final NewsPushPanel pushPanel;
  final bool pushBusy;
  final NewsPushNotice? pushNotice;
  final VoidCallback? onEnablePush;
  final VoidCallback? onDisablePush;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AppScaffold(
      title: l10n.newsTitle,
      padBottom: false,
      body: switch (state) {
        AsyncLoading() => const LoadingView(),
        AsyncError(:final error) => ErrorView(
          failure: AppFailure.from(error),
          onRetry: onRetry,
        ),
        AsyncData(:final value) when value.items.isEmpty => Column(
          children: [
            Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                AppDimens.md,
                AppDimens.sm,
                AppDimens.md,
                0,
              ),
              child: _PushPanel(
                panel: pushPanel,
                busy: pushBusy,
                notice: pushNotice,
                onEnable: onEnablePush,
                onDisable: onDisablePush,
              ),
            ),
            Expanded(
              child: AppRefreshable(
                onRefresh: onRefresh,
                fill: true,
                child: EmptyView(
                  key: const Key('news_empty'),
                  icon: AdaptiveIcons.megaphone(context),
                  message: l10n.newsEmptyTitle,
                  detail: l10n.newsEmptyBody,
                ),
              ),
            ),
          ],
        ),
        AsyncData(:final value) => AppRefreshable(
          onRefresh: onRefresh,
          child: _List(
            load: value,
            now: now,
            push: _PushPanel(
              panel: pushPanel,
              busy: pushBusy,
              notice: pushNotice,
              onEnable: onEnablePush,
              onDisable: onDisablePush,
            ),
          ),
        ),
      },
    );
  }
}

class _List extends StatelessWidget {
  const new({required this.load, required this.now, required this.push});

  final NewsLoad load;
  final DateTime now;
  final Widget push;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ListView(
      physics: AppRefreshable.physics,
      // The page runs to the bottom edge (padBottom: false): the last item
      // clears the home indicator.
      padding: EdgeInsetsDirectional.fromSTEB(
        AppDimens.md,
        AppDimens.sm,
        AppDimens.md,
        AppDimens.lg + context.bottomInset,
      ),
      children: [
        push,
        if (load.fromMemory) ...[
          AppBanner(
            key: const Key('news_offline'),
            icon: AdaptiveIcons.offline(context),
            tone: AppBannerTone.warning,
            text: l10n.newsOfflineNote,
          ),
          SizedBox(height: AppDimens.sm2),
        ],
        for (final item in load.items) ...[
          _Item(item: item, now: now),
          SizedBox(height: AppDimens.sm2),
        ],
        SizedBox(height: AppDimens.lg),
      ],
    );
  }
}

/// The offer to get the news as notifications, or the quiet line that says
/// they are on. Nothing at all when [panel] is none.
class _PushPanel extends StatelessWidget {
  const new({
    required this.panel,
    required this.busy,
    required this.notice,
    required this.onEnable,
    required this.onDisable,
  });

  final NewsPushPanel panel;
  final bool busy;
  final NewsPushNotice? notice;
  final VoidCallback? onEnable;
  final VoidCallback? onDisable;

  @override
  Widget build(BuildContext context) {
    if (panel == NewsPushPanel.none) return const SizedBox.shrink();
    final l10n = context.l10n;
    final palette = context.palette;
    if (panel == NewsPushPanel.on) {
      return Padding(
        padding: EdgeInsetsDirectional.only(bottom: AppDimens.sm2),
        child: Row(
          key: const Key('news_push_on'),
          spacing: AppDimens.xs,
          children: [
            ExcludeSemantics(
              child: Icon(
                AdaptiveIcons.bell(context),
                size: AppDimens.scaled(18),
                color: palette.textSecondary,
              ),
            ),
            Expanded(
              child: Text(
                l10n.newsPushOn,
                style: AppTextStyles.caption.copyWith(
                  color: palette.textSecondary,
                ),
              ),
            ),
            TextButton(
              key: const Key('news_push_off'),
              onPressed: busy ? null : onDisable,
              style: TextButton.styleFrom(
                minimumSize: const Size(
                  AppDimens.minTouchTarget,
                  AppDimens.minTouchTarget,
                ),
              ),
              child: Text(l10n.newsPushTurnOff),
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: EdgeInsetsDirectional.only(bottom: AppDimens.sm2),
      child: AppCard(
        key: const Key('news_push_offer'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: AppDimens.sm,
          children: [
            Text(
              l10n.newsPushOfferDetail,
              style: AppTextStyles.body.copyWith(color: palette.textPrimary),
            ),
            if (notice != null)
              AppBanner(
                key: const Key('news_push_notice'),
                icon: AdaptiveIcons.bell(context),
                tone: AppBannerTone.warning,
                text: notice == NewsPushNotice.denied
                    ? l10n.newsPushDenied
                    : l10n.newsPushFailed,
              ),
            AppSecondaryButton(
              key: const Key('news_push_enable'),
              label: l10n.newsPushOffer,
              icon: AdaptiveIcons.bell(context),
              onPressed: busy ? null : onEnable,
            ),
          ],
        ),
      ),
    );
  }
}

class _Item extends StatelessWidget {
  const new({required this.item, required this.now});

  final Announcement item;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AppCard(
      key: Key('news_${item.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppDimens.xs,
        children: [
          Semantics(
            header: true,
            child: Text(
              item.title,
              style: AppTextStyles.title.copyWith(
                color: palette.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Text(
            _when(context, item.createdAt.toLocal(), now),
            style: AppTextStyles.caption.copyWith(color: palette.textSecondary),
          ),
          SizedBox(height: AppDimens.xs),
          // Plain text: no link detection, no markup.
          Text(
            item.body,
            style: AppTextStyles.body.copyWith(color: palette.textPrimary),
          ),
        ],
      ),
    );
  }
}

/// "Today", "Yesterday", else "Dec 3" (with the year when it is another one).
String _when(BuildContext context, DateTime at, DateTime now) {
  final l10n = context.l10n;
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(at.year, at.month, at.day);
  final days = today.difference(day).inDays;
  if (days == 0) return l10n.newsToday;
  if (days == 1) return l10n.newsYesterday;
  final locale = l10n.localeName;
  return at.year == now.year
      ? DateFormat.MMMd(locale).format(at)
      : DateFormat.yMMMd(locale).format(at);
}
