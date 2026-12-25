import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/data/repositories/supabase_gym_repository.dart';
import 'package:gym_tracker/features/gym/domain/entities/checkin.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_fee.dart';
import 'package:gym_tracker/features/gym/domain/entities/coaching.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym.dart';
import 'package:gym_tracker/features/gym/domain/entities/invite_code.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/gym/domain/repositories/install_id_store.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../helpers/gym_fakes.dart';

class _Client extends Mock implements SupabaseClient;

class _Auth extends Mock implements GoTrueClient;

class _Functions extends Mock implements FunctionsClient;

class _Ids implements InstallIdStore {
  @override
  Future<String> get() async => 'install-1';
}

User _user({bool anonymous = true}) => User(
  id: 'u1',
  appMetadata: const {},
  userMetadata: const {},
  aud: 'authenticated',
  createdAt: '2026-11-02T00:00:00Z',
  isAnonymous: anonymous,
);

Session _session({bool anonymous = true}) => Session(
  accessToken: 'token',
  tokenType: 'bearer',
  user: _user(anonymous: anonymous),
);

const Map<String, Object> _ok = {
  'ok': true,
  'gym': {'id': 'g1', 'name': 'Iron House', 'history_after_end': 'readable'},
  'membership_id': 'm1',
  'role': 'trainee',
  'permissions': {'edit_targets': true, 'edit_plan': false},
};

FunctionException _http(int status, [Object? details]) =>
    FunctionsHttpException(status: status, details: details);

