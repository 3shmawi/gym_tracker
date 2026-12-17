import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym_requests/data/supabase_gym_requests_repository.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/pay_options.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/request_input.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final _client = SupabaseClient('http://localhost', 'anon');

typedef Call = (String, Map<String, Object?>);

SupabaseGymRequestsRepository repo(
  Object? Function(String, Map<String, Object?>) answer,
  List<Call> calls,
) => SupabaseGymRequestsRepository(
  _client,
  retries: 0,
  rpc: (function, params) async {
    calls.add((function, params));
    return answer(function, params);
  },
);

MemberRequestProblem? problemOf(Result<Object?> result) => switch (result) {
  Failed(:final failure) when failure is MemberRequestFailure =>
    failure.problem,
  _ => null,
};

RenewInput input({String payer = 'Ahmed', String reference = 'AB-1'}) =>
    RenewInput.tryBuild(
      packageId: 'p1',
      method: PayMethod.instapay,
      payer: payer,
      reference: reference,
    )!;

void main() {
  group('payOptions', () {
    test('asks my_gym_pay_options and parses the answer', () async {
      final calls = <Call>[];
      final result = await repo(
        (_, _) => {
          'ok': true,
          'renew_enabled': true,
          'freeze_enabled': true,
          'instapay': 'iron@instapay',
          'wallet': null,
          'note': null,
          'packages': [
            {'id': 'p1', 'name': 'Month', 'price': 35000, 'days': 30},
          ],
        },
        calls,
      ).payOptions('g1');
      expect(calls.single.$1, 'my_gym_pay_options');
      expect(calls.single.$2, {'p_gym_id': 'g1'});
      final options = (result as Success<PayOptions>).value;
      expect(options.canRenew, isTrue);
      expect(options.packages.single.priceEgp, 350);
    });

    test('no_card is a refusal with its word', () async {
      final result = await repo(
        (_, _) => {'ok': false, 'error': 'no_card'},
        [],
      ).payOptions('g1');
      expect(problemOf(result), MemberRequestProblem.noCard);
    });

    test('a wrong shape is a failure, not a crash', () async {
      for (final bad in <Object?>[
        null,
        'x',
        <Object?>[],
        {'ok': true},
        {'ok': false, 'error': 'brand_new_error'},
        {'ok': false},
      ]) {
        final result = await repo((_, _) => bad, []).payOptions('g1');
        expect(result, isA<Failed<Object?>>(), reason: '$bad');
        expect(
          (result as Failed).failure,
          isNot(isA<MemberRequestFailure>()),
          reason: '$bad',
        );
      }
    });
  });

  group('createRenew', () {
    test('sends ids and the two typed values, nothing else', () async {
      final calls = <Call>[];
      final result = await repo(
        (_, _) => {'ok': true, 'id': 'r1'},
        calls,
      ).createRenew('g1', input());
      expect((result as Success<String>).value, 'r1');
      expect(calls.single.$1, 'member_request_create');
      expect(calls.single.$2, {
        'p_gym_id': 'g1',
        'p_kind': 'renew',
        'p_payload': {
          'package_id': 'p1',
          'method': 'instapay',
          'payer': 'Ahmed',
          'reference': 'AB-1',
        },
      });
    });

    test('an empty reference is left out', () async {
      final calls = <Call>[];
      await repo(
        (_, _) => {'ok': true, 'id': 'r1'},
        calls,
      ).createRenew('g1', input(reference: ''));
      final payload = calls.single.$2['p_payload']! as Map;
      expect(payload.containsKey('reference'), isFalse);
    });

    test('every server error word has a problem', () async {
      const words = {
        'no_card': MemberRequestProblem.noCard,
        'not_enabled': MemberRequestProblem.notEnabled,
        'limit_open': MemberRequestProblem.limitOpen,
        'limit_daily': MemberRequestProblem.limitDaily,
        'package_unavailable': MemberRequestProblem.packageUnavailable,
        'bad_method': MemberRequestProblem.badMethod,
        'bad_payer': MemberRequestProblem.badPayer,
        'bad_reference': MemberRequestProblem.badReference,
        'bad_reason': MemberRequestProblem.badReason,
        'not_active': MemberRequestProblem.notActive,
        'not_found': MemberRequestProblem.notFound,
        'not_open': MemberRequestProblem.notOpen,
        'already_decided': MemberRequestProblem.alreadyDecided,
        'bad_text': MemberRequestProblem.badText,
      };
      expect(words.length, MemberRequestProblem.values.length);
      for (final MapEntry(:key, :value) in words.entries) {
        final result = await repo(
          (_, _) => {'ok': false, 'error': key},
          [],
        ).createRenew('g1', input());
        expect(problemOf(result), value, reason: key);
      }
    });

    test('the failure never carries what was typed', () async {
      final result = await repo(
        (_, _) => {'ok': false, 'error': 'bad_payer'},
        [],
      ).createRenew('g1', input(payer: 'Secret Payer', reference: 'SECRET-9'));
      final text = (result as Failed).failure.toString();
      expect(text, isNot(contains('Secret')));
      expect(text, isNot(contains('SECRET')));
      final odd = await repo(
        (_, _) => {'ok': 'maybe', 'echo': 'Secret Payer'},
        [],
      ).createRenew('g1', input(payer: 'Secret Payer'));
      expect((odd as Failed).failure.toString(), isNot(contains('Secret')));
    });

    test('an answer without an id is a failure', () async {
      for (final bad in <Object?>[
        {'ok': true},
        {'ok': true, 'id': ''},
        {'ok': true, 'id': 5},
      ]) {
        final result = await repo((_, _) => bad, []).createRenew('g1', input());
        expect(result, isA<Failed<Object?>>(), reason: '$bad');
      }
    });

    test('is not retried after a network error', () async {
      var calls = 0;
      final retrying = SupabaseGymRequestsRepository(
        _client,
        rpc: (_, _) async {
          calls++;
          throw const NetworkFailure();
        },
      );
      final result = await retrying.createRenew('g1', input());
      expect(result, isA<Failed<Object?>>());
      expect(calls, 1);
    });
  });

  group('createFreeze', () {
    test('sends the reason, or an empty payload', () async {
      final calls = <Call>[];
      final server = repo((_, _) => {'ok': true, 'id': 'r2'}, calls);
      await server.createFreeze('g1', reason: 'Travel');
      await server.createFreeze('g1', reason: '');
      expect(calls[0].$2, {
        'p_gym_id': 'g1',
        'p_kind': 'freeze',
        'p_payload': {'reason': 'Travel'},
      });
      expect(calls[1].$2['p_payload'], <String, Object?>{});
    });

    test('not_active is its own problem', () async {
      final result = await repo(
        (_, _) => {'ok': false, 'error': 'not_active'},
        [],
      ).createFreeze('g1', reason: '');
      expect(problemOf(result), MemberRequestProblem.notActive);
    });
  });

  group('cancel', () {
    test('asks member_request_cancel for the id', () async {
      final calls = <Call>[];
      final result = await repo((_, _) => {'ok': true}, calls).cancel('r1');
      expect(result, isA<Success<void>>());
      expect(calls.single.$1, 'member_request_cancel');
      expect(calls.single.$2, {'p_id': 'r1'});
    });

    test('not_open and not_found come back with their words', () async {
      for (final (word, problem) in [
        ('not_open', MemberRequestProblem.notOpen),
        ('not_found', MemberRequestProblem.notFound),
      ]) {
        final result = await repo(
          (_, _) => {'ok': false, 'error': word},
          [],
        ).cancel('r1');
        expect(problemOf(result), problem);
      }
    });
  });

  group('list', () {
    test('asks my_member_requests and drops odd items', () async {
      final calls = <Call>[];
      final result = await repo(
        (_, _) => [
          {
            'id': 'r1',
            'kind': 'freeze',
            'status': 'pending',
            'created_at': '2026-12-14T09:00:00+00:00',
          },
          {'id': 5},
          'junk',
        ],
        calls,
      ).list('g1');
      expect(calls.single.$1, 'my_member_requests');
      expect(calls.single.$2, {'p_gym_id': 'g1'});
      expect((result as Success).value, hasLength(1));
    });

    test('an answer that is not a list is a failure', () async {
      for (final bad in <Object?>[
        null,
        'x',
        {'items': <Object?>[]},
      ]) {
        final result = await repo((_, _) => bad, []).list('g1');
        expect(result, isA<Failed<Object?>>(), reason: '$bad');
      }
    });
  });

  test('the unconfigured repository is offline', () async {
    const server = UnconfiguredGymRequestsRepository();
    final results = <Result<Object?>>[
      await server.payOptions('g'),
      await server.createRenew('g', input()),
      await server.createFreeze('g', reason: ''),
      await server.cancel('r'),
      await server.list('g'),
    ];
    for (final result in results) {
      expect((result as Failed).failure, isA<NetworkFailure>());
    }
  });
}
