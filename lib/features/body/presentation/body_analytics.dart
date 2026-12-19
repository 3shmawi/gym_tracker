import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/entities/body_units.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_series.dart';

/// The properties of the body events (docs/features/body_progress.md →
/// Analytics). Never a value, a date, a gym name or an id: only what kind of
/// thing happened. Pure, so a test can pin the exact keys.
abstract final class BodyAnalytics {
  static Map<String, Object> entryAdded({
    required BodyEntryKind kind,
    required int metricCount,
  }) => {
    'source': BodySource.self.name,
    'kind': kind.name,
    'metric_count': metricCount,
    // Photos arrive in a later change.
    'photo_count': 0,
  };

  static Map<String, Object> chartViewed(BodyMetric metric, BodyRange range) =>
      {'metric': metric.name, 'range': range.name};

  static Map<String, Object> shareChanged({required bool on}) => {
    'on': on,
    'photos': false,
  };

  static Map<String, Object> unitsChanged(BodyUnitSystem system) => {
    'system': system.name,
  };
}
