import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';
import 'package:gym_tracker/features/body/domain/entities/body_units.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_series.dart';
import 'package:gym_tracker/features/workout/presentation/workout_format.dart';
import 'package:gym_tracker/l10n/l10n.dart';

/// Which metrics the add sheet puts where (docs/designs/body_progress.md
/// §3.8).
abstract final class BodyMetricGroups {
  /// Typed first, always shown.
  static const BodyMetric primary = BodyMetric.weight;

  /// "More measurements".
  static const List<BodyMetric> more = [
    BodyMetric.bodyFat,
    BodyMetric.muscle,
    BodyMetric.waist,
    BodyMetric.chest,
    BodyMetric.hips,
    BodyMetric.arm,
    BodyMetric.thigh,
    BodyMetric.neck,
  ];

  /// "InBody numbers".
  static const List<BodyMetric> inbody = [
    BodyMetric.bodyWater,
    BodyMetric.visceralFat,
    BodyMetric.bmr,
    BodyMetric.inbodyScore,
  ];

  /// An entry with any InBody-only number is an InBody entry.
  static BodyEntryKind kindOf(Iterable<BodyMetric> metrics) =>
      metrics.any(inbody.contains)
      ? BodyEntryKind.inbody
      : BodyEntryKind.manual;
}

/// Words and numbers for body screens. Numbers use Western digits, like
/// every number in the app.
abstract final class BodyFormat {
  static String poseName(AppLocalizations l10n, BodyPose pose) =>
      switch (pose) {
        BodyPose.front => l10n.bodyPoseFront,
        BodyPose.side => l10n.bodyPoseSide,
        BodyPose.back => l10n.bodyPoseBack,
        BodyPose.other => l10n.bodyPoseOther,
      };

  static String metricName(AppLocalizations l10n, BodyMetric metric) =>
      switch (metric) {
        BodyMetric.weight => l10n.bodyMetricWeight,
        BodyMetric.bodyFat => l10n.bodyMetricBodyFat,
        BodyMetric.muscle => l10n.bodyMetricMuscle,
        BodyMetric.waist => l10n.bodyMetricWaist,
        BodyMetric.chest => l10n.bodyMetricChest,
        BodyMetric.hips => l10n.bodyMetricHips,
        BodyMetric.arm => l10n.bodyMetricArm,
        BodyMetric.thigh => l10n.bodyMetricThigh,
        BodyMetric.neck => l10n.bodyMetricNeck,
        BodyMetric.bodyWater => l10n.bodyMetricBodyWater,
        BodyMetric.visceralFat => l10n.bodyMetricVisceralFat,
        BodyMetric.bmr => l10n.bodyMetricBmr,
        BodyMetric.inbodyScore => l10n.bodyMetricInbodyScore,
      };

  /// The unit as shown for a metric ("kg", or "lb" for the imperial system).
  static String unit(AppLocalizations l10n, BodyUnits units, BodyMetric m) =>
      switch (units.unitOf(m)) {
        'kg' => l10n.bodyUnitKg,
        'lb' => l10n.bodyUnitLb,
        'cm' => l10n.bodyUnitCm,
        'in' => l10n.bodyUnitIn,
        '%' => l10n.bodyUnitPercent,
        'level' => l10n.bodyUnitLevel,
        'kcal' => l10n.bodyUnitKcal,
        _ => l10n.bodyUnitPoints,
      };

  static String rangeShort(AppLocalizations l10n, BodyRange range) =>
      switch (range) {
        BodyRange.month => l10n.bodyRange1m,
        BodyRange.threeMonths => l10n.bodyRange3m,
        BodyRange.year => l10n.bodyRange1y,
        BodyRange.all => l10n.bodyRangeAll,
      };

  static String rangeLong(AppLocalizations l10n, BodyRange range) =>
      switch (range) {
        BodyRange.month => l10n.bodyRangeLong1m,
        BodyRange.threeMonths => l10n.bodyRangeLong3m,
        BodyRange.year => l10n.bodyRangeLong1y,
        BodyRange.all => l10n.bodyRangeLongAll,
      };

  /// The number alone in the shown units: "81.0", "88.0", "1850".
  static String number(BodyUnits units, BodyMetric metric, double stored) {
    final shown = units.toDisplay(metric, stored);
    return shown.toStringAsFixed(metric.shownDecimals);
  }

  /// A limit as "20 kg" / "400 kg" / "60%": the shown units, no useless
  /// ".0", kept left to right inside Arabic text.
  static String limit(
    AppLocalizations l10n,
    BodyUnits units,
    BodyMetric metric,
    num stored,
  ) {
    var n = number(units, metric, stored.toDouble());
    if (n.contains('.')) {
      n = n.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
    }
    final shown = metric.unit == '%'
        ? '$n%'
        : '$n ${unit(l10n, units, metric)}';
    return WorkoutFormat.ltr(shown);
  }

  /// [stored] (metric units) as "81.0 kg" / "22.4%", the number kept left to
  /// right inside Arabic text.
  static String value(
    AppLocalizations l10n,
    BodyUnits units,
    BodyMetric metric,
    double stored,
  ) {
    final n = WorkoutFormat.ltr(number(units, metric, stored));
    return metric.unit == '%' ? '$n%' : '$n ${unit(l10n, units, metric)}';
  }

  /// A change as "+1.2 kg" / "−1.4 kg" (the sign is the real minus).
  static String change(
    AppLocalizations l10n,
    BodyUnits units,
    BodyMetric metric,
    double storedDelta,
  ) {
    final shown = units.toDisplay(metric, storedDelta.abs());
    final sign = storedDelta < 0 ? '−' : '+';
    final n = WorkoutFormat.ltr(
      '$sign${shown.toStringAsFixed(metric.shownDecimals)}',
    );
    return metric.unit == '%' ? '$n%' : '$n ${unit(l10n, units, metric)}';
  }

  /// The main line of an entry row: up to two values, weight first
  /// ("81.0 kg · 22.4% fat").
  static String rowTitle(
    AppLocalizations l10n,
    BodyUnits units,
    BodyEntry entry,
  ) {
    final parts = <String>[];
    for (final metric in BodyMetric.values) {
      final v = entry.values[metric];
      if (v == null) continue;
      final text = value(l10n, units, metric, v);
      parts.add(switch (metric) {
        BodyMetric.weight => text,
        BodyMetric.bodyFat => l10n.bodyRowFat(text),
        _ => l10n.bodyRowOther(metricName(l10n, metric), text),
      });
      if (parts.length == 2) break;
    }
    return parts.join(' · ');
  }
}
