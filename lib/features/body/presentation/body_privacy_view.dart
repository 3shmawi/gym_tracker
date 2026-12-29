import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/core/widgets/state_views.dart';
import 'package:gym_tracker/features/body/domain/entities/body_consent.dart';
import 'package:gym_tracker/l10n/l10n.dart';
import 'package:intl/intl.dart';

/// Settings → Privacy → Measurements and photos: each choice with its state
/// and date, a way to agree and a way to withdraw. Data and callbacks only.
class BodyPrivacyView extends StatelessWidget {
  const new({
    required this.state,
    required this.onRetry,
    required this.onAgree,
    required this.onWithdraw,
    this.unfinished = false,
    this.busy = false,
    super.key,
  });

  /// Data null: signed out.
  final AsyncValue<BodyConsent?> state;
  final VoidCallback onRetry;
  final ValueChanged<BodyConsentKind> onAgree;
  final ValueChanged<BodyConsentKind> onWithdraw;

  /// Photo files are still to be removed.
  final bool unfinished;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AppScaffold(
      title: l10n.bodyPrivacyTitle,
      padBottom: false,
      body: switch (state) {
        AsyncError(:final error) => ErrorView(
          failure: AppFailure.from(error),
          onRetry: onRetry,
        ),
        AsyncData(:final value?) => _content(context, value),
        AsyncData() => EmptyView(
          key: const Key('body_privacy_signed_out'),
          icon: AdaptiveIcons.privacy(context),
          message: l10n.bodyPrivacySignedOut,
        ),
        _ => const LoadingView(),
      },
    );
  }

  Widget _content(BuildContext context, BodyConsent consent) {
    final l10n = context.l10n;
    return ListView(
      padding: EdgeInsetsDirectional.fromSTEB(
        AppDimens.md,
        AppDimens.sm,
        AppDimens.md,
        AppDimens.md + context.bottomInset,
      ),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppDimens.sm2,
          children: [
            if (unfinished)
              AppBanner(
                key: const Key('body_privacy_unfinished'),
                icon: AdaptiveIcons.offline(context),
                text: l10n.bodyPrivacyUnfinished,
              ),
            _card(
              context,
              kind: BodyConsentKind.body,
              name: l10n.bodyPrivacyBody,
              choice: consent.body,
              onServer: consent.hasServerData,
              withdrawLabel: l10n.bodyPrivacyWithdrawBody,
            ),
            _card(
              context,
              kind: BodyConsentKind.photos,
              name: l10n.bodyPrivacyPhotos,
              choice: consent.photos,
              onServer: consent.serverPhotos > 0,
              withdrawLabel: l10n.bodyPrivacyWithdrawPhotos,
            ),
            if (busy) const LoadingView(size: LoadingSize.card),
          ],
        ),
      ],
    );
  }

  Widget _card(
    BuildContext context, {
    required BodyConsentKind kind,
    required String name,
    required BodyConsentChoice choice,
    required bool onServer,
    required String withdrawLabel,
  }) {
    final l10n = context.l10n;
    final palette = context.palette;
    final at = choice.at;
    final date = at == null
        ? ''
        : (DateFormat.yMMMd(
            Localizations.localeOf(context).toString(),
          )..useNativeDigits = false).format(at.toLocal());
    final status = choice.agreed
        ? l10n.bodyPrivacyAgreed(date)
        : choice.withdrawn
        ? l10n.bodyPrivacyWithdrawn(date)
        : l10n.bodyPrivacyNotAgreed;
    return AppCard(
      key: Key('body_privacy_${kind.wire}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.sm,
        children: [
          Semantics(
            header: true,
            child: Text(
              name,
              style: AppTextStyles.body.copyWith(
                color: palette.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Text(
            status,
            style: AppTextStyles.body.copyWith(color: palette.textSecondary),
          ),
          if (!choice.agreed)
            AppSecondaryButton(
              key: Key('body_privacy_agree_${kind.wire}'),
              label: l10n.bodyPrivacyAgree,
              onPressed: busy ? null : () => onAgree(kind),
            ),
          if (choice.agreed || onServer)
            AppDangerButton(
              key: Key('body_privacy_withdraw_${kind.wire}'),
              label: withdrawLabel,
              onPressed: busy ? null : () => onWithdraw(kind),
            ),
        ],
      ),
    );
  }
}
