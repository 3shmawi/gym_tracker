import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';

enum BodyUnitSystem { metric, imperial }

/// Converts between the stored metric values and what the member sees and
/// types. Pure. Only masses (kg ↔ lb) and lengths (cm ↔ in) change; the rest
/// pass through.
class BodyUnits {
  const new(this.system);

  static const metric = BodyUnits(BodyUnitSystem.metric);
  static const imperial = BodyUnits(BodyUnitSystem.imperial);

  static const kgPerLb = 0.45359237;
  static const cmPerIn = 2.54;

  final BodyUnitSystem system;

  bool get isImperial => system == BodyUnitSystem.imperial;

  /// The unit shown for [metric].
  String unitOf(BodyMetric metric) => switch ((isImperial, metric.quantity)) {
    (true, BodyQuantity.mass) => 'lb',
    (true, BodyQuantity.length) => 'in',
    _ => metric.unit,
  };

  /// [value] (metric) as shown: converted and rounded to one decimal (whole
  /// numbers for the integer metrics).
  double toDisplay(BodyMetric metric, double value) {
    final converted = switch ((isImperial, metric.quantity)) {
      (true, BodyQuantity.mass) => value / kgPerLb,
      (true, BodyQuantity.length) => value / cmPerIn,
      _ => value,
    };
    return _round(converted, metric.shownDecimals);
  }

  /// What the member typed (in the shown unit) as a stored metric value:
  /// converted and rounded to what is stored (3 decimals for masses, so
  /// 180.0 lb → 81.647 kg → 180.0 lb).
  double fromInput(BodyMetric metric, double value) {
    final converted = switch ((isImperial, metric.quantity)) {
      (true, BodyQuantity.mass) => value * kgPerLb,
      (true, BodyQuantity.length) => value * cmPerIn,
      _ => value,
    };
    return metric.roundStored(converted);
  }

  static double _round(double value, int decimals) {
    var f = 1.0;
    for (var i = 0; i < decimals; i++) {
      f *= 10;
    }
    return (value * f).round() / f;
  }
}
