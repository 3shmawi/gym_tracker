import 'package:flutter/material.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// "Let {gym} see and add your measurements" with a switch, on the Body
/// screen and on the gym profile. The switch moves at once; [onChanged]
/// returns whether the account took it, and when not the switch goes back
/// (the caller says why).
class BodyShareCard extends StatefulWidget {
  const new({
    required this.gymName,
    required this.initials,
    required this.on,
    required this.onChanged,
    this.logo,
    this.color,
    super.key,
  });

  final String gymName;
  final String initials;
  final bool on;
  final ImageProvider? logo;
  final Color? color;

  /// true when saved; false when it failed.
  final Future<bool> Function({required bool on}) onChanged;

  @override
  State<BodyShareCard> createState() => _BodyShareCardState();
}

class _BodyShareCardState extends State<BodyShareCard> {
  /// What the member asked for, while the account answers.
  bool? _asked;

  Future<void> _change(bool on) async {
    setState(() => _asked = on);
    try {
      await widget.onChanged(on: on);
    } finally {
      if (mounted) setState(() => _asked = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AppCard(
      child: Row(
        spacing: AppDimens.sm2,
        children: [
          ExcludeSemantics(
            child: AppLogoTile(
              initials: widget.initials,
              size: 40,
              image: widget.logo,
              brandColor: widget.color,
            ),
          ),
          Expanded(
            child: AppSwitchRow(
              key: const Key('body_share_switch'),
              label: l10n.bodyShareTitle(widget.gymName),
              detail: l10n.bodyShareHelper,
              value: _asked ?? widget.on,
              // One change at a time.
              onChanged: _asked == null ? _change : null,
            ),
          ),
        ],
      ),
    );
  }
}
