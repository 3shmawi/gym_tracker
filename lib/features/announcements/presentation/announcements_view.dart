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
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:intl/intl.dart' show DateFormat;

/// The gym's news, newest first. Text is plain (no links are detected).
class AnnouncementsView extends StatelessWidget {
  const new({
    required this.state,
    required this.now,
    required this.onRetry,
    super.key,
  });

  final AsyncValue<NewsLoad> state;
  final DateTime now;
  final VoidCallback onRetry;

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
        AsyncData(:final value) when value.items.isEmpty => EmptyView(
          key: const Key('news_empty'),
          icon: AdaptiveIcons.megaphone(context),
          message: l10n.newsEmptyTitle,
          detail: l10n.newsEmptyBody,
        ),
        AsyncData(:final value) => _List(load: value, now: now),
      },
    );
  }
}

class _List extends StatelessWidget {
  const new({required this.load, required this.now});

  final NewsLoad load;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ListView(
      padding: EdgeInsetsDirectional.symmetric(horizontal: AppDimens.md),
      children: [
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
