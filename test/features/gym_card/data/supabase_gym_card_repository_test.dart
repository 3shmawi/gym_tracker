// Test data with long literals and many setup calls reads better as is.
// ignore_for_file: cascade_invocations, lines_longer_than_80_chars

import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym_card/data/supabase_gym_card_repository.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/checkin_result.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/gym_card.dart';
import 'package:gym_tracker/features/gym_card/domain/repositories/gym_card_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../fakes.dart';

/// The RPC layer, answered from a script. No client is needed because every
/// call goes through [GymCardRpc].
class Rpc {
  new(this.answer);

  Object? Function(String function, Map<String, Object?> params) answer;
  final calls = <(String, Map<String, Object?>)>[];

  Future<Object?> call(String function, Map<String, Object?> params) async {
    calls.add((function, params));
    return answer(function, params);
  }
}

SupabaseGymCardRepository repo(Rpc rpc) =>
    SupabaseGymCardRepository(_client, rpc: rpc.call, retries: 0);

final _client = SupabaseClient('http://localhost', 'anon');

void expectCall(Rpc rpc, String name, Map<String, Object?> params) {
  expect(rpc.calls, hasLength(1));
  expect(rpc.calls.single.$1, name);
  expect(rpc.calls.single.$2, params);
}

GymCardProblem? problemOf(Result<Object?> result) => switch (result) {
  Failed(failure: GymCardFailure(:final problem)) => problem,
  _ => null,
};