void main() {
  late _Client client;
  late _Auth auth;
  late _Functions functions;
  Session? current;
  var signIns = 0;
  String? captchaSeen;

  SupabaseGymRepository repo({
    Future<List<Map<String, Object?>>> Function()? rows,
    GymRpc? rpc,
    Future<List<Map<String, Object?>>> Function(String, int)? checkinRows,
    int retries = 0,
  }) => SupabaseGymRepository(
    client,
    _Ids(),
    captchaToken: () async => 'captcha-token',
    membershipRows: rows,
    rpc: rpc,
    checkinRows: checkinRows,
    retries: retries,
  );

  setUp(() {
    client = _Client();
    auth = _Auth();
    functions = _Functions();
    current = null;
    signIns = 0;
    captchaSeen = null;
    when(() => client.auth).thenReturn(auth);
    when(() => client.functions).thenReturn(functions);
    when(() => auth.currentSession).thenAnswer((_) => current);
    when(() => auth.currentUser).thenAnswer((_) => current?.user);
    when(() => auth.signInAnonymously(captchaToken: any(named: 'captchaToken')))
        .thenAnswer((invocation) async {
          signIns++;
          captchaSeen = invocation.namedArguments[#captchaToken] as String?;
          current = _session();
          return AuthResponse(session: current);
        });
    when(auth.signOut).thenAnswer((_) async => current = null);
    when(
      () => functions.invoke(any(), body: any(named: 'body')),
    ).thenAnswer((_) async => const FunctionResponse(data: _ok, status: 200));
  });

  group('redeem', () {
    test('signs in anonymously when there is no session, then joins', () async {
      final result = await repo().redeem(testCode);

      final joined =
          ((result as Success<RedeemOutcome>).value as Joined).joined;
      expect(joined.gym.name, 'Iron House');
      expect(joined.membershipId, 'm1');
      expect(signIns, 1);
      expect(captchaSeen, 'captcha-token', reason: 'the Turnstile seam');
      verify(
        () => functions.invoke(
          'redeem_invite',
          body: {'code': 'K7M2QX', 'install_id': 'install-1'},
        ),
      ).called(1);
    });

    test('keeps the session a person already has (second gym)', () async {
      current = _session();
      await repo().redeem(testCode);
      expect(signIns, 0);
    });

    test('maps every answer of the function to a reason', () async {
      final cases = <(int, Object?, InviteProblem)>[
        (400, {'ok': false, 'error': 'invalid'}, InviteProblem.invalid),
        (404, {'ok': false, 'error': 'not_found'}, InviteProblem.invalid),
        (410, {'ok': false, 'error': 'expired'}, InviteProblem.expired),
        (410, {'ok': false, 'error': 'revoked'}, InviteProblem.expired),
        (409, {'ok': false, 'error': 'used'}, InviteProblem.used),
        (409, {'ok': false, 'error': 'conflict'}, InviteProblem.conflict),
        (409, 'text', InviteProblem.used),
        (429, {'ok': false, 'error': 'throttled'}, InviteProblem.throttled),
      ];
      current = _session();
      for (final (status, details, problem) in cases) {
        when(() => functions.invoke(any(), body: any(named: 'body')))
            .thenThrow(_http(status, details));
        final result = await repo().redeem(testCode);
        expect(
          (result as Failed<RedeemOutcome>).failure,
          isA<InviteFailure>().having((f) => f.problem, 'problem', problem),
          reason: '$status $details',
        );
      }
    });

    test('other statuses stay generic (no guess about the code)', () async {
      current = _session();
      final cases = <(int, Matcher)>[
        (500, isA<ServerFailure>()),
        (503, isA<ServerFailure>()),
        (413, isA<UnknownFailure>()),
        (415, isA<UnknownFailure>()),
        (405, isA<UnknownFailure>()),
        (401, isA<UnauthorizedFailure>()),
      ];
      for (final (status, matcher) in cases) {
        when(() => functions.invoke(any(), body: any(named: 'body')))
            .thenThrow(_http(status));
        // A permanent session is never replaced, so 401 stays a failure.
        current = _session(anonymous: false);
        final result = await repo().redeem(testCode);
        expect(
          (result as Failed<RedeemOutcome>).failure,
          matcher,
          reason: '$status',
        );
      }
    });

    test('no connection is a network failure and is tried again', () async {
      current = _session();
      var calls = 0;
      when(() => functions.invoke(any(), body: any(named: 'body'))).thenAnswer((
        _,
      ) async {
        calls++;
        if (calls == 1) throw const FunctionsFetchException(details: 'down');
        return const FunctionResponse(data: _ok, status: 200);
      });
      final result = await SupabaseGymRepository(
        client,
        _Ids(),
        retries: 1,
      ).redeem(testCode);
      expect(result, isA<Success<RedeemOutcome>>());
      expect(calls, 2, reason: 'the code is not used until the server accepts');
    });

    test('with no connection at all the failure is Network', () async {
      current = _session();
      when(() => functions.invoke(any(), body: any(named: 'body')))
          .thenThrow(const FunctionsFetchException(details: 'down'));
      final result = await repo().redeem(testCode);
      expect((result as Failed<RedeemOutcome>).failure, isA<NetworkFailure>());
    });

    test(
      'a stored anonymous session the server forgot is replaced once',
      () async {
        current = _session();
        var calls = 0;
        when(() => functions.invoke(any(), body: any(named: 'body')))
            .thenAnswer((_) async {
              calls++;
              if (calls == 1) throw _http(401);
              return const FunctionResponse(data: _ok, status: 200);
            });
        final result = await repo().redeem(testCode);
        expect(result, isA<Success<RedeemOutcome>>());
        expect(signIns, 1);
        verify(auth.signOut).called(1);
      },
    );

    test('a forgotten anonymous session is not replaced forever', () async {
      current = _session();
      when(() => functions.invoke(any(), body: any(named: 'body')))
          .thenThrow(_http(401));
      final result = await repo().redeem(testCode);
      expect(
        (result as Failed<RedeemOutcome>).failure,
        isA<UnauthorizedFailure>(),
      );
      expect(signIns, 1, reason: 'one fresh sign-in, then stop');
    });

    test('a permanent session is never replaced on a 401', () async {
      current = _session(anonymous: false);
      when(() => functions.invoke(any(), body: any(named: 'body')))
          .thenThrow(_http(401));
      await repo().redeem(testCode);
      verifyNever(auth.signOut);
      expect(signIns, 0);
    });

    test('a wrong 200 body is a validation failure, not a crash', () async {
      current = _session();
      for (final data in <Object?>[
        null,
        'ok',
        <String, Object?>{},
        {'ok': false},
        {'ok': true, 'membership_id': 'm1'},
      ]) {
        when(() => functions.invoke(any(), body: any(named: 'body')))
            .thenAnswer((_) async => FunctionResponse(data: data, status: 200));
        final result = await repo().redeem(testCode);
        expect(
          (result as Failed<RedeemOutcome>).failure,
          isA<ValidationFailure>(),
          reason: '$data',
        );
      }
    });

    test('a failed sign-in is a failure, not a crash', () async {
      when(
        () => auth.signInAnonymously(captchaToken: any(named: 'captchaToken')),
      ).thenThrow(AuthRetryableFetchException());
      final result = await repo().redeem(testCode);
      expect((result as Failed<RedeemOutcome>).failure, isA<NetworkFailure>());
      verifyNever(() => functions.invoke(any(), body: any(named: 'body')));
    });
  });

  group('inviteFailureFor', () {
    test('says nothing about codes for a missing connection', () {
      expect(
        SupabaseGymRepository.inviteFailureFor(
          const FunctionsFetchException(details: 'x'),
        ),
        isNull,
      );
    });
  });

  group('loadMemberships', () {
    test('without a session there is nothing to ask', () async {
      var asked = false;
      final result = await repo(
        rows: () async {
          asked = true;
          return [];
        },
      ).loadMemberships();
      expect((result as Success<List<Membership>>).value, isEmpty);
      expect(asked, isFalse);
    });

    test('reads the rows', () async {
      current = _session();
      final result = await repo(
        rows: () async => [
          {
            'id': 'm1',
            'role': 'trainee',
            'status': 'active',
            'gyms': {'id': 'g1', 'name': 'Iron House'},
          },
          {
            'id': 'm2',
            'role': 'trainee',
            'status': 'ended',
            'gyms': {'id': 'g2', 'name': 'Peak', 'history_after_end': 'locked'},
          },
        ],
      ).loadMemberships();
      final list = (result as Success<List<Membership>>).value;
      expect(list.map((m) => m.id), ['m1', 'm2']);
      expect(list.last.isLocked, isTrue);
    });

    test('a broken row is a validation failure, not a crash', () async {
      current = _session();
      final result = await repo(
        rows: () async => [
          {'id': 'm1'},
        ],
      ).loadMemberships();
      expect(
        (result as Failed<List<Membership>>).failure,
        isA<ValidationFailure>(),
      );
    });
  });

  group('coach link (202)', () {
    const coachAnswer = <String, Object?>{
      'ok': true,
      'requested': true,
      'request_id': 'r1',
      'coach': {
        'id': 'a1b2c3d4-0000-4000-8000-000000000001',
        'name': 'Sara Ali',
        'logo_path': null,
        'logo_updated_at': null,
        'brand_color': '#2563eb',
      },
    };

    test('a 202 is a request, and nothing is joined', () async {
      current = _session();
      when(() => functions.invoke(any(), body: any(named: 'body'))).thenAnswer(
        (_) async => const FunctionResponse(data: coachAnswer, status: 202),
      );
      final result = await repo().redeem(InviteCode.tryParse('K7M2QXHJ')!);
      final outcome = (result as Success<RedeemOutcome>).value;
      expect(outcome, isA<CoachRequested>());
      final request = (outcome as CoachRequested).request;
      expect(request.requestId, 'r1');
      expect(request.coachName, 'Sara Ali');
      expect(request.brandColor, '#2563eb');
      verify(
        () => functions.invoke(
          'redeem_invite',
          body: {'code': 'K7M2QXHJ', 'install_id': 'install-1'},
        ),
      ).called(1);
    });

    test('a malformed 202 is a validation failure', () async {
      current = _session();
      for (final data in <Object?>[
        {'ok': true, 'requested': true},
        {
          'ok': true,
          'requested': true,
          'request_id': 5,
          'coach': <String, Object?>{},
        },
        {
          'ok': true,
          'requested': true,
          'request_id': '',
          'coach': <String, Object?>{},
        },
        {
          'ok': true,
          'requested': true,
          'request_id': 'r1',
          'coach': {'id': 'c', 'name': ''},
        },
        {
          'ok': true,
          'requested': true,
          'request_id': 'r1',
          'coach': {'id': 7, 'name': 'x'},
        },
        {'ok': true, 'requested': true, 'request_id': 'r1', 'coach': 'x'},
        {
          'ok': true,
          'requested': true,
          'request_id': 'r' * 100,
          'coach': <String, Object?>{},
        },
      ]) {
        when(() => functions.invoke(any(), body: any(named: 'body')))
            .thenAnswer((_) async => FunctionResponse(data: data, status: 202));
        final result = await repo().redeem(testCode);
        expect(
          (result as Failed<RedeemOutcome>).failure,
          isA<ValidationFailure>(),
          reason: '$data',
        );
      }
    });

    test('hostile logo and colour values are dropped, not trusted', () async {
      current = _session();
      when(() => functions.invoke(any(), body: any(named: 'body'))).thenAnswer(
        (_) async => const FunctionResponse(
          data: {
            'ok': true,
            'requested': true,
            'request_id': 'r1',
            'coach': {
              'id': 'a1b2c3d4-0000-4000-8000-000000000001',
              'name': 'Sara',
              'logo_path': '../../etc/passwd',
              'logo_updated_at': 'not a date',
              'brand_color': 'red; drop',
            },
          },
          status: 202,
        ),
      );
      final result = await repo().redeem(InviteCode.tryParse('K7M2QXHJ')!);
      final request =
          ((result as Success<RedeemOutcome>).value as CoachRequested).request;
      expect(request.logoPath, isNull);
      expect(request.logoUpdatedAt, isNull);
      expect(request.brandColor, isNull);
    });

    test('requests_full (409) and too_many_requests (429)', () async {
      current = _session();
      final cases = <(int, Object?, Matcher)>[
        (
          409,
          {'ok': false, 'error': 'requests_full'},
          isA<CoachRequestFailure>().having(
            (f) => f.problem,
            'problem',
            CoachRequestProblem.requestsFull,
          ),
        ),
        (
          429,
          {'ok': false, 'error': 'too_many_requests'},
          isA<CoachRequestFailure>().having(
            (f) => f.problem,
            'problem',
            CoachRequestProblem.tooManyRequests,
          ),
        ),
        // the old answers are unchanged
        (409, {'ok': false, 'error': 'conflict'}, isA<InviteFailure>()),
        (429, {'ok': false, 'error': 'throttled'}, isA<InviteFailure>()),
      ];
      for (final (status, details, matcher) in cases) {
        when(() => functions.invoke(any(), body: any(named: 'body')))
            .thenThrow(_http(status, details));
        final result = await repo().redeem(InviteCode.tryParse('K7M2QXHJ')!);
        expect(
          (result as Failed<RedeemOutcome>).failure,
          matcher,
          reason: '$status $details',
        );
      }
    });
  });

  group('coaching RPCs', () {
    late List<(String, Map<String, Object?>)> calls;
    late Object? answer;

    GymRpc rpc() => (fn, params) async {
      calls.add((fn, params));
      return answer;
    };

    setUp(() {
      calls = [];
      current = _session();
    });

    test('set_coach_request_name sends the id and the name', () async {
      answer = {'ok': true};
      final result = await repo(rpc: rpc()).setCoachRequestName('r1', 'Ali');
      expect(result, isA<Success<void>>());
      expect(calls.single.$1, 'set_coach_request_name');
      expect(calls.single.$2, {'p_request': 'r1', 'p_name': 'Ali'});
    });

    test('bad_name is a validation failure, not_found a missing one', () async {
      answer = {'ok': false, 'error': 'bad_name'};
      expect(
        (await repo(
          rpc: rpc(),
        ).setCoachRequestName('r1', 'x') as Failed).failure,
        isA<ValidationFailure>(),
      );
      answer = {'ok': false, 'error': 'not_found'};
      expect(
        (await repo(
          rpc: rpc(),
        ).setCoachRequestName('r1', 'x') as Failed).failure,
        isA<NotFoundFailure>(),
      );
    });

    test('an answered request is not an error to cancel or rename', () async {
      answer = {'ok': false, 'error': 'already_decided'};
      expect(
        await repo(rpc: rpc()).cancelCoachRequest('r1'),
        isA<Success<void>>(),
      );
      expect(
        await repo(rpc: rpc()).setCoachRequestName('r1', 'Ali'),
        isA<Success<void>>(),
      );
    });

    test('an unknown or malformed answer is a validation failure', () async {
      for (final a in <Object?>[
        null,
        'ok',
        5,
        {'ok': false, 'error': 'weird'},
        {'ok': false},
        <Object?>[],
      ]) {
        answer = a;
        final result = await repo(rpc: rpc()).cancelCoachRequest('r1');
        expect(
          (result as Failed).failure,
          isA<ValidationFailure>(),
          reason: '$a',
        );
      }
    });

    test('my_coach_join_requests reads the rows, hostile ones fail', () async {
      answer = [
        {
          'id': 'r1',
          'gym_id': 'g1',
          'coach_name': 'Sara',
          'status': 'pending',
          'created_at': '2026-12-18T10:00:00Z',
        },
        {'id': 'r2', 'gym_id': 'g2', 'coach_name': 'Omar', 'status': 'weird'},
      ];
      final list =
          (await repo(rpc: rpc()).loadCoachRequests()
                  as Success<List<CoachJoinRequest>>)
              .value;
      expect(list.map((r) => r.status), [
        CoachRequestStatus.pending,
        CoachRequestStatus.expired,
      ]);
      expect(calls.single.$1, 'my_coach_join_requests');

      for (final bad in <Object?>[
        {'id': 'r'},
        'text',
        [
          {'id': 'r1', 'gym_id': 'g', 'coach_name': ''},
        ],
        [
          {'id': 5, 'gym_id': 'g', 'coach_name': 'x'},
        ],
      ]) {
        answer = bad;
        final result = await repo(rpc: rpc()).loadCoachRequests();
        expect(
          (result as Failed).failure,
          isA<ValidationFailure>(),
          reason: '$bad',
        );
      }
    });

    test('without a session there are no requests to ask for', () async {
      current = null;
      final result = await repo(rpc: rpc()).loadCoachRequests();
      expect((result as Success<List<CoachJoinRequest>>).value, isEmpty);
      expect(calls, isEmpty);
    });

    test('my_coaching reads the sharing time and a safe phone', () async {
      answer = {
        'ok': true,
        'shares_solo_since': '2026-12-01T10:00:00Z',
        'contact_phone': '+201001234567',
      };
      final info = (await repo(
        rpc: rpc(),
      ).loadCoaching('m1') as Success<CoachingInfo>).value;
      expect(info.sharing, isTrue);
      expect(info.contactPhone, '+201001234567');
      expect(calls.single.$1, 'my_coaching');
      expect(calls.single.$2, {'p_membership': 'm1'});

      answer = {
        'ok': true,
        'shares_solo_since': null,
        'contact_phone': '<b>1</b>',
      };
      final other = (await repo(
        rpc: rpc(),
      ).loadCoaching('m1') as Success<CoachingInfo>).value;
      expect(other.sharing, isFalse);
      expect(other.contactPhone, isNull, reason: 'not a phone: dropped');

      answer = {'ok': false, 'error': 'not_found'};
      expect(
        (await repo(rpc: rpc()).loadCoaching('m1') as Failed).failure,
        isA<NotFoundFailure>(),
      );
    });

    test('set_coach_sharing and leave_gym send the membership', () async {
      answer = {'ok': true};
      expect(
        await repo(rpc: rpc()).setCoachSharing('m1', on: true),
        isA<Success<void>>(),
      );
      expect(calls.last.$1, 'set_coach_sharing');
      expect(calls.last.$2, {'p_membership': 'm1', 'p_on': true});
      answer = null;
      expect(await repo(rpc: rpc()).leave('m1'), isA<Success<void>>());
      expect(calls.last.$1, 'leave_gym');
      expect(calls.last.$2, {'p_membership_id': 'm1'});
    });

    test('a server error is a failure, never a throw', () async {
      final result = await repo(
        rpc: (fn, params) async =>
            throw const PostgrestException(message: 'boom', code: '22023'),
      ).leave('m1');
      expect((result as Failed).failure, isA<ValidationFailure>());
    });
  });

  group('weekly check-in RPCs', () {
    late List<(String, Map<String, Object?>)> calls;
    late Object? answer;
    const entry = '11111111-2222-4333-8444-555555555555';

    GymRpc rpc() => (fn, params) async {
      calls.add((fn, params));
      return answer;
    };

    setUp(() {
      calls = [];
      current = _session();
    });

    test('my_checkin_state reads the window', () async {
      answer = {
        'ok': true,
        'week_start': '2026-12-12',
        'due': '2026-12-18',
        'opens': '2026-12-17T22:00:00+00:00',
        'closes': '2026-12-20T21:59:59.999+00:00',
        'open': true,
        'submitted': true,
        'checkin_id': 'c1',
      };
      final state = (await repo(
        rpc: rpc(),
      ).loadCheckinState('m1') as Success<CheckinState>).value;
      expect(state.open, isTrue);
      expect(state.checkinId, 'c1');
      expect(calls.single.$1, 'my_checkin_state');
      expect(calls.single.$2, {'p_membership': 'm1'});
    });

    test('my_coach_fee reads a date and nothing else', () async {
      answer = {'ok': true, 'paid_until': '2027-01-15'};
      final fee = (await repo(
        rpc: rpc(),
      ).loadCoachFee('m1') as Success<CoachFeeStatus?>).value;
      expect(fee?.paidUntil, DateTime(2027, 1, 15));
      expect(calls.single.$1, 'my_coach_fee');
      expect(calls.single.$2, {'p_membership': 'm1'});
      answer = {'ok': true, 'paid_until': null};
      expect(
        (await repo(
          rpc: rpc(),
        ).loadCoachFee('m1') as Success<CoachFeeStatus?>).value,
        isNull,
      );
    });

    test('my_coach_fee: not found and a wrong shape are failures', () async {
      answer = {'ok': false, 'error': 'not_found'};
      expect(
        (await repo(rpc: rpc()).loadCoachFee('m1') as Failed).failure,
        isA<NotFoundFailure>(),
      );
      answer = {'ok': true, 'paid_until': 'tomorrow'};
      expect(
        (await repo(rpc: rpc()).loadCoachFee('m1') as Failed).failure,
        isA<ValidationFailure>(),
      );
    });

    test('a window of the wrong shape is a validation failure', () async {
      answer = {'ok': true, 'week_start': 'x'};
      expect(
        (await repo(rpc: rpc()).loadCheckinState('m1') as Failed).failure,
        isA<ValidationFailure>(),
      );
      answer = {'ok': false, 'error': 'not_found'};
      expect(
        (await repo(rpc: rpc()).loadCheckinState('m1') as Failed).failure,
        isA<NotFoundFailure>(),
      );
    });

    test(
      'the list asks for the membership, newest 12, and drops bad rows',
      () async {
        String? asked;
        int? limit;
        final result = await repo(
          checkinRows: (id, n) async {
            asked = id;
            limit = n;
            return [
              {
                'id': 'c2',
                'week_start': '2026-12-12',
                'submitted_at': '2026-12-18T09:00:00+00:00',
                'mood': 4,
              },
              {'id': 'bad', 'mood': 9},
              {
                'id': 'c1',
                'week_start': '2026-12-05',
                'submitted_at': '2026-12-11T09:00:00+00:00',
                'mood': 2,
                'coach_reply': 'Keep going',
              },
            ];
          },
        ).loadCheckins('m1');
        final list = (result as Success<List<Checkin>>).value;
        expect([for (final c in list) c.id], ['c2', 'c1']);
        expect(list.last.coachReply, 'Keep going');
        expect(asked, 'm1');
        expect(limit, 12);
      },
    );

    test('a failing read is a failure, never a throw', () async {
      final result = await repo(
        checkinRows: (_, _) async =>
            throw const PostgrestException(message: 'no', code: '42501'),
      ).loadCheckins('m1');
      expect((result as Failed).failure, isA<UnauthorizedFailure>());
    });

    test(
      'submit_checkin sends exactly the draft keys, with photo_ids',
      () async {
        answer = {'ok': true, 'id': 'c9', 'week_start': '2026-12-12'};
        final result = await repo(rpc: rpc()).submitCheckin(
          'm1',
          const CheckinDraft(
            mood: 4,
            sleep: 2,
            adherence: 70,
            notes: ' good ',
            entryId: entry,
            photoIds: ['aaaaaaaa-1111-4111-8111-aaaaaaaaaaaa'],
          ),
        );
        expect((result as Success<CheckinReceipt>).value.id, 'c9');
        expect(calls.single.$1, 'submit_checkin');
        expect(calls.single.$2, {
          'p_membership': 'm1',
          'p_payload': {
            'mood': 4,
            'sleep': 2,
            'adherence': 70,
            'notes': 'good',
            'entry_id': entry,
            'photo_ids': ['aaaaaaaa-1111-4111-8111-aaaaaaaaaaaa'],
          },
        });
      },
    );

    test('a draft the server would refuse is not sent at all', () async {
      for (final draft in [
        const CheckinDraft(mood: null),
        const CheckinDraft(mood: 3, adherence: 15),
        const CheckinDraft(mood: 3, notes: 'a\u202eb'),
      ]) {
        final result = await repo(rpc: rpc()).submitCheckin('m1', draft);
        expect((result as Failed).failure, isA<ValidationFailure>());
      }
      expect(calls, isEmpty);
    });

    test('server words become failures', () async {
      const draft = CheckinDraft(mood: 3);
      Future<AppFailure> failure(Object? reply) async {
        answer = reply;
        return (await repo(
          rpc: rpc(),
        ).submitCheckin('m1', draft) as Failed).failure;
      }

      expect(
        await failure({'ok': false, 'error': 'closed'}),
        isA<CheckinFailure>().having(
          (f) => f.problem,
          'problem',
          CheckinProblem.closed,
        ),
      );
      expect(
        await failure({'ok': false, 'error': 'closed', 'opens': 'x'}),
        isA<CheckinFailure>(),
      );
      expect(
        await failure({'ok': false, 'error': 'too_many'}),
        isA<CheckinFailure>().having(
          (f) => f.problem,
          'problem',
          CheckinProblem.tooMany,
        ),
      );
      expect(
        await failure({'ok': false, 'error': 'invalid_entry'}),
        isA<CheckinFailure>().having(
          (f) => f.problem,
          'problem',
          CheckinProblem.invalidEntry,
        ),
      );
      expect(
        await failure({'ok': false, 'error': 'invalid'}),
        isA<ValidationFailure>(),
      );
      expect(
        await failure({'ok': false, 'error': 'invalid_photos'}),
        isA<ValidationFailure>(),
      );
      expect(
        await failure({'ok': false, 'error': 'not_found'}),
        isA<NotFoundFailure>(),
      );
      expect(
        await failure({'ok': false, 'error': 'weird'}),
        isA<ValidationFailure>(),
      );
      expect(await failure(null), isA<ValidationFailure>());
      expect(
        await failure({'ok': true}),
        isA<ValidationFailure>(),
        reason: 'sent, but no id',
      );
    });

    test(
      'stop_sharing_checkin asks for the body, or all with photos',
      () async {
        answer = {'ok': true};
        expect(
          await repo(rpc: rpc()).stopSharingCheckin('c1', withPhotos: false),
          isA<Success<void>>(),
        );
        expect(calls.single.$1, 'stop_sharing_checkin');
        expect(calls.single.$2, {'p_checkin': 'c1', 'p_what': 'body'});
        calls.clear();
        await repo(rpc: rpc()).stopSharingCheckin('c1', withPhotos: true);
        expect(calls.single.$2, {'p_checkin': 'c1', 'p_what': 'all'});
        answer = {'ok': false, 'error': 'not_found'};
        expect(
          (await repo(
            rpc: rpc(),
          ).stopSharingCheckin('c1', withPhotos: false) as Failed).failure,
          isA<NotFoundFailure>(),
        );
      },
    );

    test("stop_sharing_checkin takes the week's nutrition alone", () async {
      answer = {'ok': true};
      expect(
        await repo(rpc: rpc()).removeCheckinNutrition('c1'),
        isA<Success<void>>(),
      );
      expect(calls.single.$2, {'p_checkin': 'c1', 'p_what': 'nutrition'});
    });

    test('offline is a network failure', () async {
      final result = await repo(
        rpc: (fn, params) async => throw const SocketException('x'),
      ).submitCheckin('m1', const CheckinDraft(mood: 3));
      expect((result as Failed).failure, isA<NetworkFailure>());
    });
  });

  group('memberships with a coach space', () {
    test('kind comes from the gyms row; unknown is a gym', () async {
      current = _session();
      final result = await repo(
        rows: () async => [
          {
            'id': 'm1',
            'role': 'trainee',
            'status': 'active',
            'gyms': {'id': 'g1', 'name': 'Sara', 'kind': 'coach'},
          },
          {
            'id': 'm2',
            'role': 'trainee',
            'status': 'active',
            'gyms': {'id': 'g2', 'name': 'Peak', 'kind': 'spaceship'},
          },
          {
            'id': 'm3',
            'role': 'trainee',
            'status': 'active',
            'gyms': {'id': 'g3', 'name': 'Old', 'kind': 7},
          },
        ],
      ).loadMemberships();
      final list = (result as Success<List<Membership>>).value;
      expect(list.map((m) => m.gym.kind), [
        GymKind.coach,
        GymKind.gym,
        GymKind.gym,
      ]);
    });
  });
}
