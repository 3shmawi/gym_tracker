import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/feature_flags/feature_flags.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/data/repositories/in_memory_gym_local_repository.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_fee.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_signal.dart';
import 'package:gym_tracker/features/gym/domain/entities/workspace.dart';
import 'package:gym_tracker/features/gym/presentation/coach_fee_providers.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/gym/presentation/live_updates.dart';

import '../../../helpers/gym_fakes.dart';

void main() {
  late FakeGymRepository gyms;

  ProviderContainer container() {
    final all = [member(gymId: 'g1'), coachMember()];
    final c = ProviderContainer(
      overrides: <Override>[
        accountRepositoryProvider.overrideWithValue(
          FakeAccountRepository(emailSession),
        ),
        gymLocalRepositoryProvider.overrideWithValue(
          InMemoryGymLocalRepository(
            workspace: const GymWorkspace('cm1'),
            memberships: all,
          ),
        ),
        gymRepositoryProvider.overrideWithValue(gyms),
        liveRefreshDebounceProvider.overrideWithValue(
          const Duration(milliseconds: 40),
        ),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  setUp(() {
    gyms = FakeGymRepository(memberships: Success([member(), coachMember()]))
      ..coachFeeResult = Success(
        CoachFeeStatus(paidUntil: DateTime(2027, 1, 15)),
      );
    FeatureFlags.overrides[Flags.onlineCoaching] = true;
    FeatureFlags.overrides[Flags.coachFeeStatus] = true;
    addTearDown(FeatureFlags.overrides.clear);
  });

  Future<void> settle([int ms = 150]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  test('the wire word is `fees`', () {
    expect(GymSignal.fromKind('fees'), GymSignal.fees);
  });

  test('the flag is off by its own name', () {
    expect(Flags.coachFeeStatus, 'coach_fee_status');
  });

  test('flags on: the date from the server', () async {
    final c = container()..listen(coachFeeProvider('cm1'), (_, _) {});
    final fee = await c.read(coachFeeProvider('cm1').future);
    expect(fee?.paidUntil, DateTime(2027, 1, 15));
    expect(gyms.coachFeeLoads, 1);
  });

  test('coach_fee_status off: nothing, and the server is not asked', () async {
    FeatureFlags.overrides[Flags.coachFeeStatus] = false;
    final c = container()..listen(coachFeeProvider('cm1'), (_, _) {});
    expect(await c.read(coachFeeProvider('cm1').future), isNull);
    expect(gyms.coachFeeLoads, 0);
  });

  test('online_coaching off: nothing, and the server is not asked', () async {
    FeatureFlags.overrides[Flags.onlineCoaching] = false;
    final c = container()..listen(coachFeeProvider('cm1'), (_, _) {});
    expect(await c.read(coachFeeProvider('cm1').future), isNull);
    expect(gyms.coachFeeLoads, 0);
  });

  test('no date recorded: nothing', () async {
    gyms.coachFeeResult = const Success(null);
    final c = container()..listen(coachFeeProvider('cm1'), (_, _) {});
    expect(await c.read(coachFeeProvider('cm1').future), isNull);
  });

  test('a failure is an error value, so the card shows nothing', () async {
    gyms.coachFeeResult = const Failed(NetworkFailure());
    final c = container()..listen(coachFeeProvider('cm1'), (_, _) {});
    await settle();
    final value = c.read(coachFeeProvider('cm1'));
    expect(value.hasError, isTrue);
    expect(value.value, isNull);
  });

  test('a fees signal reads it again, once for several', () async {
    final c = container();
    await c.read(gymControllerProvider.future);
    c.listen(coachFeeProvider('cm1'), (_, _) {});
    await c.read(coachFeeProvider('cm1').future);
    expect(gyms.coachFeeLoads, 1);
    gyms.coachFeeResult = Success(
      CoachFeeStatus(paidUntil: DateTime(2027, 2, 15)),
    );
    c.read(liveRefreshProvider)
      ..onSignal(GymSignal.fees)
      ..onSignal(GymSignal.fees)
      ..onSignal(GymSignal.fees);
    await settle();
    expect(gyms.coachFeeLoads, 2);
    expect(
      c.read(coachFeeProvider('cm1')).value?.paidUntil,
      DateTime(2027, 2, 15),
    );
  });

  test('coming back to the front reads it again', () async {
    final c = container();
    await c.read(gymControllerProvider.future);
    c.listen(coachFeeProvider('cm1'), (_, _) {});
    await c.read(coachFeeProvider('cm1').future);
    c.read(liveRefreshProvider).refreshScreens();
    await settle();
    expect(gyms.coachFeeLoads, 2);
  });
}
