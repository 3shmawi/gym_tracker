import 'package:gym_tracker/core/network/app_failure.dart';

/// Where the person opened the check-in from.
enum CheckinSource { card, push }

/// The properties of the check-in events (docs/features/online_coaching.md →
/// Analytics). Never an answer, a note, a number, a date, a name or an id:
/// only what kind of thing happened. Pure, so a test can pin the exact keys.
abstract final class CheckinAnalytics {
  static Map<String, Object> opened(CheckinSource source) => {
    'source': source.name,
  };

  /// [fields]: how many of the optional answers were set (a count).
  static Map<String, Object> submitted({
    required bool edited,
    required bool withBody,
    required int fields,
    int photos = 0,
  }) => {
    'edited': edited,
    'with_body': withBody,
    'fields': fields,
    'photos': photos,
  };

  /// [withPhotos]: the stop also took the photos out.
  static Map<String, Object> bodyUnshared({required bool withPhotos}) => {
    'with_photos': withPhotos,
  };

  static Map<String, Object> failed(AppFailure failure) => {
    'reason': reason(failure),
  };

  /// One word for why a send failed.
  static String reason(AppFailure failure) => switch (failure) {
    NetworkFailure() || TimeoutFailure() => 'offline',
    CheckinFailure(:final problem) => switch (problem) {
      CheckinProblem.closed => 'closed',
      CheckinProblem.tooMany => 'too_many',
      CheckinProblem.invalidEntry => 'invalid_entry',
      CheckinProblem.photosMissing => 'photos_missing',
    },
    ValidationFailure() => 'invalid',
    NotFoundFailure() => 'not_found',
    ServerFailure() => 'server',
    _ => 'unknown',
  };
}
