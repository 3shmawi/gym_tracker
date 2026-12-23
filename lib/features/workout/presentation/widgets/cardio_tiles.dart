import 'package:flutter/material.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/features/workout/presentation/cardio_format.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// A round's time and distance as two big buttons, side by side (stacked on a
/// narrow screen or with large text). "—" while empty; tap to type.
class CardioTiles extends StatelessWidget {
  const new({
    required this.secs,
    required this.meters,
    required this.inMeters,
    required this.onTime,
    required this.onDistance,
    super.key,
  });

  final int? secs;
  final int? meters;
  final bool inMeters;
  final VoidCallback onTime;
  final VoidCallback onDistance;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final time = _Tile(
      key: const Key('cardio_time_tile'),
      label: l10n.cardioTime,
      value: secs == null ? null : CardioFormat.clock(secs!),
      spoken: CardioFormat.spoken(
        l10n,
        secs: secs,
        meters: null,
        inMeters: inMeters,
      ),
      onTap: onTime,
    );
    final distance = _Tile(
      key: const Key('cardio_distance_tile'),
      label: l10n.cardioDistance,
      value: meters == null
          ? null
          : CardioFormat.number(meters!, inMeters: inMeters),
      unit: inMeters ? l10n.cardioUnitM : l10n.cardioUnitKm,
      spoken: CardioFormat.spoken(
        l10n,
        secs: null,
        meters: meters,
        inMeters: inMeters,
      ),
      onTap: onDistance,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final stack =
            constraints.maxWidth < AppDimens.scaled(300) ||
            MediaQuery.textScalerOf(context).scale(1) > 1.2;
        return stack
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: AppDimens.sm,
                children: [time, distance],
              )
            : Row(
                spacing: AppDimens.sm,
                children: [
                  Expanded(child: time),
                  Expanded(child: distance),
                ],
              );
      },
    );
  }
}

class _Tile extends StatelessWidget {
  const new({
    required this.label,
    required this.value,
    required this.spoken,
    required this.onTap,
    this.unit,
    super.key,
  });

  final String label;

  /// Null: empty.
  final String? value;
  final String? unit;
  final String spoken;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final radius = BorderRadius.circular(AppDimens.radiusLg);
    return Semantics(
      button: true,
      label: '$label, ${value == null ? context.l10n.cardioNotSet : spoken}',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: palette.fillSubtle,
        borderRadius: radius,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: AppDimens.targetLog),
            child: Padding(
              padding: EdgeInsetsDirectional.symmetric(
                horizontal: AppDimens.sm2,
                vertical: AppDimens.sm,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: AppTextStyles.caption.copyWith(
                      color: palette.textSecondary,
                    ),
                  ),
                  MediaQuery.withClampedTextScaling(
                    maxScaleFactor: 1.15,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.baseline,
                        textBaseline: TextBaseline.alphabetic,
                        spacing: AppDimens.xs,
                        children: [
                          Directionality(
                            textDirection: TextDirection.ltr,
                            child: Text(
                              value ?? '—',
                              style: AppTextStyles.numXL.copyWith(
                                color: palette.textPrimary,
                              ),
                            ),
                          ),
                          if (unit != null && value != null)
                            Text(
                              unit!,
                              style: AppTextStyles.body.copyWith(
                                color: palette.textSecondary,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
