import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_analytics.dart';

void main() {
  test('opened: only where from', () {
    expect(CheckinAnalytics.opened(CheckinSource.card), {'source': 'card'});
    expect(CheckinAnalytics.opened(CheckinSource.push), {'source': 'push'});
  });

  test('submitted: exactly four keys, booleans and counts', () {
    expect(
      CheckinAnalytics.submitted(
        edited: true,
        withBody: false,
        fields: 3,
        photos: 2,
      ),
      {'edited': true, 'with_body': false, 'fields': 3, 'photos': 2},
    );
    expect(
      CheckinAnalytics.submitted(edited: false, withBody: true, fields: 0),
      containsPair('photos', 0),
    );
  });

  test('body unshared: only whether photos went too', () {
    expect(CheckinAnalytics.bodyUnshared(withPhotos: true), {
      'with_photos': true,
    });
    expect(CheckinAnalytics.bodyUnshared(withPhotos: false), {
      'with_photos': false,
    });
  });

  test('failed: one word, never the cause', () {
    expect(CheckinAnalytics.failed(const NetworkFailure('secret')), {
      'reason': 'offline',
    });
    final words = {
      for (final f in <AppFailure>[
        const NetworkFailure(),
        const TimeoutFailure(),
        const CheckinFailure(CheckinProblem.closed),
        const CheckinFailure(CheckinProblem.tooMany),
        const CheckinFailure(CheckinProblem.invalidEntry),
        const CheckinFailure(CheckinProblem.photosMissing),
        const ValidationFailure(),
        const NotFoundFailure(),
        const ServerFailure(),
        const UnknownFailure(),
        const UnauthorizedFailure(),
      ])
        CheckinAnalytics.reason(f),
    };
    expect(words, {
      'offline',
      'closed',
      'too_many',
      'invalid_entry',
      'photos_missing',
      'invalid',
      'not_found',
      'server',
      'unknown',
    });
  });
}
