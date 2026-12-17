import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/member_request.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/pay_options.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/request_input.dart';

void main() {
  group('ipnLink: only https://ipn.eg/ opens', () {
    test('the real shapes open', () {
      expect(ipnLink('https://ipn.eg/S/iron.house/instapay/6WfX2P'), isNotNull);
      expect(ipnLink('https://ipn.eg/abc'), isNotNull);
      expect(ipnLink('https://ipn.eg/abc')!.host, 'ipn.eg');
    });

    test('look-alike and unsafe addresses never open', () {
      for (final text in [
        'https://ipn.eg.evil.com/x',
        'https://ipn.eg.evil.com',
        'http://ipn.eg/x',
        'http://ipn.eg',
        'https://evil.com/ipn.eg',
        'https://evil.com/?u=https://ipn.eg/',
        'https://ipn.eg@evil.com/x',
        'https://ipn.eg:8443/x',
        'https://ipn.eg:80@evil.com/x',
        'https://user@ipn.eg/x',
        'https://IPN.EG/x.evil',
        'https://ipn.eg',
        'https://ipn.egg/x',
        'https://sub.ipn.eg/x',
        r'https://ipn.eg\@evil.com/x',
        'https://ipn.eg/x y',
        'https://ipn.eg/x\ny',
        'https://ipn.eg/\u202Eevil',
        ' https://ipn.eg/x',
        'javascript:alert(1)',
        'intent://ipn.eg/#Intent;scheme=https;end',
        'ftp://ipn.eg/x',
        'ipn.eg/x',
        'iron.house@instapay',
        '',
        'https://ipn.eg/${'a' * 80}',
      ]) {
        expect(ipnLink(text), isNull, reason: text);
      }
    });
  });

  group('PayOptions', () {
    Map<String, Object?> json({Object? packages}) => {
      'ok': true,
      'renew_enabled': true,
      'freeze_enabled': false,
      'instapay': ' https://ipn.eg/abc ',
      'wallet': '01012345678',
      'note': 'Pay first',
      'packages':
          packages ??
          [
            {'id': 'p1', 'name': 'Month', 'price': 35000, 'days': 30},
            {'id': 'p2', 'name': 'Odd', 'price': 'free'},
            {'id': '', 'name': 'x', 'price': 1},
            'junk',
          ],
    };

    test('parses the reply and drops odd packages', () {
      final options = PayOptions.tryParse(json())!;
      expect(options.renewEnabled, isTrue);
      expect(options.freezeEnabled, isFalse);
      expect(options.instapay, 'https://ipn.eg/abc');
      expect(options.packages, hasLength(1));
      expect(options.packages.single.priceEgp, 350);
      expect(options.packages.single.days, 30);
      expect(options.packages.single.sessions, isNull);
      expect(options.methods, [PayMethod.instapay, PayMethod.wallet]);
      expect(options.canRenew, isTrue);
      expect(options.instapayLink, isNotNull);
    });

    test('a handle is not a link', () {
      final options = PayOptions.tryParse({
        ...json(),
        'instapay': 'iron.house@instapay',
      })!;
      expect(options.instapayLink, isNull);
    });

    test('a hostile instapay value never becomes a link', () {
      final options = PayOptions.tryParse({
        ...json(),
        'instapay': 'https://ipn.eg.evil.com/x',
      })!;
      expect(options.instapay, isNotNull);
      expect(options.instapayLink, isNull);
    });

    test('a wrong shape is null', () {
      expect(PayOptions.tryParse({'renew_enabled': 'yes'}), isNull);
      expect(PayOptions.tryParse(<String, Object?>{}), isNull);
    });

    test('no way to pay or no package: cannot renew', () {
      expect(
        PayOptions.tryParse({...json(), 'instapay': null, 'wallet': null})!
            .canRenew,
        isFalse,
      );
      expect(
        PayOptions.tryParse(json(packages: <Object?>[]))!.canRenew,
        isFalse,
      );
    });

    test('equality', () {
      expect(PayOptions.tryParse(json()), PayOptions.tryParse(json()));
    });
  });

  group('MemberRequest.tryParse', () {
    Map<String, Object?> json([Map<String, Object?> over = const {}]) => {
      'id': 'r1',
      'kind': 'renew',
      'status': 'checking',
      'package_name': '3 months',
      'price': 90000,
      'created_at': '2026-12-14T09:00:00+00:00',
      'decline_reason': null,
      'checking_note': ' Checking the transfer ',
      'fail_code': null,
      ...over,
    };

    test('parses a request', () {
      final r = MemberRequest.tryParse(json())!;
      expect(r.kind, RequestKind.renew);
      expect(r.status, RequestStatus.checking);
      expect(r.checkingNote, 'Checking the transfer');
      expect(r.canCancel, isTrue);
      expect(r.waitingForDesk, isFalse);
    });

    test('only pending and checking can be cancelled', () {
      for (final status in RequestStatus.values) {
        final r = MemberRequest.tryParse(json({'status': status.name}))!;
        expect(
          r.canCancel,
          status == RequestStatus.pending || status == RequestStatus.checking,
          reason: status.name,
        );
      }
    });

    test(
      'accepted waits for the desk; a fail code means it could not apply',
      () {
        final waiting = MemberRequest.tryParse(json({'status': 'accepted'}))!;
        expect(waiting.waitingForDesk, isTrue);
        expect(waiting.couldNotApply, isFalse);
        final failed = MemberRequest.tryParse(
          json({'status': 'accepted', 'fail_code': 'price_changed'}),
        )!;
        expect(failed.waitingForDesk, isFalse);
        expect(failed.couldNotApply, isTrue);
        expect(failed.fail, RequestFail.priceChanged);
        expect(
          MemberRequest.tryParse(
            json({'status': 'failed', 'fail_code': 'zzz'}),
          )!.fail,
          RequestFail.other,
        );
      },
    );

    test('odd items are null', () {
      for (final bad in <Object?>[
        null,
        'x',
        json({'id': ''}),
        json({'id': 5}),
        json({'kind': 'refund'}),
        json({'status': 'maybe'}),
        json({'created_at': 'yesterday'}),
        json({'created_at': 5}),
      ]) {
        expect(MemberRequest.tryParse(bad), isNull, reason: '$bad');
      }
    });

    test('a long gym text is cut, not trusted', () {
      final r = MemberRequest.tryParse(json({'checking_note': 'x' * 500}))!;
      expect(r.checkingNote!.runes.length, 200);
    });
  });

  group('RequestText', () {
    test('payer: cleaned like the server, 1 to 60', () {
      expect(RequestText.payer('  Ahmed  ').value, 'Ahmed');
      expect(RequestText.payer('Ahmed\tSamir\n').value, 'Ahmed Samir');
      expect(RequestText.payer('').problem, InputProblem.empty);
      expect(RequestText.payer('   ').problem, InputProblem.empty);
      expect(RequestText.payer('a' * 60).problem, isNull);
      expect(RequestText.payer('a' * 61).problem, InputProblem.tooLong);
    });

    test('payer: direction and control characters are removed', () {
      const bidi = '\u202E\u202A\u2066\u200F\u061C\u200B\uFEFF\u0000\u0007';
      expect(RequestText.payer('Ah${bidi}med').value, 'Ahmed');
      // Only invisible characters: empty after cleaning.
      expect(RequestText.payer(bidi).problem, InputProblem.empty);
    });

    test('payer: any letters, Arabic and emoji count by character', () {
      expect(RequestText.payer('محمد أحمد').value, 'محمد أحمد');
      expect(RequestText.payer('😀' * 60).problem, isNull);
      expect(RequestText.payer('😀' * 61).problem, InputProblem.tooLong);
    });

    test('payer: injection-like text is plain text, kept as typed', () {
      const text = "x'; DROP TABLE member_requests;--";
      expect(RequestText.payer(text).value, text);
      expect(RequestText.payer('<script>alert(1)</script>').value, isNotNull);
    });

    test('reference: empty, Latin letters, digits and dashes only', () {
      expect(RequestText.reference('').value, '');
      expect(RequestText.reference('  AB-12  ').value, 'AB-12');
      expect(RequestText.reference('a' * 40).problem, isNull);
      expect(RequestText.reference('a' * 41).problem, InputProblem.tooLong);
      for (final bad in [
        'AB 12',
        'AB_12',
        "x'; DROP",
        '<b>',
        'مرجع1',
        'AB\u202E12',
        'AB\n12',
        '١٢٣٤',
        'a%20b',
        'ab.cd',
      ]) {
        expect(
          RequestText.reference(bad).problem,
          InputProblem.badChars,
          reason: bad,
        );
      }
    });

    test('reason: optional, cleaned, 200 at most', () {
      expect(RequestText.reason('').value, '');
      expect(RequestText.reason(' Travel\u202E ').value, 'Travel');
      expect(RequestText.reason('a' * 200).problem, isNull);
      expect(RequestText.reason('a' * 201).problem, InputProblem.tooLong);
    });
  });

  group('RenewInput.tryBuild', () {
    test('builds with cleaned values', () {
      final input = RenewInput.tryBuild(
        packageId: 'p1',
        method: PayMethod.wallet,
        payer: ' Ahmed ',
        reference: 'AB-1',
      )!;
      expect(input.payer, 'Ahmed');
      expect(input.reference, 'AB-1');
    });

    test('refuses what the server would refuse', () {
      expect(
        RenewInput.tryBuild(
          packageId: 'p1',
          method: PayMethod.wallet,
          payer: '',
          reference: '',
        ),
        isNull,
      );
      expect(
        RenewInput.tryBuild(
          packageId: 'p1',
          method: PayMethod.wallet,
          payer: 'A',
          reference: 'bad ref',
        ),
        isNull,
      );
      expect(
        RenewInput.tryBuild(
          packageId: '',
          method: PayMethod.wallet,
          payer: 'A',
          reference: '',
        ),
        isNull,
      );
    });
  });
}
