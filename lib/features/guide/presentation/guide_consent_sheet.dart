import 'package:flutter/material.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// Asks before the first question goes to the AI guide (Apple 5.1.2(i)):
/// what is sent, to whom, and that people at Google may read it. `true` =
/// Allow, `false` = Not now, `null` = dismissed (nothing is stored).
Future<bool?> showGuideConsentSheet(BuildContext context) => showAppSheet<bool>(
  context: context,
  builder: (sheet) => GuideConsentView(
    onAllow: () => Navigator.of(sheet).pop(true),
    onNotNow: () => Navigator.of(sheet).pop(false),
  ),
);

/// The consent sheet's content. Callbacks only.
class GuideConsentView extends StatelessWidget {
  const new({required this.onAllow, required this.onNotNow, super.key});

  final VoidCallback onAllow;
  final VoidCallback onNotNow;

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
                l10n.guideConsentTitle,
                style: AppTextStyles.title.copyWith(color: palette.textPrimary),
              ),
            ),
            Text(
              l10n.guideConsentBody,
              style: AppTextStyles.body.copyWith(color: palette.textSecondary),
            ),
            AppPrimaryButton(
              key: const Key('guide_consent_allow'),
              label: l10n.guideConsentAllow,
              onPressed: onAllow,
            ),
            AppSecondaryButton(
              key: const Key('guide_consent_not_now'),
              label: l10n.guideConsentNotNow,
              onPressed: onNotNow,
            ),
          ],
        ),
      ),
    );
  }
}
