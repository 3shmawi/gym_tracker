import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:gym_tracker/core/adaptive/adaptive.dart';
import 'package:gym_tracker/core/router/app_routes.dart';
import 'package:gym_tracker/core/theme/app_dimens.dart';
import 'package:gym_tracker/core/theme/app_palette.dart';
import 'package:gym_tracker/core/theme/app_text_styles.dart';
import 'package:gym_tracker/core/ui/app_ui.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/entities/body_units.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_series.dart';
import 'package:gym_tracker/features/body/presentation/body_controller.dart';
import 'package:gym_tracker/features/body/presentation/body_format.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// What the Body card on Progress shows about weight: the latest weight,
/// the change over 30 days (null with fewer than two weights in that time)
/// and the points for the tiny trend line.
class BodyCardData {
  const new({required this.latest, required this.points, this.change});

  /// The newest weight (metric units).
  final double latest;

  /// Last minus first weight of the last 30 days, metric units.
  final double? change;
  final List<AppChartPoint> points;

  /// Null when there is no weight yet.
  static BodyCardData? from(BodyData data) {
    final latest = data.latest(BodyMetric.weight);
    if (latest == null) return null;
    final month = BodySeries.of(
      data.entries,
      BodyMetric.weight,
      BodyRange.month,
      data.now,
    );
    return BodyCardData(
      latest: latest,
      change: month.change,
      points: [for (final p in month.points) AppChartPoint(p.at, p.value)],
    );
  }
}

/// The "Body" card next to the lifts on Progress: icon, latest weight, the
/// change over 30 days and a trend line; with no weight yet, an invitation.
/// Tap opens the Body screen.
class BodyCard extends StatelessWidget {
  const new({
    required this.data,
    required this.units,
    required this.onTap,
    super.key,
  });

  final BodyCardData? data;
  final BodyUnits units;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.palette;
    final d = data;
    final latest = d == null
        ? null
        : BodyFormat.value(l10n, units, BodyMetric.weight, d.latest);
    final change = d?.change == null
        ? null
        : l10n.bodyCardChange(
            BodyFormat.change(l10n, units, BodyMetric.weight, d!.change!),
          );
    return MergeSemantics(
      child: Semantics(
        button: true,
        child: AppCard(
          padding: EdgeInsets.zero,
          child: InkWell(
            key: const Key('body_card'),
            onTap: onTap,
            borderRadius: BorderRadius.circular(AppDimens.radiusMd),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: AppDimens.minTouchTarget,
              ),
              child: Padding(
                padding: EdgeInsetsDirectional.all(AppDimens.sm2),
                child: Row(
                  spacing: AppDimens.sm2,
                  children: [
                    ExcludeSemantics(
                      child: AppLogoTile.icon(
                        AdaptiveIcons.body(context),
                        size: 48,
                      ),
                    ),
                    Expanded(
                      child: d == null
                          ? Text(
                              l10n.bodyCardEmpty,
                              style: AppTextStyles.body.copyWith(
                                fontWeight: FontWeight.w700,
                                height: 1.3,
                                color: palette.textPrimary,
                              ),
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              spacing: 2,
                              children: [
                                Text(
                                  l10n.bodyCardTitle,
                                  style: AppTextStyles.caption.copyWith(
                                    color: palette.textSecondary,
                                  ),
                                ),
                                Text(
                                  latest!,
                                  style: AppTextStyles.numM.copyWith(
                                    color: palette.textPrimary,
                                  ),
                                ),
                                if (change != null)
                                  Text(
                                    change,
                                    style: AppTextStyles.caption.copyWith(
                                      color: palette.textSecondary,
                                    ),
                                  ),
                              ],
                            ),
                    ),
                    if (d != null && d.points.length > 1)
                      SizedBox(
                        width: AppDimens.scaled(72),
                        child: AppLineChart(
                          compact: true,
                          points: d.points,
                          semanticsLabel: '',
                        ),
                      ),
                    Icon(
                      AdaptiveIcons.forward(context),
                      textDirection: Directionality.of(context),
                      color: palette.textSecondary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// [BodyCard] wired to the measurements; opens `/body`.
class BodyProgressCard extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(bodyControllerProvider).value;
    return BodyCard(
      data: data == null ? null : BodyCardData.from(data),
      units: data?.units ?? BodyUnits.metric,
      onTap: () => unawaited(context.push<void>(AppRoutes.body)),
    );
  }
}
