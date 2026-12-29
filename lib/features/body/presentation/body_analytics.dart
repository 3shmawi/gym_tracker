import 'package:gym_tracker/features/body/domain/entities/body_consent.dart';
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
    int photoCount = 0,
  }) => {
    'source': BodySource.self.name,
    'kind': kind.name,
    'metric_count': metricCount,
    'photo_count': photoCount,
  };

  static Map<String, Object> chartViewed(BodyMetric metric, BodyRange range) =>
      {'metric': metric.name, 'range': range.name};

  static Map<String, Object> shareChanged({
    required bool on,
    bool photos = false,
  }) => {'on': on, 'photos': on && photos};

  static Map<String, Object> photosBackupChanged({required bool on}) => {
    'on': on,
  };

  /// Two photos of the same pose side by side.
  static Map<String, Object> photosCompared({required String pose}) => {
    'pose': pose,
  };

  /// [choice]: `body`, `body_photos`, `not_now` or `delete`; [via]: where the
  /// screen was opened from.
  static Map<String, Object> consentAnswered({
    required String choice,
    required String via,
  }) => {'choice': choice, 'via': via};

  static Map<String, Object> consentWithdrawn(BodyConsentKind kind) => {
    'kinds': kind.wire,
  };

  static Map<String, Object> unitsChanged(BodyUnitSystem system) => {
    'system': system.name,
  };
}
