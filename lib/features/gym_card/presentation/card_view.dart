import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart'
    show AsyncData, AsyncError, AsyncLoading, AsyncValue;
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_colors.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/gym_card.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:intl/intl.dart' show Bidi, DateFormat;

/// The requests a member can make from the card (docs/features/
/// member_requests.md): each button shows only when its callback is set.
class CardRequestActions {
  const new({required this.onMyRequests, this.onRenew, this.onFreeze});

  /// "Renew by transfer": null when the gym does not take it.
  final VoidCallback? onRenew;

  /// "Ask to freeze": null when the gym does not take it.
  final VoidCallback? onFreeze;
  final VoidCallback onMyRequests;
}

/// The member's gym card (design board "AzmCard"): the name, the status, the
/// barcode as Code 128 and as a QR (both on white, for the desk's scanner),
/// the subscription and two buttons. Pure UI: the data and what to do with
/// it come in; [now] is passed so the days left (and the screenshots) are
/// stable.
///
/// A copy from the phone says so (the offline note) and keeps working.
class GymCardView extends StatelessWidget {
  const new({
    required this.state,
    required this.gymName,
    required this.now,
    required this.onRetry,
    required this.onCheckIn,
    required this.onUnlink,
    required this.onLink,
    this.needsEmail = false,
    this.onOpenAccount,
    this.requests,
    this.onRefresh,
    super.key,
  });

  final AsyncValue<CardLoad> state;

  /// Pull down to read the card again. Null: no pull-to-refresh.
  final Future<void> Function()? onRefresh;
  final String gymName;
  final DateTime now;
  final VoidCallback onRetry;
  final VoidCallback onCheckIn;
  final VoidCallback onUnlink;

  /// "Link my gym card" on the empty state.
  final VoidCallback onLink;

  /// The account has no email: a card cannot be linked yet.
  final bool needsEmail;
  final VoidCallback? onOpenAccount;

  /// Renew, freeze and My requests (the `gym_requests` flag and the gym's
  /// switches). Null: none of them shows.
  final CardRequestActions? requests;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AppScaffold(
      title: l10n.cardTitle,
      padBottom: false,
      body: switch (state) {
        AsyncLoading() => const LoadingView(),
        AsyncError(:final error) => ErrorView(
          failure: AppFailure.from(error),
          onRetry: onRetry,
        ),
        AsyncData(:final value) when value.card != null => _Linked(
          card: value.card!,
          load: value,
          gymName: gymName,
          now: now,
          onCheckIn: onCheckIn,
          onUnlink: onUnlink,
          requests: requests,
          onRefresh: onRefresh,
        ),
        AsyncData() =>
          needsEmail
              ? _NeedsEmail(onOpenAccount: onOpenAccount)
              : AppRefreshable(
                  onRefresh: onRefresh,
                  fill: true,
                  child: EmptyView(
                    key: const Key('card_empty'),
                    icon: AdaptiveIcons.gymCard(context),
                    message: l10n.cardEmptyTitle,
                    detail: l10n.cardEmptyBody,
                    action: AppPrimaryButton(
                      key: const Key('card_link'),
                      label: l10n.cardProfileLink,
                      onPressed: onLink,
                    ),
                  ),
                ),
      },
    );
  }
}

class _NeedsEmail extends StatelessWidget {
  const new({required this.onOpenAccount});

  final VoidCallback? onOpenAccount;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return EmptyView(
      key: const Key('card_needs_email'),
      icon: AdaptiveIcons.person(context),
      message: l10n.cardNeedsEmailTitle,
      detail: l10n.cardNeedsEmailBody,
      action: onOpenAccount == null
          ? null
          : AppPrimaryButton(
              key: const Key('card_open_account'),
              label: l10n.cardNeedsEmailAction,
              onPressed: onOpenAccount,
            ),
    );
  }
}

class _Linked extends StatelessWidget {
  const new({
    required this.card,
    required this.load,
    required this.gymName,
    required this.now,
    required this.onCheckIn,
    required this.onUnlink,
    required this.requests,
    required this.onRefresh,
  });

