import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// The one-time sheet "Before you start" (YouTube API Services Developer
/// Policies III.A: users agree to the privacy policy before using the app;
/// the terms bind them to YouTube's Terms of Service). New members agree on
/// the welcome screen instead. Pure UI.
///
/// Laid out like the home menu sheet: a header (icon + title), the text,
/// the four pages as rows in one menu card, then the button (all of it
/// scrolls on a small phone with large text; a pinned button half-covered
/// the last row there). The sheet
/// can't be swiped away, so it has no drag handle: the header keeps its own
/// space from the sheet's top edge.
class ConsentView extends StatelessWidget {
  const new({
    required this.onAgree,
    required this.onOpenPrivacy,
    required this.onOpenTerms,
    required this.onOpenYouTubeTerms,
    required this.onOpenGooglePrivacy,
    super.key,
  });

  final VoidCallback onAgree;
  final VoidCallback onOpenPrivacy;
  final VoidCallback onOpenTerms;
  final VoidCallback onOpenYouTubeTerms;
  final VoidCallback onOpenGooglePrivacy;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final primary = Theme.of(context).colorScheme.primary;
    final tile = AppDimens.scaled(44);
    final bottom = MediaQuery.paddingOf(context).bottom;
    return SingleChildScrollView(
      padding: EdgeInsetsDirectional.fromSTEB(
        AppDimens.md,
        AppDimens.lg,
        AppDimens.md,
        AppDimens.md + bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.md,
        children: [
          Row(
            spacing: AppDimens.sm2,
            children: [
              Container(
                width: tile,
                height: tile,
                decoration: BoxDecoration(
                  color: primary.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(AppDimens.radiusMd),
                ),
                child: Icon(
                  AdaptiveIcons.privacy(context),
                  size: AppDimens.iconMd,
                  color: primary,
                ),
              ),
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    l10n.consentTitle,
                    style: AppTextStyles.title.copyWith(
                      color: palette.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ],
          ),
          Text(
            l10n.consentBody,
            style: AppTextStyles.body.copyWith(color: palette.textSecondary),
          ),
          AppMenuCard(
            rows: [
              AppMenuRow(
                key: const Key('consent_privacy'),
                icon: AdaptiveIcons.privacy(context),
                label: l10n.legalPrivacy,
                onTap: onOpenPrivacy,
              ),
              AppMenuRow(
                key: const Key('consent_terms'),
                icon: AdaptiveIcons.terms(context),
                label: l10n.legalTerms,
                onTap: onOpenTerms,
              ),
              AppMenuRow(
                key: const Key('consent_youtube_terms'),
                icon: AdaptiveIcons.video(context),
                label: l10n.legalYouTubeTerms,
                onTap: onOpenYouTubeTerms,
              ),
              AppMenuRow(
                key: const Key('consent_google_privacy'),
                icon: AdaptiveIcons.web(context),
                label: l10n.legalGooglePrivacy,
                onTap: onOpenGooglePrivacy,
              ),
            ],
          ),
          SizedBox(height: AppDimens.xs),
          AppPrimaryButton(
            key: const Key('consent_agree'),
            label: l10n.consentAgree,
            onPressed: onAgree,
          ),
        ],
      ),
    );
  }
}
