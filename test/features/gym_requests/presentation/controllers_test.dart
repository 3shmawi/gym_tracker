import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/data/repositories/in_memory_gym_local_repository.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_role.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/gym/domain/entities/workspace.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/member_request.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/pay_options.dart';
import 'package:gym_tracker/features/gym_requests/presentation/freeze_controller.dart';
import 'package:gym_tracker/features/gym_requests/presentation/gym_requests_providers.dart';
import 'package:gym_tracker/features/gym_requests/presentation/renew_controller.dart';
import 'package:gym_tracker/features/gym_requests/presentation/requests_controller.dart';

import '../../../helpers/gym_fakes.dart';
import '../fakes.dart';

void main() {
  late FakeGymRequestsRepository server;
  late PayOptions options;

  Future<ProviderContainer> container({List<Membership>? memberships}) async {
    final all = memberships ?? [member()];
    final c = ProviderContainer(
      overrides: <Override>[
        gymRequestsRepositoryProvider.overrideWithValue(server),
        payOptionsProvider.overrideWith((ref) async => options),
        accountRepositoryProvider.overrideWithValue(
          FakeAccountRepository(emailSession),
        ),
        gymLocalRepositoryProvider.overrideWithValue(
          InMemoryGymLocalRepository(
            workspace: const GymWorkspace('m1'),
            memberships: all,
          ),
        ),
        gymRepositoryProvider.overrideWithValue(
          FakeGymRepository(memberships: Success(all)),
        ),
      ],
    );
    addTearDown(c.dispose);
    await c.read(gymControllerProvider.future);
    await c.read(payOptionsProvider.future);
    return c;
  }

  setUp(() {
    server = FakeGymRequestsRepository();
    options = sampleOptions();
  });
  tearDown(FeatureFlags.overrides.clear);

  group('RenewController', () {
    test('starts on the packages; two ways to pay: none chosen', () async {
      final c = await container();
      final sub = c.listen(renewControllerProvider, (_, _) {});
      final state = c.read(renewControllerProvider);
      expect(state.step, RenewStep.package);
      expect(state.method, isNull);
      expect(state.paid, isFalse);
      sub.close();
    });

    test('one way to pay is chosen for the member', () async {
      options = sampleOptions(wallet: null);
      final c = await container();
      final sub = c.listen(renewControllerProvider, (_, _) {});
      expect(c.read(renewControllerProvider).method, PayMethod.instapay);
      sub.close();
    });

    test('next needs a package; back clears "I paid"', () async {
      final c = await container();
      final sub = c.listen(renewControllerProvider, (_, _) {});
      final controller = c.read(renewControllerProvider.notifier)..next();
      expect(c.read(renewControllerProvider).step, RenewStep.package);
      controller
        ..pick(monthly)
        ..next();
      expect(c.read(renewControllerProvider).step, RenewStep.pay);
      controller.setPaid(paid: true);
      expect(controller.back(), isTrue);
      final state = c.read(renewControllerProvider);
      expect(state.step, RenewStep.package);
      expect(state.paid, isFalse);
      expect(state.package, monthly);
      expect(controller.back(), isFalse);
      sub.close();
    });

    test('sends nothing before "I paid" is ticked', () async {
      final c = await container();
      final sub = c.listen(renewControllerProvider, (_, _) {});
      c.read(renewControllerProvider.notifier)
        ..pick(monthly)
        ..next()
        ..chooseMethod(PayMethod.wallet);
      await c
          .read(renewControllerProvider.notifier)
          .submit(payer: 'Ahmed', reference: '');
      expect(server.renewals, isEmpty);
      sub.close();
    });

    test('sends for the card gym and finishes', () async {
      final c = await container();
      final sub = c.listen(renewControllerProvider, (_, _) {});
      final controller = c.read(renewControllerProvider.notifier)
        ..pick(quarter)
        ..next()
        ..chooseMethod(PayMethod.wallet)
        ..setPaid(paid: true);
      await controller.submit(payer: ' Ahmed Samir ', reference: 'AB-12');
      final sent = server.renewals.single;
      expect(sent.gymId, 'g-m1');
      expect(sent.input.packageId, quarter.id);
      expect(sent.input.method, PayMethod.wallet);
      expect(sent.input.payer, 'Ahmed Samir');
      expect(sent.input.reference, 'AB-12');
      final state = c.read(renewControllerProvider);
      expect(state.step, RenewStep.done);
      expect(state.busy, isFalse);
      sub.close();
    });

    test('a refusal stays on the form with its problem', () async {
      server.createResult = refused(MemberRequestProblem.limitOpen);
      final c = await container();
      final sub = c.listen(renewControllerProvider, (_, _) {});
      final controller = c.read(renewControllerProvider.notifier)
        ..pick(monthly)
        ..next()
        ..chooseMethod(PayMethod.instapay)
        ..setPaid(paid: true);
      await controller.submit(payer: 'Ahmed', reference: '');
      final state = c.read(renewControllerProvider);
      expect(state.step, RenewStep.pay);
      expect(state.busy, isFalse);
      expect(
        (state.failure! as MemberRequestFailure).problem,
        MemberRequestProblem.limitOpen,
      );
      controller.setPaid(paid: true);
      expect(c.read(renewControllerProvider).failure, isNull);
      sub.close();
    });

    test('a hostile payer is refused here, before any call', () async {
      final c = await container();
      final sub = c.listen(renewControllerProvider, (_, _) {});
      final controller = c.read(renewControllerProvider.notifier)
        ..pick(monthly)
        ..next()
        ..chooseMethod(PayMethod.instapay)
        ..setPaid(paid: true);
      await controller.submit(payer: '\u202E', reference: '');
      expect(server.renewals, isEmpty);
      expect(
        (c.read(renewControllerProvider).failure! as MemberRequestFailure)
            .problem,
        MemberRequestProblem.badPayer,
      );
      sub.close();
    });

    test('a second tap while sending does nothing', () async {
      final c = await container();
      final sub = c.listen(renewControllerProvider, (_, _) {});
      final controller = c.read(renewControllerProvider.notifier)
        ..pick(monthly)
        ..next()
        ..chooseMethod(PayMethod.instapay)
        ..setPaid(paid: true);
      server.hold = Completer<void>();
      final first = controller.submit(payer: 'Ahmed', reference: '');
      await Future<void>.delayed(Duration.zero);
      expect(c.read(renewControllerProvider).busy, isTrue);
      await controller.submit(payer: 'Ahmed', reference: '');
      controller.setPaid(paid: false);
      expect(c.read(renewControllerProvider).paid, isTrue);
      server.hold!.complete();
      await first;
      expect(server.renewals, hasLength(1));
      sub.close();
    });

    test('a captain (no card gym) sends nothing', () async {
      final c = await container(memberships: [member(role: GymRole.captain)]);
      final sub = c.listen(renewControllerProvider, (_, _) {});
      final controller = c.read(renewControllerProvider.notifier)
        ..pick(monthly)
        ..next()
        ..chooseMethod(PayMethod.instapay)
        ..setPaid(paid: true);
      await controller.submit(payer: 'Ahmed', reference: '');
      expect(server.renewals, isEmpty);
      sub.close();
    });
  });

  group('FreezeController', () {
    test('sends the reason for the card gym and finishes', () async {
      final c = await container();
      final sub = c.listen(freezeControllerProvider, (_, _) {});
      await c
          .read(freezeControllerProvider.notifier)
          .submit(reason: ' Travel ');
      expect(server.freezes.single, (gymId: 'g-m1', reason: 'Travel'));
      expect(c.read(freezeControllerProvider).done, isTrue);
      sub.close();
    });

    test('a refusal is kept until the member edits', () async {
      server.createResult = refused(MemberRequestProblem.notActive);
      final c = await container();
      final sub = c.listen(freezeControllerProvider, (_, _) {});
      final controller = c.read(freezeControllerProvider.notifier);
      await controller.submit(reason: '');
      final state = c.read(freezeControllerProvider);
      expect(state.done, isFalse);
      expect(
        (state.failure! as MemberRequestFailure).problem,
        MemberRequestProblem.notActive,
      );
      controller.clearFailure();
      expect(c.read(freezeControllerProvider).failure, isNull);
      sub.close();
    });

    test('a reason over 200 characters is not sent', () async {
      final c = await container();
      final sub = c.listen(freezeControllerProvider, (_, _) {});
      await c.read(freezeControllerProvider.notifier).submit(reason: 'a' * 201);
      expect(server.freezes, isEmpty);
      expect(c.read(freezeControllerProvider).failure, isNotNull);
      sub.close();
    });

    test('a second send after done does nothing', () async {
      final c = await container();
      final sub = c.listen(freezeControllerProvider, (_, _) {});
      final controller = c.read(freezeControllerProvider.notifier);
      await controller.submit(reason: '');
      await controller.submit(reason: '');
      expect(server.freezes, hasLength(1));
      sub.close();
    });
  });

  group('MyRequestsController', () {
    test('loads the list for the card gym', () async {
      server.listResult = Success([sampleRequest('r1')]);
      final c = await container();
      final sub = c.listen(myRequestsControllerProvider, (_, _) {});
      final load = await c.read(myRequestsControllerProvider.future);
      expect(load.items.single.id, 'r1');
      expect(load.fromMemory, isFalse);
      expect(server.listed, ['g-m1']);
      sub.close();
    });

    test('offline: the list kept in memory, with its note', () async {
      server.listResult = Success([sampleRequest('r1')]);
      final c = await container();
      var sub = c.listen(myRequestsControllerProvider, (_, _) {});
      await c.read(myRequestsControllerProvider.future);
      sub.close();
      await Future<void>.delayed(Duration.zero);
      server.listResult = requestsOffline;
      sub = c.listen(myRequestsControllerProvider, (_, _) {});
      final load = await c.read(myRequestsControllerProvider.future);
      expect(load.fromMemory, isTrue);
      expect(load.items.single.id, 'r1');
      sub.close();
    });

    test('offline with nothing kept: the failure', () async {
      server.listResult = requestsOffline;
      final c = await container();
      final sub = c.listen(myRequestsControllerProvider, (_, _) {});
      await expectLater(
        c.read(myRequestsControllerProvider.future),
        throwsA(isA<NetworkFailure>()),
      );
      sub.close();
    });

    test('a captain: not found', () async {
      final c = await container(memberships: [member(role: GymRole.captain)]);
      final sub = c.listen(myRequestsControllerProvider, (_, _) {});
      await expectLater(
        c.read(myRequestsControllerProvider.future),
        throwsA(isA<NotFoundFailure>()),
      );
      sub.close();
    });

    test('cancel asks the server, then the list shows the new state', () async {
      server.listResult = Success([sampleRequest('r1')]);
      final c = await container();
      final sub = c.listen(myRequestsControllerProvider, (_, _) {});
      await c.read(myRequestsControllerProvider.future);
      server.listResult = Success([
        sampleRequest('r1', status: RequestStatus.cancelled),
      ]);
      final result = await c
          .read(myRequestsControllerProvider.notifier)
          .cancel(sampleRequest('r1'));
      expect(result, isA<Success<void>>());
      expect(server.cancelled, ['r1']);
      final load = await c.read(myRequestsControllerProvider.future);
      expect(load.items.single.status, RequestStatus.cancelled);
      expect(load.cancellingId, isNull);
      sub.close();
    });

    test(
      'a request the gym already answered reloads with the answer',
      () async {
        server.listResult = Success([sampleRequest('r1')]);
        final c = await container();
        final sub = c.listen(myRequestsControllerProvider, (_, _) {});
        await c.read(myRequestsControllerProvider.future);
        server
          ..cancelResult = refused(MemberRequestProblem.notOpen)
          ..listResult = Success([
            sampleRequest('r1', status: RequestStatus.accepted),
          ]);
        final result = await c
            .read(myRequestsControllerProvider.notifier)
            .cancel(sampleRequest('r1'));
        expect(result, isA<Failed<void>>());
        final load = await c.read(myRequestsControllerProvider.future);
        expect(load.items.single.status, RequestStatus.accepted);
        sub.close();
      },
    );

    test('another failure keeps the list and frees the button', () async {
      server.listResult = Success([sampleRequest('r1')]);
      final c = await container();
      final sub = c.listen(myRequestsControllerProvider, (_, _) {});
      await c.read(myRequestsControllerProvider.future);
      server.cancelResult = const Failed(NetworkFailure());
      await c
          .read(myRequestsControllerProvider.notifier)
          .cancel(sampleRequest('r1'));
      final load = c.read(myRequestsControllerProvider).value!;
      expect(load.items.single.status, RequestStatus.pending);
      expect(load.cancellingId, isNull);
      sub.close();
    });
  });

  group('payOptionsProvider (real wiring)', () {
    Future<ProviderContainer> real({required bool flag}) async {
      FeatureFlags.overrides[Flags.gymRequests] = flag;
      final all = [member()];
      final c = ProviderContainer(
        overrides: <Override>[
          gymRequestsRepositoryProvider.overrideWithValue(server),
          accountRepositoryProvider.overrideWithValue(
            FakeAccountRepository(emailSession),
          ),
          gymLocalRepositoryProvider.overrideWithValue(
            InMemoryGymLocalRepository(
              workspace: const GymWorkspace('m1'),
              memberships: all,
            ),
          ),
          gymRepositoryProvider.overrideWithValue(
            FakeGymRepository(memberships: Success(all)),
          ),
        ],
      );
      addTearDown(c.dispose);
      await c.read(gymControllerProvider.future);
      c.listen(gymRequestsEnabledProvider, (_, _) {});
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      return c;
    }

    test('flag off: nothing is asked', () async {
      final c = await real(flag: false);
      expect(await c.read(payOptionsProvider.future), isNull);
      expect(server.optionsAsked, isEmpty);
    });

    test('flag on: asks the server for the card gym', () async {
      final c = await real(flag: true);
      final value = await c.read(payOptionsProvider.future);
      expect(value, sampleOptions());
      expect(server.optionsAsked, ['g-m1']);
    });

    test('flag on, server down: null (no buttons), no crash', () async {
      server.optionsResult = const Failed(NetworkFailure());
      final c = await real(flag: true);
      expect(await c.read(payOptionsProvider.future), isNull);
    });
  });
}