  final Future<void> Function()? onRefresh;
  final GymCard card;
  final CardLoad load;
  final String gymName;
  final DateTime now;
  final VoidCallback onCheckIn;
  final VoidCallback onUnlink;
  final CardRequestActions? requests;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final locale = l10n.localeName;
    final stamp = (card.asOf ?? load.savedAt)?.toLocal();
    final stampText = stamp == null
        ? null
        : DateFormat.MMMd(locale).add_jm().format(stamp);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: AppRefreshable(
            onRefresh: onRefresh,
            child: ListView(
              physics: AppRefreshable.physics,
              padding: EdgeInsetsDirectional.symmetric(
                horizontal: AppDimens.md,
              ),
              children: [
                if (load.fromCache) ...[
                  AppBanner(
                    key: const Key('card_offline'),
                    icon: AdaptiveIcons.offline(context),
                    tone: AppBannerTone.warning,
                    text: l10n.cardOfflineNote(stampText ?? '—'),
                  ),
                  SizedBox(height: AppDimens.sm2),
                ],
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: AppDimens.sm2,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            gymName,
                            style: AppTextStyles.caption.copyWith(
                              color: palette.textSecondary,
                            ),
                          ),
                          Semantics(
                            header: true,
                            child: Text(
                              card.name,
                              key: const Key('card_name'),
                              style: AppTextStyles.headline.copyWith(
                                color: palette.textPrimary,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    _StatusChip(status: card.status),
                  ],
                ),
                SizedBox(height: AppDimens.sm2),
                _Codes(card: card),
                SizedBox(height: AppDimens.sm),
                Text(
                  l10n.cardShowAtDoor,
                  textAlign: TextAlign.center,
                  style: AppTextStyles.caption.copyWith(
                    color: palette.textSecondary,
                  ),
                ),
                SizedBox(height: AppDimens.sm2),
                _Subscription(card: card, now: now, stampText: stampText),
                if (requests != null) ...[
                  SizedBox(height: AppDimens.sm2),
                  _Requests(actions: requests!),
                ],
                SizedBox(height: AppDimens.md),
              ],
            ),
          ),
        ),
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
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: AppDimens.sm2 - 2,
              children: [
                AppPrimaryButton(
                  key: const Key('card_check_in'),
                  icon: AdaptiveIcons.checkIn(context),
                  label: l10n.cardCheckIn,
                  onPressed: onCheckIn,
                ),
                AppDangerButton(
                  key: const Key('card_unlink'),
                  style: AppDangerStyle.outlined,
                  icon: AdaptiveIcons.unlink(context),
                  label: l10n.cardUnlink,
                  onPressed: onUnlink,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Renew by transfer, Ask to freeze and My requests.
class _Requests extends StatelessWidget {
  const new({required this.actions});

  final CardRequestActions actions;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AppCard(
      key: const Key('card_requests'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.sm,
        children: [
          AppSectionLabel(l10n.reqSectionTitle),
          if (actions.onRenew != null)
            AppSecondaryButton(
              key: const Key('card_renew'),
              icon: AdaptiveIcons.renew(context),
              label: l10n.reqRenewButton,
              onPressed: actions.onRenew,
            ),
          if (actions.onFreeze != null)
            AppSecondaryButton(
              key: const Key('card_freeze'),
              icon: AdaptiveIcons.freeze(context),
              label: l10n.reqFreezeButton,
              onPressed: actions.onFreeze,
            ),
          AppSecondaryButton(
            key: const Key('card_my_requests'),
            icon: AdaptiveIcons.requests(context),
            label: l10n.reqMyRequests,
            onPressed: actions.onMyRequests,
          ),
        ],
      ),
    );
  }
}

/// "Active", "Ended"… in the status colours.
class _StatusChip extends StatelessWidget {
  const new({required this.status});

  final CardStatus status;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AppBadge(
      key: const Key('card_status'),
      label: cardStatusLabel(l10n, status),
      tone: switch (status) {
        CardStatus.active => AppTone.up,
        CardStatus.frozen => AppTone.keep,
        CardStatus.notStarted => AppTone.fresh,
        CardStatus.expired || CardStatus.noSessions => AppTone.down,
        CardStatus.none => AppTone.neutral,
      },
    );
  }
}

/// The status in words.
String cardStatusLabel(AppLocalizations l10n, CardStatus status) =>
    switch (status) {
      CardStatus.active => l10n.cardStatusActive,
      CardStatus.expired => l10n.cardStatusExpired,
      CardStatus.frozen => l10n.cardStatusFrozen,
      CardStatus.notStarted => l10n.cardStatusNotStarted,
      CardStatus.noSessions => l10n.cardStatusNoSessions,
      CardStatus.none => l10n.cardStatusNone,
    };

