import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_fee.dart';

void main() {
  group('CoachFeeStatus.fromJson', () {
    test('reads the date', () {
      final fee = CoachFeeStatus.fromJson({
        'ok': true,
        'paid_until': '2027-01-15',
      });
      expect(fee?.paidUntil, DateTime(2027, 1, 15));
    });

    test('no date recorded is no status', () {
      expect(CoachFeeStatus.fromJson({'ok': true, 'paid_until': null}), isNull);
      expect(CoachFeeStatus.fromJson({'ok': true}), isNull);
    });

    test('anything else about money in the answer is ignored', () {
      final fee = CoachFeeStatus.fromJson({
        'ok': true,
        'paid_until': '2027-01-15',
        'amount': 50000,
      });
      expect(fee.toString(), isNot(contains('2027')));
      expect(fee.toString(), isNot(contains('50000')));
    });

    for (final bad in <Object?>[
      '',
      'x',
      '2027-1-5',
      '2027-02-31',
      '2027-01-15T00:00:00Z',
      '2027-01-15 ',
      "2027-01-15'; drop table coach_fees;--",
      '<script>alert(1)</script>',
      'A' * 5000,
      20270115,
      true,
      <String>['2027-01-15'],
      {'a': 1},
    ]) {
      test('a bad date is a FormatException: $bad', () {
        expect(
          () => CoachFeeStatus.fromJson({'ok': true, 'paid_until': bad}),
          throwsFormatException,
        );
      });
    }

    test('an answer that is not ok is a FormatException', () {
      expect(
        () => CoachFeeStatus.fromJson({'ok': false, 'paid_until': null}),
        throwsFormatException,
      );
      expect(() => CoachFeeStatus.fromJson({}), throwsFormatException);
    });
  });

  group('phaseAt', () {
    final fee = CoachFeeStatus(paidUntil: DateTime(2026, 12, 20));

    test('before the date and on it: paid', () {
      expect(fee.phaseAt(DateTime(2026, 12, 2)), CoachFeePhase.paid);
      expect(fee.phaseAt(DateTime(2026, 12, 20)), CoachFeePhase.paid);
      expect(fee.phaseAt(DateTime(2026, 12, 20, 23, 59)), CoachFeePhase.paid);
      expect(fee.daysDueAt(DateTime(2026, 12, 20)), 0);
    });

    test('the day after: due since 1 day', () {
      expect(fee.phaseAt(DateTime(2026, 12, 21)), CoachFeePhase.due);
      expect(fee.daysDueAt(DateTime(2026, 12, 21)), 1);
      expect(fee.daysDueAt(DateTime(2026, 12, 21, 23, 59)), 1);
    });

    test('counts calendar days across months, years and a clock change', () {
      expect(fee.daysDueAt(DateTime(2026, 12, 25)), 5);
      expect(fee.daysDueAt(DateTime(2027, 1, 20)), 31);
      final spring = CoachFeeStatus(paidUntil: DateTime(2026, 3, 27));
      expect(spring.daysDueAt(DateTime(2026, 3, 30)), 3);
    });
  });
}
