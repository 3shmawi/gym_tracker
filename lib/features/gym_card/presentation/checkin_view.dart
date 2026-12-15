import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/gym_card/presentation/checkin_controller.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// The answer after a scan (design board "AzmCheckin"): an orb, what
/// happened, and the way on. Pure UI.
///
/// "You're in" and the errors are different screens of the same shape. The
/// one action (`onPrimary`) is "Done" after a check-in, "Scan again" after a
/// wrong scan, "Show my card" when there is no internet; "Link my gym card"
/// when the card is not linked (`onLink`).
class CheckinResultView extends StatelessWidget {
  const new({
    required this.outcome,
    required this.onDone,
    required this.onScanAgain,
    required this.onShowCard,
    required this.onLink,
    super.key,
  });

  final CheckinOutcome outcome;

  /// Leave (after a check-in).
  final VoidCallback onDone;
  final VoidCallback onScanAgain;
  final VoidCallback onShowCard;
  final VoidCallback onLink;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final (icon, tone, title, body) = switch (outcome) {
      CheckinOutcome.inside => (
        AdaptiveIcons.check(context),
        AppOrbTone.primary,
        l10n.checkinInTitle,
        l10n.checkinInBody,
      ),
      CheckinOutcome.ended => (
        AdaptiveIcons.needsDesk(context),
        AppOrbTone.warning,
        l10n.checkinEndedTitle,
        l10n.checkinEndedBody,
      ),
      CheckinOutcome.alreadyIn => (
        AdaptiveIcons.check(context),
        AppOrbTone.primary,
        l10n.checkinAlreadyTitle,
        l10n.checkinAlreadyBody,
      ),
      CheckinOutcome.wrongCode => (
        AdaptiveIcons.wrongCode(context),
        AppOrbTone.error,
        l10n.checkinWrongTitle,
        l10n.checkinWrongBody,
      ),
      CheckinOutcome.notMember => (
        AdaptiveIcons.person(context),
        AppOrbTone.warning,
        l10n.checkinNotMemberTitle,
        l10n.checkinNotMemberBody,
      ),
      CheckinOutcome.notLinked => (
        AdaptiveIcons.gymCard(context),
        AppOrbTone.warning,
        l10n.checkinNotLinkedTitle,
        l10n.checkinNotLinkedBody,
      ),
      CheckinOutcome.tooMany => (
        AdaptiveIcons.needsDesk(context),
        AppOrbTone.warning,
        l10n.checkinTooManyTitle,
        l10n.checkinTooManyBody,
      ),
      CheckinOutcome.offline => (
        AdaptiveIcons.offline(context),
        AppOrbTone.warning,
        l10n.checkinOfflineTitle,
        l10n.checkinOfflineBody,
      ),
      CheckinOutcome.error => (
        AdaptiveIcons.needsDesk(context),
        AppOrbTone.error,
        l10n.checkinErrorTitle,
        l10n.checkinErrorBody,
      ),
    };
    final (primaryLabel, onPrimary) = switch (outcome) {
      CheckinOutcome.inside ||
      CheckinOutcome.ended ||
      CheckinOutcome.alreadyIn => (l10n.commonOk, onDone),
      CheckinOutcome.notLinked => (l10n.cardProfileLink, onLink),
      CheckinOutcome.offline ||
      CheckinOutcome.tooMany => (l10n.checkinShowCard, onShowCard),
      CheckinOutcome.wrongCode ||
      CheckinOutcome.notMember ||
      CheckinOutcome.error => (l10n.checkinScanAgain, onScanAgain),
    };
    return AppScaffold(
      title: l10n.checkinTitle,
      leading: AppIconButton(
        key: const Key('checkin_close'),
        icon: AdaptiveIcons.close(context),
        tooltip: l10n.commonClose,
        onPressed: onDone,
      ),
      padBottom: false,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: EdgeInsetsDirectional.symmetric(
                  horizontal: AppDimens.lg,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  spacing: AppDimens.sm2 + 2,
                  children: [
                    AppOrb(icon: icon, tone: tone),
                    Semantics(
                      header: true,
                      liveRegion: true,
                      child: Text(
                        title,
                        key: const Key('checkin_title'),
                        textAlign: TextAlign.center,
                        style: AppTextStyles.headline.copyWith(
                          color: palette.textPrimary,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: AppDimens.scaled(300),
                      ),
                      child: Text(
                        body,
                        textAlign: TextAlign.center,
                        style: AppTextStyles.body.copyWith(
                          color: palette.textSecondary,
                          fontSize: AppDimens.scaled(15),
                          height: 1.6,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                AppDimens.md,
                0,
                AppDimens.md,
                AppDimens.md,
              ),
              child: AppPrimaryButton(
                key: const Key('checkin_primary'),
                label: primaryLabel,
                onPressed: onPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