/// Code 128 and QR of the card's barcode, on white (dark on light in both
/// themes: the desk's 2D imager reads a phone screen like that).
class _Codes extends StatelessWidget {
  const new({required this.card});

  final GymCard card;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final qr = AppDimens.scaled(176);
    return AppCard(
      child: ColoredBox(
        color: AppColors.scanSurface,
        child: Padding(
          padding: EdgeInsets.all(AppDimens.md),
          child: Column(
            spacing: AppDimens.md,
            children: [
              if (card.barcodeIsAscii)
                Semantics(
                  image: true,
                  label: l10n.cardBarcodeLabel,
                  child: ExcludeSemantics(
                    child: BarcodeWidget(
                      key: const Key('card_code128'),
                      barcode: Barcode.code128(),
                      data: card.barcode,
                      backgroundColor: AppColors.scanSurface,
                      height: AppDimens.scaled(88),
                      style: AppTextStyles.caption.copyWith(
                        color: AppColors.scanInk,
                        fontWeight: FontWeight.w600,
                      ),
                      errorBuilder: (context, error) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              Semantics(
                image: true,
                label: l10n.cardQrLabel,
                child: ExcludeSemantics(
                  child: BarcodeWidget(
                    key: const Key('card_qr'),
                    barcode: Barcode.qrCode(),
                    data: card.barcode,
                    backgroundColor: AppColors.scanSurface,
                    drawText: false,
                    width: qr,
                    height: qr,
                    errorBuilder: (context, error) => const SizedBox.shrink(),
                  ),
                ),
              ),
              // Not in a Code 128: the value in text, for the desk to type.
              if (!card.barcodeIsAscii)
                Text(
                  card.barcode,
                  style: AppTextStyles.caption.copyWith(
                    color: AppColors.scanInk,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Subscription extends StatelessWidget {
  const new({required this.card, required this.now, required this.stampText});

  final GymCard card;
  final DateTime now;
  final String? stampText;

  /// Whole days from today to the last day (0 on the last day).
  static int daysLeft(DateTime end, DateTime now) {
    final today = DateTime.utc(now.year, now.month, now.day);
    final last = DateTime.utc(end.year, end.month, end.day);
    return last.difference(today).inDays;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final locale = l10n.localeName;
    final end = card.endDate;
    final left = end == null ? null : daysLeft(end, now);
    final sessions = card.sessionsLeft;
    final rows = <Widget>[
      if (card.packageName != null)
        _Row(
          label: l10n.cardPackageLabel,
          value: card.packageName!,
          valueKey: const Key('card_package'),
          // The package is the gym's own text: "3 months" in the Arabic
          // app must not read "months 3".
          ownDirection: true,
        ),
      if (end != null)
        _Row(
          label: l10n.cardEndsOn(DateFormat.yMMMd(locale).format(end)),
          value: left != null && left >= 0 ? l10n.cardDaysLeft(left) : '',
          valueKey: const Key('card_days_left'),
        ),
      if (sessions != null)
        _Row(
          label: l10n.cardSessionsLabel,
          value: l10n.cardSessionsLeft(sessions),
          valueKey: const Key('card_sessions'),
        ),
    ];
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.sm,
        children: [
          ...rows,
          Text(
            stampText == null
                ? l10n.cardNeverSynced
                : l10n.cardAsOf(stampText!),
            key: const Key('card_as_of'),
            style: AppTextStyles.caption.copyWith(color: palette.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const new({
    required this.label,
    required this.value,
    required this.valueKey,
    this.ownDirection = false,
  });

  final String label;
  final String value;
  final Key valueKey;

  /// Read the value in the direction of its own letters, not the app's.
  final bool ownDirection;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: AppDimens.sm2,
      children: [
        Expanded(
          child: Text(
            label,
            style: AppTextStyles.body.copyWith(color: palette.textSecondary),
          ),
        ),
        if (value.isNotEmpty)
          Flexible(
            child: Text(
              value,
              key: valueKey,
              textDirection: ownDirection
                  ? (Bidi.detectRtlDirectionality(value)
                        ? TextDirection.rtl
                        : TextDirection.ltr)
                  : null,
              textAlign: TextAlign.end,
              style: AppTextStyles.body.copyWith(
                color: palette.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
      ],
    );
  }
}
