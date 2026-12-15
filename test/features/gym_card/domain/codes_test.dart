import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/checkin_code.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/link_code.dart';

void main() {
  group(LinkCode, () {
    test('takes 6 characters of the alphabet, any case, spaces around', () {
      expect(LinkCode.tryParse('K7M2QX')?.value, 'K7M2QX');
      expect(LinkCode.tryParse(' k7m2qx\n')?.value, 'K7M2QX');
    });

    for (final bad in [
      '',
      '   ',
      'K7M2Q',
      'K7M2QXX',
      'K7M2Q0', // 0 is not in the alphabet
      'K7M2QO',
      'K7M2QI',
      'K7M2QL',
      'K7M 2QX',
      'K7M2Q-',
      'K7M2Qß', // ß must not fold to a letter
      'K7M2Qſ', // long s
      'K7M2Qا',
      'K7M2Q${String.fromCharCode(0x202e)}',
      'K7M2QX\u0000',
      "K7M2Q'; drop table x;--",
      '<script>alert(1)</script>',
    ]) {
      test('refuses ${bad.codeUnits.take(12).toList()}', () {
        expect(LinkCode.tryParse(bad), isNull);
        expect(LinkCode.fromScan(bad), isNull);
      });
    }

    test('null is not a code', () {
      expect(LinkCode.tryParse(null), isNull);
      expect(LinkCode.fromScan(null), isNull);
    });

    test('a scanned QR is the bare code, never a link', () {
      expect(LinkCode.fromScan('K7M2QX')?.value, 'K7M2QX');
      expect(LinkCode.fromScan('https://azmm.pages.dev/join/K7M2QX'), isNull);
      expect(LinkCode.fromScan('azm://join/K7M2QX'), isNull);
      expect(LinkCode.fromScan('K7M2QX${'A' * 100}'), isNull);
    });

    test('clean keeps only what can be typed, at most 6', () {
      expect(LinkCode.clean('k7-m2 qx99'), 'K7M2QX');
      expect(LinkCode.clean('ßK7'), 'K7');
      expect(LinkCode.clean(''), '');
    });

    test('never prints its value', () {
      expect(LinkCode.tryParse('K7M2QX').toString(), isNot(contains('K7M2')));
    });
  });

  group(CheckinCode, () {
    const good = 'ABCDEFGHJKMNPQRS';

    test('takes exactly azm-checkin: and 16 characters of the alphabet', () {
      expect(CheckinCode.fromScan('azm-checkin:$good')?.value, good);
    });

    for (final bad in [
      '',
      good,
      'azm-checkin:',
      'azm-checkin:${good.substring(1)}',
      'azm-checkin:${good}A',
      'AZM-CHECKIN:$good',
      'azm-checkin: $good',
      'azm-checkin:$good ',
      ' azm-checkin:$good',
      'azm-checkin:${good.toLowerCase()}',
      'azm-checkin:ABCDEFGHJKMNPQR0',
      'azm-checkin:ABCDEFGHJKMNPQRO',
      'azm-checkin:ABCDEFGHJKMNPQRß',
      'azm-checkin:ABCDEFGHJKMNPQR${String.fromCharCode(0x202e)}',
      'azm-checkin:$good\n',
      'azm-checkin:$good\u0000',
      'xazm-checkin:$good',
      'azm-checkin::$good',
      'azm://checkin/$good',
      'https://azmm.pages.dev/checkin/$good',
      'https://azmm.pages.dev/join/K7M2QX',
      'azm-checkin:${'A' * 5000}',
      "azm-checkin:'; drop table checkin_requests;--",
    ]) {
      test('refuses ${bad.length > 40 ? bad.substring(0, 40) : bad}', () {
        expect(CheckinCode.fromScan(bad), isNull);
      });
    }

    test('null is not a code', () {
      expect(CheckinCode.fromScan(null), isNull);
    });

    test('never prints its value', () {
      expect(
        CheckinCode.fromScan('azm-checkin:$good').toString(),
        isNot(contains('ABCDEF')),
      );
    });
  });
}
