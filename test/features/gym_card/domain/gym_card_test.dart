// Test data with long literals and many setup calls reads better as is.
// ignore_for_file: cascade_invocations, lines_longer_than_80_chars

import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/checkin_result.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/gym_card.dart';

Map<String, Object?> reply({
  Object? name = 'Ahmed Samir',
  Object? barcode = 'MX-1048-7Q',
  Object? subscription,
  Object? asOf = '2026-12-14T16:12:00+00:00',
}) => {
  'linked': true,
  'customer': {'name': name, 'barcode': barcode},
  'subscription':
      subscription ??
      {
        'package': '3 months',
        'end_date': '2027-02-10',
        'sessions_left': 21,
        'status': 'active',
      },
  'as_of': asOf,
};

void main() {
  group('GymCard.fromJson', () {
    test('reads the server answer', () {
      final card = GymCard.fromJson(reply());
      expect(card.name, 'Ahmed Samir');
      expect(card.barcode, 'MX-1048-7Q');
      expect(card.packageName, '3 months');
      expect(card.endDate, DateTime(2027, 2, 10));
      expect(card.sessionsLeft, 21);
      expect(card.status, CardStatus.active);
      expect(card.asOf, DateTime.utc(2026, 12, 14, 16, 12));
    });

    test('a card with no subscription is a card with status none', () {
      final card = GymCard.fromJson(const {
        'linked': true,
        'customer': {'name': 'A', 'barcode': 'B1'},
        'subscription': null,
        'as_of': null,
      });
      expect(card.status, CardStatus.none);
      expect(card.packageName, isNull);
      expect(card.endDate, isNull);
      expect(card.sessionsLeft, isNull);
      expect(card.asOf, isNull);
    });

    test('every status word, and an unknown one', () {
      for (final (word, status) in [
        ('active', CardStatus.active),
        ('expired', CardStatus.expired),
        ('frozen', CardStatus.frozen),
        ('not_started', CardStatus.notStarted),
        ('no_sessions', CardStatus.noSessions),
        ('something_new', CardStatus.none),
      ]) {
        final card = GymCard.fromJson(
          reply(subscription: {'status': word, 'end_date': null}),
        );
        expect(card.status, status, reason: word);
      }
    });

    test('survives the phone round trip', () {
      final card = GymCard.fromJson(reply());
      expect(GymCard.fromJson(card.toJson()), card);
      final bare = GymCard.fromJson(const {
        'customer': {'name': 'A', 'barcode': 'B1'},
      });
      expect(GymCard.fromJson(bare.toJson()), bare);
    });

    group('refuses a reply of the wrong shape', () {
      final cases = <String, Map<String, Object?>>{
        'no customer': {'linked': true},
        'customer is a string': {'customer': 'x'},
        'customer is a list': {'customer': <Object?>[]},
        'no barcode': reply(barcode: null),
        'barcode is a number': reply(barcode: 1048),
        'empty barcode': reply(barcode: ''),
        'barcode with spaces around': reply(barcode: ' MX1 '),
        'barcode with a newline': reply(barcode: 'MX\n1'),
        'barcode with a control character': reply(barcode: 'MX\u00001'),
        'barcode too long': reply(barcode: 'A' * 65),
        'no name': reply(name: null),
        'name is a map': reply(name: {'a': 1}),
        'name is only spaces': reply(name: '   '),
        'name is only bidi marks': reply(
          name:
              '${String.fromCharCode(0x202e)}${String.fromCharCode(0x200f)}${String.fromCharCode(0x2067)}',
        ),
      };
      cases.forEach((label, json) {
        test(label, () {
          expect(() => GymCard.fromJson(json), throwsFormatException);
        });
      });
    });

    group('keeps going with odd optional values', () {
      test('wrong types become "unknown"', () {
        final card = GymCard.fromJson(
          reply(
            subscription: {
              'package': 12,
              'end_date': 20270210,
              'sessions_left': 'many',
              'status': 7,
            },
            asOf: 5,
          ),
        );
        expect(card.packageName, isNull);
        expect(card.endDate, isNull);
        expect(card.sessionsLeft, isNull);
        expect(card.status, CardStatus.none);
        expect(card.asOf, isNull);
      });

      test('a subscription that is not a map is none', () {
        final card = GymCard.fromJson(reply(subscription: 'active'));
        expect(card.status, CardStatus.none);
      });

      for (final bad in [
        '2026-02-31',
        '2026-13-01',
        '2026-00-10',
        '26-02-10',
        '2027-2-10',
        '2027-02-10T00:00:00Z',
        '2027-02-10; drop table x',
        '',
      ]) {
        test('end date "$bad" is no date', () {
          final card = GymCard.fromJson(
            reply(subscription: {'end_date': bad, 'status': 'active'}),
          );
          expect(card.endDate, isNull);
        });
      }

      test('sessions: negative is 0, whole doubles are counts', () {
        expect(
          GymCard.fromJson(reply(subscription: {'sessions_left': -3}))
              .sessionsLeft,
          0,
        );
        expect(
          GymCard.fromJson(reply(subscription: {'sessions_left': 4.0}))
              .sessionsLeft,
          4,
        );
        expect(
          GymCard.fromJson(reply(subscription: {'sessions_left': 4.5}))
              .sessionsLeft,
          isNull,
        );
        expect(
          GymCard.fromJson(reply(subscription: {'sessions_left': double.nan}))
              .sessionsLeft,
          isNull,
        );
      });

      test('a time that is not a time is no time', () {
        expect(GymCard.fromJson(reply(asOf: 'yesterday')).asOf, isNull);
      });
    });

    group('text is cleaned, never trusted', () {
      test('very long strings are cut', () {
        final card = GymCard.fromJson(
          reply(
            name: 'N' * 5000,
            subscription: {'package': 'P' * 5000, 'status': 'active'},
          ),
        );
        expect(card.name.length, GymCard.maxNameLength);
        expect(card.packageName!.length, GymCard.maxPackageLength);
      });

      test('bidi controls and line breaks cannot reorder or break lines', () {
        final card = GymCard.fromJson(
          reply(
            name:
                'Ahmed${String.fromCharCode(0x202e)} evil${String.fromCharCode(0x2066)}${String.fromCharCode(0x200f)}\n\tSamir\u0000',
            subscription: {
              'package':
                  '${String.fromCharCode(0x61c)}3 months${String.fromCharCode(0x202a)}',
              'status': 'active',
            },
          ),
        );
        expect(card.name, 'Ahmed evil Samir');
        expect(card.packageName, '3 months');
      });

      test('an Arabic name stays as it is', () {
        final card = GymCard.fromJson(reply(name: 'أحمد سمير'));
        expect(card.name, 'أحمد سمير');
      });

      test('emoji are cut by character, not in the middle', () {
        final card = GymCard.fromJson(reply(name: '\u{1F4AA}' * 200));
        expect(card.name.runes.length, GymCard.maxNameLength);
      });

      test('markup stays plain text', () {
        final card = GymCard.fromJson(reply(name: '<b>Ahmed</b>'));
        expect(card.name, '<b>Ahmed</b>');
      });
    });

    test('a barcode with other than ASCII has no Code 128', () {
      expect(GymCard.fromJson(reply()).barcodeIsAscii, isTrue);
      expect(GymCard.fromJson(reply(barcode: 'MX-١٢')).barcodeIsAscii, isFalse);
    });

    test('never prints a name or a barcode', () {
      final text = GymCard.fromJson(reply()).toString();
      expect(text, isNot(contains('Ahmed')));
      expect(text, isNot(contains('MX-')));
    });
  });

  group(CheckinResult, () {
    test('pending with each hint', () {
      final active = CheckinResult.fromJson(const {
        'ok': true,
        'status': 'pending',
        'hint': 'active',
      });
      expect(active.alreadyIn, isFalse);
      expect(active.hint, CheckinHint.active);
      for (final hint in [
        'expired',
        'frozen',
        'none',
        'no_sessions',
        5,
        null,
      ]) {
        expect(
          CheckinResult.fromJson({
            'ok': true,
            'status': 'pending',
            'hint': hint,
          }).hint,
          CheckinHint.ended,
          reason: '$hint',
        );
      }
    });

    test('already in', () {
      expect(
        CheckinResult.fromJson(const {'ok': true, 'status': 'already_in'})
            .alreadyIn,
        isTrue,
      );
    });

    test('anything else is refused', () {
      for (final status in ['recorded', '', null, 3]) {
        expect(
          () => CheckinResult.fromJson({'ok': true, 'status': status}),
          throwsFormatException,
        );
      }
    });
  });
}
