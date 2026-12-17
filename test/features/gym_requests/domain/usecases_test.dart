import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/member_request.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/pay_options.dart';
import 'package:gym_tracker/features/gym_requests/domain/usecases/gym_requests_usecases.dart';

import '../fakes.dart';

MemberRequestProblem? problemOf<T>(Result<T> result) => switch (result) {
  Failed(:final failure) when failure is MemberRequestFailure =>
    failure.problem,
  _ => null,
};

void main() {
  late FakeGymRequestsRepository server;
  setUp(() => server = FakeGymRequestsRepository());

  group('CreateRenewRequest', () {
    test('sends the cleaned values', () async {
      final result = await CreateRenewRequest(server)(
        'g1',
        package: monthly,
        method: PayMethod.instapay,
        payer: '  Ahmed Samir ',
        reference: ' AB-12 ',
      );
      expect(result, isA<Success<String>>());
      final sent = server.renewals.single;
      expect(sent.gymId, 'g1');
      expect(sent.input.packageId, 'p-month');
      expect(sent.input.method, PayMethod.instapay);
      expect(sent.input.payer, 'Ahmed Samir');
      expect(sent.input.reference, 'AB-12');
    });

    test('an empty or hostile payer never reaches the server', () async {
      for (final payer in ['', '   ', '\u202E', 'a' * 61]) {
        final result = await CreateRenewRequest(server)(
          'g1',
          package: monthly,
          method: PayMethod.wallet,
          payer: payer,
          reference: '',
        );
        expect(problemOf(result), MemberRequestProblem.badPayer);
      }
      expect(server.renewals, isEmpty);
    });

    test('a bad reference never reaches the server', () async {
      for (final reference in ["x'; --", 'a b', 'a' * 41, 'مرجع']) {
        final result = await CreateRenewRequest(server)(
          'g1',
          package: monthly,
          method: PayMethod.wallet,
          payer: 'Ahmed',
          reference: reference,
        );
        expect(problemOf(result), MemberRequestProblem.badReference);
      }
      expect(server.renewals, isEmpty);
    });

    test("the server's refusal comes back as it is", () async {
      server.createResult = refused(MemberRequestProblem.limitOpen);
      final result = await CreateRenewRequest(server)(
        'g1',
        package: monthly,
        method: PayMethod.wallet,
        payer: 'Ahmed',
        reference: '',
      );
      expect(problemOf(result), MemberRequestProblem.limitOpen);
    });
  });

  group('CreateFreezeRequest', () {
    test('sends the cleaned reason, or none', () async {
      await CreateFreezeRequest(server)('g1', reason: '  Travel ');
      await CreateFreezeRequest(server)('g1', reason: '');
      expect(server.freezes.map((f) => f.reason), ['Travel', '']);
    });

    test('a reason over 200 characters is not sent', () async {
      final result = await CreateFreezeRequest(server)('g1', reason: 'a' * 201);
      expect(problemOf(result), MemberRequestProblem.badReason);
      expect(server.freezes, isEmpty);
    });
  });

  test('CancelRequest asks the server for that request', () async {
    await CancelRequest(server)('r1');
    expect(server.cancelled, ['r1']);
  });

  group('LoadMyRequests', () {
    test('keeps the list for this run and shows it when offline', () async {
      final memory = <String, List<Object?>>{};
      server.listResult = Success([sampleRequest('r1')]);
      final load = LoadMyRequests(server, memory.cast());
      final first = await load(
        'g1',
      ) as Success<({List<MemberRequest> items, bool fromMemory})>;
      expect(first.value.fromMemory, isFalse);
      server.listResult = requestsOffline;
      final second = await load(
        'g1',
      ) as Success<({List<MemberRequest> items, bool fromMemory})>;
      expect(second.value.fromMemory, isTrue);
      expect(second.value.items.single.id, 'r1');
    });

    test('offline with nothing kept is the failure', () async {
      server.listResult = requestsOffline;
      final result = await LoadMyRequests(server, {})('g1');
      expect(result, isA<Failed<Object?>>());
    });

    test('a refusal is never hidden by an old list', () async {
      final memory = {
        'g1': [sampleRequest('r1')],
      };
      server.listResult = const Failed(UnauthorizedFailure());
      final result = await LoadMyRequests(server, memory)('g1');
      expect(result, isA<Failed<Object?>>());
    });
  });
}
