/// What a metric measures, so units can convert it.
enum BodyQuantity { mass, length, none }

/// A number the member can track (docs/designs/body_progress.md §3.2). The
/// ranges are exactly the server's `check` constraints (migration 0055).
/// Values are always kept in metric units (kg, cm).
enum BodyMetric {
  weight('weight_kg', 'kg', BodyQuantity.mass, 20, 400, storedDecimals: 3),
  bodyFat('body_fat_pct', '%', BodyQuantity.none, 2, 75),
  muscle('muscle_kg', 'kg', BodyQuantity.mass, 5, 200, storedDecimals: 3),
  waist('waist_cm', 'cm', BodyQuantity.length, 10, 300),
  chest('chest_cm', 'cm', BodyQuantity.length, 10, 300),
  hips('hips_cm', 'cm', BodyQuantity.length, 10, 300),
  arm('arm_cm', 'cm', BodyQuantity.length, 10, 300),
  thigh('thigh_cm', 'cm', BodyQuantity.length, 10, 300),
  neck('neck_cm', 'cm', BodyQuantity.length, 10, 300),
  bodyWater(
    'body_water_kg',
    'kg',
    BodyQuantity.mass,
    5,
    150,
    storedDecimals: 3,
  ),
  visceralFat('visceral_fat', 'level', BodyQuantity.none, 1, 30, integer: true),
  bmr('bmr_kcal', 'kcal', BodyQuantity.none, 500, 5000, integer: true),
  inbodyScore(
    'inbody_score',
    'points',
    BodyQuantity.none,
    0,
    100,
    integer: true,
  );

  new(
    this.column,
    this.unit,
    this.quantity,
    this.min,
    this.max, {
    this.integer = false,
    this.storedDecimals = 1,
  });

  /// The server column and the phone's column.
  final String column;

  /// The metric unit's name (`kg`, `%`, `cm`, `level`, `kcal`, `points`).
  final String unit;
  final BodyQuantity quantity;

  /// The allowed range in metric units, both ends included.
  final num min;
  final num max;

  /// Whole numbers only (the server column is a small integer).
  final bool integer;

  /// Decimals kept in storage and sent to the server: 3 for masses (so a
  /// weight typed in pounds comes back the same), 1 for the rest.
  final int storedDecimals;

  /// Decimals shown: 1, or none for whole numbers.
  int get shownDecimals => integer ? 0 : 1;

  /// The metric for a server column, or null.
  static BodyMetric? fromColumn(String column) {
    for (final metric in values) {
      if (metric.column == column) return metric;
    }
    return null;
  }

  /// [value] rounded to what is stored.
  double roundStored(double value) {
    if (integer) return value.roundToDouble();
    final factor = _pow10(storedDecimals);
    return (value * factor).round() / factor;
  }

  /// Whether [value] (metric units) is a number this metric may hold.
  bool accepts(double value) =>
      value.isFinite &&
      value >= min &&
      value <= max &&
      (!integer || value == value.truncateToDouble());

  static double _pow10(int n) {
    var f = 1.0;
    for (var i = 0; i < n; i++) {
      f *= 10;
    }
    return f;
  }
}
