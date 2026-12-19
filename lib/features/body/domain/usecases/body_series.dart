import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:meta/meta.dart';

/// How far back a chart looks.
enum BodyRange {
  month(30),
  threeMonths(90),
  year(365),
  all(null);

  new(this.days);

  final int? days;
}

@immutable
class BodyPoint {
  const new(this.at, this.value);

  final DateTime at;

  /// Metric units.
  final double value;
}

/// The chart points of one metric over a range, and how it changed.
@immutable
class BodySeries {
  const new({required this.points});

  /// Live entries that have [metric], oldest first, inside [range].
  factory of(
    Iterable<BodyEntry> entries,
    BodyMetric metric,
    BodyRange range,
    DateTime now,
  ) {
    final from = range.days == null
        ? null
        : now.toUtc().subtract(Duration(days: range.days!));
    final points = <BodyPoint>[
      for (final e in entries)
        if (!e.deleted &&
            e.values[metric] != null &&
            (from == null || !e.measuredAt.isBefore(from)))
          BodyPoint(e.measuredAt, e.values[metric]!),
    ]..sort((a, b) => a.at.compareTo(b.at));
    return BodySeries(points: points);
  }

  final List<BodyPoint> points;

  BodyPoint? get first => points.isEmpty ? null : points.first;
  BodyPoint? get last => points.isEmpty ? null : points.last;

  /// Last minus first; null with fewer than two points.
  double? get change =>
      points.length < 2 ? null : points.last.value - points.first.value;
}
