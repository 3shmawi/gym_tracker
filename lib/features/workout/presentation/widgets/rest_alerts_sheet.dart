import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/workout/presentation/rest_alarm_sync.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// Shown at the first rest of a workout when "Rest over" can't reach the
/// member: notifications off, or (Android) "Alarms & reminders" off. True
/// when the member wants it fixed. On iOS the "off" sheet also says how to
/// let it through Focus (time-sensitive), which the app can't read.
Future<bool> showRestAlertsSheet(
  BuildContext context,
  RestAlertPrompt prompt,
) async {
  final ios = defaultTargetPlatform == TargetPlatform.iOS;
  return await showAppSheet<bool>(
        context: context,
        builder: (_) => RestAlertsSheet(prompt: prompt, focusHint: ios),
      ) ??
      false;
}

/// The sheet's content: why, then the fix / Not now.
class RestAlertsSheet extends StatelessWidget {
  const new({required this.prompt, this.focusHint = false, super.key});

  final RestAlertPrompt prompt;

  /// iOS: a line on allowing time-sensitive notifications in Focus (only
  /// with notifications off: that's when the member is setting them up).
  final bool focusHint;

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
          if (off && focusHint)
            Text(
              l10n.restFocusHint,
              key: const Key('rest_alerts_focus_hint'),
              textAlign: TextAlign.center,
              style: AppTextStyles.caption.copyWith(
                color: palette.textSecondary,
              ),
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
