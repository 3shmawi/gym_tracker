import 'package:flutter/material.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/workout/presentation/rest_alarm_sync.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// Shown at the first rest of a workout when "Rest over" can't reach the
/// member: notifications off, or (Android) "Alarms & reminders" off. True
/// when the member wants it fixed.
Future<bool> showRestAlertsSheet(
  BuildContext context,
  RestAlertPrompt prompt,
) async =>
    await showAppSheet<bool>(
      context: context,
      builder: (_) => RestAlertsSheet(prompt: prompt),
    ) ??
    false;

/// The sheet's content: why, then the fix / Not now.
class RestAlertsSheet extends StatelessWidget {
  const new({required this.prompt, super.key});

  final RestAlertPrompt prompt;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final off = prompt == RestAlertPrompt.off;
    return SingleChildScrollView(
      padding: EdgeInsetsDirectional.fromSTEB(
        AppDimens.md,
        0,
        AppDimens.md,
        AppDimens.lg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.sm2,
        children: [
          Semantics(
            header: true,
            child: Text(
              off ? l10n.restOffTitle : l10n.restOnTimeTitle,
              textAlign: TextAlign.center,
              style: AppTextStyles.title.copyWith(color: palette.textPrimary),
            ),
          ),
          Text(
            off ? l10n.restOffBody : l10n.restOnTimeBody,
            textAlign: TextAlign.center,
            style: AppTextStyles.body.copyWith(color: palette.textSecondary),
          ),
          AppPrimaryButton(
            key: const Key('rest_alerts_turn_on'),
            icon: Icons.alarm_on,
            label: off ? l10n.restOffTurnOn : l10n.restOnTimeOpen,
            onPressed: () => Navigator.of(context).pop(true),
          ),
          AppSecondaryButton(
            key: const Key('rest_alerts_later'),
            label: l10n.restOnTimeLater,
            onPressed: () => Navigator.of(context).pop(false),
          ),
        ],
      ),
    );
  }
}
