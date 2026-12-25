import 'package:flutter/material.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_session.dart';
import 'package:gym_tracker/features/workout/presentation/workout_format.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// "How many more could you do?" under the set just logged: 0 to 5+, one
/// tap, never required. Tapping the chosen one clears it.
class EffortCard extends StatelessWidget {
  const new({
    required this.title,
    required this.selected,
    required this.onEffort,
    super.key,
  });

  final String title;
  final int? selected;
  final ValueChanged<int?> onEffort;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    return AppCard(
      key: const Key('effort_card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppDimens.sm,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: AppTextStyles.title.copyWith(color: palette.textPrimary),
            ),
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              // Two rows of three when a sixth of the width is too small to
              // tap, or for "5+" at this text size.
              final columns = _fitsSix(context, constraints.maxWidth) ? 6 : 3;
              return Column(
                children: [
                  for (var row = 0; row <= LoggedSet.maxRir; row += columns)
                    Row(
                      children: [
                        for (var rir = row; rir < row + columns; rir++)
                          Expanded(
                            child: AppChoiceTile(
                              key: Key('effort_$rir'),
                              label: rir == LoggedSet.maxRir ? '$rir+' : '$rir',
                              selected: rir == selected,
                              semanticLabel: effortSpoken(l10n, rir),
                              onTap: () =>
                                  onEffort(rir == selected ? null : rir),
                            ),
                          ),
                      ],
                    ),
                ],
              );
            },
          ),
          Text(
            l10n.effortHint,
            style: AppTextStyles.caption.copyWith(color: palette.textSecondary),
          ),
        ],
      ),
    );
  }

  static bool _fitsSix(BuildContext context, double width) {
    final cell = width / 6;
    if (cell < AppDimens.minTouchTarget) return false;
    final widest = TextPainter(
      text: TextSpan(text: '5+', style: AppChoiceTile.textStyle),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    // The cell's gaps and the button's border.
    final fits = widest.width + 2 * AppChoiceTile.gap + 4 <= cell;
    widest.dispose();
    return fits;
  }
}
