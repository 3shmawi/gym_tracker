import 'package:flutter/material.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// The "?" button of a screen's top bar: opens the help sheet. [dot] adds a
/// "new" dot for the first app starts (spoken too, not colour only).
class GuideHelpButton extends StatelessWidget {
  const new({required this.onPressed, this.dot = false, super.key});

  final VoidCallback onPressed;
  final bool dot;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AppIconButton(
      tooltip: dot
          ? '${l10n.guideTitle}, ${l10n.guideNewHint}'
          : l10n.guideTitle,
      icon: AdaptiveIcons.help(context),
      onPressed: onPressed,
      dot: dot,
    );
  }
}
