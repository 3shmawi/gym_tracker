import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_analytics.dart';

void main() {
  test('opened: only where from', () {
    expect(CheckinAnalytics.opened(CheckinSource.card), {'source': 'card'});
    expect(CheckinAnalytics.opened(CheckinSource.push), {'source': 'push'});
  });

  test('submitted: exactly three keys, booleans and a count', () {
    expect(
      CheckinAnalytics.submitted(edited: true, withBody: false, fields: 3),
      {'edited': true, 'with_body': false, 'fields': 3},
    );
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
      'invalid',
      'not_found',
      'server',
      'unknown',
    });
  });
}
