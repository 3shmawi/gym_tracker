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

/// The consent screen (docs/designs/body_consent.md §3.2): the words, two
/// switches that start off, the age box, then Agree and "Not now" the same
/// size. All of it scrolls. Data and callbacks only.
class BodyConsentView extends StatelessWidget {
  const new({
    required this.state,
    required this.body,
    required this.photos,
    required this.age,
    required this.sending,
    required this.onBody,
    required this.onPhotos,
    required this.onAge,
    required this.onAgree,
    required this.onNotNow,
    required this.onDelete,
    required this.onPrivacy,
    required this.onRetry,
    this.failure,
    super.key,
  });

  final AsyncValue<BodyConsent?> state;
  final bool body;
  final bool photos;
  final bool age;
  final bool sending;

  /// Why Agree didn't go through.
  final AppFailure? failure;
  final ValueChanged<bool> onBody;
  final ValueChanged<bool> onPhotos;
  final ValueChanged<bool> onAge;
  final VoidCallback onAgree;
  final VoidCallback onNotNow;
  final VoidCallback onDelete;
  final VoidCallback onPrivacy;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => AppScaffold(
    padBottom: false,
    body: switch (state) {
      AsyncError(:final error) when _offline(error) => EmptyView(
        key: const Key('body_consent_offline'),
        icon: AdaptiveIcons.offline(context),
        message: context.l10n.bodyConsentOffline,
        action: AppSecondaryButton(
          key: const Key('body_consent_retry'),
          label: context.l10n.retry,
          onPressed: onRetry,
        ),
      ),
      AsyncError(:final error) => ErrorView(
        failure: AppFailure.from(error),
        onRetry: onRetry,
      ),
      AsyncData(:final value?) => _content(context, value),
      AsyncData() => ErrorView(
        failure: const UnauthorizedFailure(),
        onRetry: onRetry,
      ),
      _ => const LoadingView(),
    },
  );

  static bool _offline(Object error) =>
      error is NetworkFailure || error is TimeoutFailure;

  Widget _content(BuildContext context, BodyConsent consent) {
    final l10n = context.l10n;
    final palette = context.palette;
    final plain = AppTextStyles.body.copyWith(color: palette.textSecondary);
    final sections = [
      (l10n.bodyConsentKeepHeading, l10n.bodyConsentKeepText),
      (l10n.bodyConsentWhyHeading, l10n.bodyConsentWhyText),
      (l10n.bodyConsentWhoHeading, l10n.bodyConsentWhoText),
      (l10n.bodyConsentWhereHeading, l10n.bodyConsentWhereText),
      (l10n.bodyConsentLongHeading, l10n.bodyConsentLongText),
      (l10n.bodyConsentWithdrawHeading, l10n.bodyConsentWithdrawText),
    ];
    final canAgree = !sending && body && age;
    final canDelete =
        consent.hasServerData && !consent.body.agreed && !consent.photos.agreed;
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
            Semantics(
              header: true,
              child: Text(
                l10n.bodyConsentTitle,
                style: AppTextStyles.title.copyWith(color: palette.textPrimary),
              ),
            ),
            Text(l10n.bodyConsentIntro, style: plain),
            for (final (heading, text) in sections)
              Text.rich(
                TextSpan(
                  style: plain,
                  children: [
                    TextSpan(
                      text: '$heading ',
                      style: plain.copyWith(
                        color: palette.textPrimary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    TextSpan(text: text),
                  ],
                ),
              ),
            AppMenuCard(
              rows: [
                AppSwitchRow(
                  key: const Key('body_consent_body'),
                  label: l10n.bodyConsentKeepBody,
                  value: body,
                  onChanged: sending || consent.body.agreed ? null : onBody,
                ),
                AppSwitchRow(
                  key: const Key('body_consent_photos'),
                  label: l10n.bodyConsentKeepPhotos,
                  value: photos,
                  onChanged: sending || !body || consent.photos.agreed
                      ? null
                      : onPhotos,
                ),
                AppCheckRow(
                  key: const Key('body_consent_age'),
                  label: l10n.bodyConsentAge,
                  value: age,
                  onChanged: sending ? null : onAge,
                ),
              ],
            ),
            if (failure case final failure?)
              Semantics(
                liveRegion: true,
                child: Text(
                  failure.message(l10n),
                  key: const Key('body_consent_failure'),
                  style: AppTextStyles.body.copyWith(
                    color: palette.error,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            if (sending) const LoadingView(size: LoadingSize.card),
            AppPrimaryButton(
              key: const Key('body_consent_agree'),
              label: l10n.bodyConsentAgree,
              onPressed: canAgree ? onAgree : null,
            ),
            AppSecondaryButton(
              key: const Key('body_consent_not_now'),
              label: l10n.bodyConsentNotNow,
              onPressed: sending ? null : onNotNow,
            ),
            if (canDelete)
              AppDangerButton(
                key: const Key('body_consent_delete'),
                label: l10n.bodyConsentDelete,
                onPressed: sending ? null : onDelete,
              ),
            AppMenuCard(
              rows: [
                AppMenuRow(
                  key: const Key('body_consent_privacy'),
                  icon: AdaptiveIcons.privacy(context),
                  label: l10n.legalPrivacy,
                  onTap: onPrivacy,
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}