void main() {
  group('link', () {
    test('sends the code and returns the gym', () async {
      final rpc = Rpc(
        (_, _) => {'ok': true, 'gym_id': 'g-1', 'gym_name': 'Iron House'},
      );
      final result = await repo(rpc).link(testLinkCode);
      final gym = (result as Success<LinkedGym>).value;
      expect(gym.gymId, 'g-1');
      expect(gym.gymName, 'Iron House');
      expectCall(rpc, 'link_gym_card', {'p_code': 'K7M2QX'});
    });

    for (final (word, problem) in [
      ('invalid_code', GymCardProblem.invalidCode),
      ('expired', GymCardProblem.expired),
      ('used', GymCardProblem.used),
      ('not_member', GymCardProblem.notMember),
      ('already_linked', GymCardProblem.alreadyLinked),
      ('you_have_card', GymCardProblem.alreadyLinked),
      ('card_taken', GymCardProblem.cardTaken),
      ('too_many_attempts', GymCardProblem.tooManyAttempts),
    ]) {
      test('$word becomes $problem', () async {
        final rpc = Rpc((_, _) => {'ok': false, 'error': word});
        expect(problemOf(await repo(rpc).link(testLinkCode)), problem);
      });
    }

    test('is never retried (every try counts toward the throttle)', () async {
      final rpc = Rpc((_, _) => throw const NetworkFailure());
      final repository = SupabaseGymCardRepository(_client, rpc: rpc.call);
      await repository.link(testLinkCode);
      expect(rpc.calls, hasLength(1));
    });

    group('odd answers are validation failures, never a crash', () {
      final answers = <String, Object?>{
        'null': null,
        'a string': 'ok',
        'a list': <Object?>[],
        'an unknown error word': {'ok': false, 'error': 'cosmic_ray'},
        'error word of the wrong type': {'ok': false, 'error': 4},
        'no ok': {'gym_id': 'g', 'gym_name': 'x'},
        'ok as a string': {'ok': 'true', 'gym_id': 'g'},
        'no gym id': {'ok': true, 'gym_name': 'x'},
        'gym id of the wrong type': {'ok': true, 'gym_id': 7},
        'empty gym id': {'ok': true, 'gym_id': ''},
        'a very long gym id': {'ok': true, 'gym_id': 'g' * 65},
      };
      answers.forEach((label, answer) {
        test(label, () async {
          final result = await repo(Rpc((_, _) => answer)).link(testLinkCode);
          expect(
            (result as Failed).failure,
            isA<ValidationFailure>(),
            reason: label,
          );
        });
      });
    });

    test('a gym name with bidi marks and length is cleaned', () async {
      final rpc = Rpc(
        (_, _) => {
          'ok': true,
          'gym_id': 'g-1',
          'gym_name':
              '${String.fromCharCode(0x202e)}Evil${String.fromCharCode(0x2066)} ${'x' * 500}',
        },
      );
      final result = await repo(rpc).link(testLinkCode);
      final name = ((result as Success).value as dynamic).gymName as String;
      expect(name.startsWith('Evil'), isTrue);
      expect(name.length, lessThanOrEqualTo(80));
    });

    test('a missing name is empty text, not a failure', () async {
      final rpc = Rpc((_, _) => {'ok': true, 'gym_id': 'g-1'});
      final result = await repo(rpc).link(testLinkCode);
      expect(((result as Success).value as dynamic).gymName, '');
    });

    test('not allowed (an account with no email) is "unauthorized"', () async {
      final rpc = Rpc(
        (_, _) =>
            throw const PostgrestException(message: 'forbidden', code: '42501'),
      );
      expect(
        ((await repo(rpc).link(testLinkCode)) as Failed).failure,
        isA<UnauthorizedFailure>(),
      );
    });

    test('no internet is a network failure', () async {
      final rpc = Rpc((_, _) => throw const NetworkFailure());
      expect(
        ((await repo(rpc).link(testLinkCode)) as Failed).failure,
        isA<NetworkFailure>(),
      );
    });
  });

  group('fetch', () {
    test('a linked card', () async {
      final rpc = Rpc(
        (_, _) => {
          'linked': true,
          'customer': {'name': 'Ahmed', 'barcode': 'MX-1'},
          'subscription': {
            'package': '3 months',
            'end_date': '2027-02-10',
            'sessions_left': null,
            'status': 'active',
          },
          'as_of': '2026-12-14T16:12:00Z',
        },
      );
      final result = await repo(rpc).fetch('g-1');
      final card = (result as Success<GymCard?>).value!;
      expect(card.name, 'Ahmed');
      expect(card.sessionsLeft, isNull);
      expectCall(rpc, 'my_gym_card', {'p_gym_id': 'g-1'});
    });

    test('not linked is null', () async {
      final rpc = Rpc((_, _) => {'linked': false});
      expect((await repo(rpc).fetch('g-1') as Success<GymCard?>).value, isNull);
    });

    test(
      'linked:true with a broken customer is a validation failure',
      () async {
        for (final answer in <Object?>[
          {'linked': true},
          {'linked': true, 'customer': 'x'},
          {
            'linked': true,
            'customer': {'name': 'A'},
          },
          'linked',
          null,
          <Object?>[],
        ]) {
          final result = await repo(Rpc((_, _) => answer)).fetch('g-1');
          expect((result as Failed).failure, isA<ValidationFailure>());
        }
      },
    );

    test('a server error is retried like any read', () async {
      var calls = 0;
      final rpc = Rpc((_, _) {
        calls++;
        if (calls == 1) {
          throw const PostgrestException(message: 'down', code: '500');
        }
        return {'linked': false};
      });
      final repository = SupabaseGymCardRepository(_client, rpc: rpc.call);
      expect(await repository.fetch('g-1'), isA<Success<GymCard?>>());
      expect(calls, 2);
    });
  });

  group('unlink', () {
    test('true and false are answers', () async {
      expect(
        (await repo(Rpc((_, _) => true)).unlink('g-1') as Success<bool>).value,
        isTrue,
      );
      expect(
        (await repo(Rpc((_, _) => false)).unlink('g-1') as Success<bool>).value,
        isFalse,
      );
    });

    test('sends the gym and no customer (the server ignores it)', () async {
      final rpc = Rpc((_, _) => true);
      await repo(rpc).unlink('g-1');
      expectCall(rpc, 'unlink_gym_card', {'p_gym_id': 'g-1'});
    });

    test('anything else is a validation failure', () async {
      for (final answer in <Object?>[
        'true',
        1,
        null,
        {'ok': true},
      ]) {
        final result = await repo(Rpc((_, _) => answer)).unlink('g-1');
        expect((result as Failed).failure, isA<ValidationFailure>());
      }
    });
  });

  group('checkIn', () {
    test('pending with its hint', () async {
      final rpc = Rpc(
        (_, _) => {
          'ok': true,
          'status': 'pending',
          'hint': 'active',
          'request_id': 'r-1',
        },
      );
      final result = await repo(rpc).checkIn(testCheckinCode);
      final value = (result as Success<CheckinResult>).value;
      expect(value.alreadyIn, isFalse);
      expect(value.hint, CheckinHint.active);
      expectCall(rpc, 'checkin_request', {'p_code': 'ABCDEFGHJKMNPQRS'});
    });

    test('already in', () async {
      final rpc = Rpc((_, _) => {'ok': true, 'status': 'already_in'});
      final result = await repo(rpc).checkIn(testCheckinCode);
      expect((result as Success<CheckinResult>).value.alreadyIn, isTrue);
    });

    for (final (word, problem) in [
      ('invalid_code', GymCardProblem.invalidCode),
      ('not_member', GymCardProblem.notMember),
      ('not_linked', GymCardProblem.notLinked),
      ('too_many_attempts', GymCardProblem.tooManyAttempts),
    ]) {
      test('$word becomes $problem', () async {
        final rpc = Rpc((_, _) => {'ok': false, 'error': word});
        expect(problemOf(await repo(rpc).checkIn(testCheckinCode)), problem);
      });
    }

    test('odd answers are validation failures', () async {
      for (final answer in <Object?>[
        null,
        'x',
        {'ok': true},
        {'ok': true, 'status': 'recorded'},
        {'ok': true, 'status': 3},
        {'ok': false},
        {'ok': false, 'error': 'nope'},
      ]) {
        final result = await repo(Rpc((_, _) => answer))
            .checkIn(testCheckinCode);
        expect((result as Failed).failure, isA<ValidationFailure>());
      }
    });

    test('is never retried', () async {
      final rpc = Rpc((_, _) => throw const NetworkFailure());
      await SupabaseGymCardRepository(
        _client,
        rpc: rpc.call,
      ).checkIn(testCheckinCode);
      expect(rpc.calls, hasLength(1));
    });
  });

  test('a failure carries no code, name or barcode', () async {
    final rpc = Rpc(
      (_, _) => {'ok': false, 'error': 'invalid_code', 'code': 'K7M2QX'},
    );
    final result = await repo(rpc).link(testLinkCode);
    final failure = (result as Failed).failure;
    expect('${failure.cause}', isNot(contains('K7M2QX')));
    expect(failure.toString(), isNot(contains('K7M2QX')));
  });
}
