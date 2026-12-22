import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/data/repositories/in_memory_gym_local_repository.dart';
import 'package:gym_tracker/features/gym/domain/entities/coaching.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_plan.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_role.dart';
import 'package:gym_tracker/features/gym/domain/entities/invite_code.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/gym/domain/entities/workspace.dart';
import 'package:gym_tracker/features/gym/domain/usecases/end_account.dart';
import 'package:gym_tracker/features/gym/domain/usecases/gym_after_sign_in.dart';
import 'package:gym_tracker/features/gym/domain/usecases/redeem_invite.dart';
import 'package:gym_tracker/features/gym/domain/usecases/refresh_memberships.dart';
import 'package:gym_tracker/features/gym/domain/usecases/switch_workspace.dart';
import 'package:gym_tracker/features/notes/domain/repositories/notes_repository.dart';
import 'package:gym_tracker/features/workout/data/datasources/plan_templates.dart';
import 'package:gym_tracker/features/workout/data/repositories/local_workout_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/gym_fakes.dart';
import '../../../helpers/plan_sync_fakes.dart';
import '../../../helpers/push_fakes.dart';

void main() {
  group('RedeemInvite', () {
    test(
      'success makes the gym the active workspace and keeps a copy',
      () async {
        final gyms = FakeGymRepository(
          redeemResult: Success(joinedGym(id: 'm7')),
        );
        final local = InMemoryGymLocalRepository(
          memberships: [member(id: 'old', gym: 'Peak')],
        );
        final result = await RedeemInvite(gyms, local)(testCode);

        expect(result, isA<Success<RedeemOutcome>>());
        expect(gyms.redeemed, [testCode]);
        expect(local.workspace, const GymWorkspace('m7'));
        expect(local.onboardingDone, isTrue);
        expect(local.memberships.map((m) => m.id), ['old', 'm7']);
      },
    );

    test(
      'a coach link sends a request and changes nothing on the phone',
      () async {
        final gyms = FakeGymRepository(
          redeemResult: Success(CoachRequested(coachRequest())),
        );
        final local = InMemoryGymLocalRepository(
          workspace: const GymWorkspace('keep'),
          memberships: [member(id: 'keep')],
        );
        final result = await RedeemInvite(gyms, local)(
          InviteCode.tryParse('K7M2QXHJ')!,
        );

        expect(
          ((result as Success<RedeemOutcome>).value as CoachRequested)
              .request
              .coachName,
          'Sara Ali',
        );
        expect(local.workspace, const GymWorkspace('keep'));
        expect(local.onboardingDone, isFalse, reason: 'not a member yet');
        expect(local.memberships.map((m) => m.id), ['keep']);
      },
    );

    test('joining the same gym again does not duplicate it', () async {
      final gyms = FakeGymRepository(redeemResult: Success(joinedGym()));
      final local = InMemoryGymLocalRepository(memberships: [member()]);
      await RedeemInvite(gyms, local)(testCode);
      expect(local.memberships.map((m) => m.id), ['m1']);
    });

    test('a refused code changes nothing on the phone', () async {
      final gyms = FakeGymRepository(
        redeemResult: const Failed(InviteFailure(InviteProblem.used)),
      );
      final local = InMemoryGymLocalRepository(
        workspace: const GymWorkspace('keep'),
        memberships: [member(id: 'keep')],
      );
      final result = await RedeemInvite(gyms, local)(testCode);

      expect(
        (result as Failed<RedeemOutcome>).failure,
        isA<InviteFailure>().having(
          (f) => f.problem,
          'problem',
          InviteProblem.used,
        ),
      );
      expect(local.workspace, const GymWorkspace('keep'));
      expect(local.onboardingDone, isFalse);
      expect(local.memberships.map((m) => m.id), ['keep']);
    });

    test('an offline failure passes through untouched', () async {
      final gyms = FakeGymRepository(redeemResult: offline);
      final result = await RedeemInvite(gyms, InMemoryGymLocalRepository())(
        testCode,
      );
      expect((result as Failed<RedeemOutcome>).failure, isA<NetworkFailure>());
    });
  });

  group("the phone's plan copies", () {
    late MemoryPlanStore plans;

    setUp(() {
      plans = MemoryPlanStore()
        ..data.addAll({
          for (final id in ['m1', 'm2', 'gone'])
            id: const StoredGymPlan(
              plan: PlanTemplates.fiveDaySplit,
              version: 1,
            ),
        });
    });

    test("a refresh keeps only the active memberships' copies", () async {
      final gyms = FakeGymRepository(
        memberships: Success([
          member(),
          member(id: 'm2', status: MembershipStatus.ended),
        ]),
      );
      await RefreshMemberships(
        gyms,
        InMemoryGymLocalRepository(),
        plans: plans,
      )();
      expect(plans.data.keys, ['m1']);
    });

    test('a failed refresh clears nothing', () async {
      await RefreshMemberships(
        FakeGymRepository(memberships: offline),
        InMemoryGymLocalRepository(),
        plans: plans,
      )();
      expect(plans.data.keys, ['m1', 'm2', 'gone']);
    });

    test('an empty answer after the session ended clears nothing', () async {
      await RefreshMemberships(
        FakeGymRepository(memberships: const Success([])),
        InMemoryGymLocalRepository(),
        plans: plans,
        signedIn: () => false,
      )();
      expect(plans.data, hasLength(3));
    });

    test('switching workspace clears nothing', () async {
      final local = InMemoryGymLocalRepository(memberships: [member()]);
      await SwitchWorkspace(local)(
        const SoloWorkspace(),
        GymSnapshot(memberships: [member()]),
      );
      expect(plans.data, hasLength(3));
    });

    test('sign out removes every copy; a failed one none', () async {
      final account = FakeAccountRepository(anonymousSession)
        ..signOutResult = offline;
      final local = InMemoryGymLocalRepository();
      await SignOut(account, local, plans: plans)();
      expect(plans.data, hasLength(3));
      account.signOutResult = const Success(null);
      await SignOut(account, local, plans: plans)();
      expect(plans.data, isEmpty);
    });

    test('a session ended from outside keeps them', () async {
      await HandleSessionEnded(InMemoryGymLocalRepository())();
      expect(plans.data, hasLength(3));
    });

    test('account deletion removes every copy', () async {
      SharedPreferences.setMockInitialValues({});
      final account = FakeAccountRepository(anonymousSession);
      await DeleteAccount(
        account,
        InMemoryGymLocalRepository(),
        LocalWorkoutRepository(await SharedPreferences.getInstance()),
        plans: plans,
      )(eraseLocalWorkouts: false);
      expect(plans.data, isEmpty);
    });
  });

  group('RefreshMemberships', () {
    test('keeps the active gym while its membership is active', () async {
      final gyms = FakeGymRepository(memberships: Success([member()]));
      final local = InMemoryGymLocalRepository(
        workspace: const GymWorkspace('m1'),
      );
      final result = await RefreshMemberships(gyms, local)();
      final snapshot = (result as Success<GymSnapshot>).value;
      expect(snapshot.workspace, const GymWorkspace('m1'));
      expect(snapshot.activeMembership?.gym.name, 'Iron House');
      expect(local.memberships, hasLength(1));
    });

    test('falls back to solo when the membership ended (revoked)', () async {
      final gyms = FakeGymRepository(
        memberships: Success([member(status: MembershipStatus.ended)]),
      );
      final local = InMemoryGymLocalRepository(
        workspace: const GymWorkspace('m1'),
      );
      final snapshot =
          ((await RefreshMemberships(gyms, local)()) as Success<GymSnapshot>)
              .value;
      expect(snapshot.workspace, const SoloWorkspace());
      expect(local.workspace, const SoloWorkspace());
      expect(snapshot.memberships.single.status, MembershipStatus.ended);
    });

    test('falls back to solo when the gym is gone from the server', () async {
      final gyms = FakeGymRepository(memberships: const Success([]));
      final local = InMemoryGymLocalRepository(
        workspace: const GymWorkspace('m1'),
        memberships: [member()],
      );
      final snapshot =
          ((await RefreshMemberships(gyms, local)()) as Success<GymSnapshot>)
              .value;
      expect(snapshot.workspace, const SoloWorkspace());
      expect(local.memberships, isEmpty);
    });

    test('offline keeps everything the phone has', () async {
      final gyms = FakeGymRepository(memberships: offline);
      final local = InMemoryGymLocalRepository(
        workspace: const GymWorkspace('m1'),
        memberships: [member()],
      );
      final result = await RefreshMemberships(gyms, local)();
      expect(result, isA<Failed<GymSnapshot>>());
      expect(local.workspace, const GymWorkspace('m1'));
      expect(local.memberships, hasLength(1));
    });

    test(
      'LoadGymSnapshot reads the cache and never opens an ended gym',
      () async {
        final local = InMemoryGymLocalRepository(
          workspace: const GymWorkspace('m1'),
          memberships: [member(status: MembershipStatus.ended)],
        );
        final snapshot = await LoadGymSnapshot(local)();
        expect(snapshot.workspace, const SoloWorkspace());
        expect(snapshot.memberships, hasLength(1));
      },
    );
  });

  group('gymToOpenAfterSignIn', () {
    GymSnapshot solo(List<Membership> m) => GymSnapshot(memberships: m);

    test('one active trainee membership on a solo phone: open that gym', () {
      expect(
        gymToOpenAfterSignIn(solo([member(id: 'a')])),
        const GymWorkspace('a'),
      );
    });

    test('ended and staff memberships do not count', () {
      expect(
        gymToOpenAfterSignIn(
          solo([
            member(id: 'a'),
            member(id: 'b', status: MembershipStatus.ended),
            member(id: 'c', role: GymRole.captain),
            member(id: 'd', role: GymRole.owner),
          ]),
        ),
        const GymWorkspace('a'),
      );
    });

    test('two gyms: the person picks, nothing opens', () {
      expect(
        gymToOpenAfterSignIn(solo([member(id: 'a'), member(id: 'b')])),
        isNull,
      );
    });

    test('no gym, or only a pending one: nothing opens', () {
      expect(gymToOpenAfterSignIn(solo(const [])), isNull);
      expect(
        gymToOpenAfterSignIn(
          solo([member(id: 'a', status: MembershipStatus.pending)]),
        ),
        isNull,
      );
    });

    test('a phone already in a gym stays there', () {
      expect(
        gymToOpenAfterSignIn(
          GymSnapshot(
            workspace: const GymWorkspace('b'),
            memberships: [member(id: 'a')],
          ),
        ),
        isNull,
      );
    });
  });

  group('SwitchWorkspace', () {
    final current = GymSnapshot(
      memberships: [
        member(),
        member(id: 'gone', status: MembershipStatus.ended),
        member(id: 'p', gym: 'Peak', role: GymRole.captain),
      ],
    );

    test('picks an active gym and solo', () async {
      final local = InMemoryGymLocalRepository();
      final toGym = await SwitchWorkspace(local)(
        const GymWorkspace('p'),
        current,
      );
      expect(
        (toGym as Success<GymSnapshot>).value.workspace,
        const GymWorkspace('p'),
      );
      expect(local.workspace, const GymWorkspace('p'));
      final toSolo = await SwitchWorkspace(local)(
        const SoloWorkspace(),
        current,
      );
      expect(toSolo, isA<Success<GymSnapshot>>());
      expect(local.workspace, const SoloWorkspace());
    });

    test('refuses an ended or unknown membership', () async {
      final local = InMemoryGymLocalRepository();
      for (final id in ['gone', 'nope', '']) {
        final result = await SwitchWorkspace(local)(GymWorkspace(id), current);
        expect(result, isA<Failed<GymSnapshot>>(), reason: id);
      }
      expect(local.workspace, const SoloWorkspace());
    });
  });

  group('SignOut / DeleteAccount', () {
    late FakeAccountRepository account;
    late InMemoryGymLocalRepository local;
    late LocalWorkoutRepository workouts;

    setUp(() async {
      SharedPreferences.setMockInitialValues({
        LocalWorkoutRepository.historyKey: '[]',
        LocalWorkoutRepository.levelKey: 'pro',
        LocalWorkoutRepository.planKey: '{"keep":"me"}',
      });
      workouts = LocalWorkoutRepository(await SharedPreferences.getInstance());
      account = FakeAccountRepository(anonymousSession);
      local = InMemoryGymLocalRepository(
        workspace: const GymWorkspace('m1'),
        memberships: [member()],
      );
    });

    test('sign out ends the session and goes back to solo', () async {
      final result = await SignOut(account, local)();
      expect(result, isA<Success<void>>());
      expect(account.signOuts, 1);
      expect(local.workspace, const SoloWorkspace());
      expect(local.memberships, isEmpty);
    });

    test('a failed sign out keeps the gym state', () async {
      account.signOutResult = offline;
      final result = await SignOut(account, local)();
      expect(result, isA<Failed<void>>());
      expect(local.workspace, const GymWorkspace('m1'));
    });

    test(
      'delete: server first, then the gym state; workouts stay by default',
      () async {
        final result = await DeleteAccount(account, local, workouts)(
          eraseLocalWorkouts: false,
        );
        expect(result, isA<Success<void>>());
        expect(local.workspace, const SoloWorkspace());
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString(LocalWorkoutRepository.levelKey), 'pro');
      },
    );

    test('delete clears this phone\'s notes only with "erase"', () async {
      final notes = _ClearCounter();
      await DeleteAccount(account, local, workouts, notes: notes)(
        eraseLocalWorkouts: false,
      );
      expect(notes.clears, 0);
      await DeleteAccount(account, local, workouts, notes: notes)(
        eraseLocalWorkouts: true,
      );
      expect(notes.clears, 1);
    });

    test(
      'delete with "also erase workouts" clears history, keeps the plan',
      () async {
        await DeleteAccount(account, local, workouts)(eraseLocalWorkouts: true);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString(LocalWorkoutRepository.historyKey), isNull);
        expect(prefs.getString(LocalWorkoutRepository.levelKey), isNull);
        expect(prefs.getString(LocalWorkoutRepository.planKey), isNotNull);
      },
    );

    test('a refused delete (last owner) changes nothing', () async {
      account.deleteResult = const Failed(LastOwnerFailure(['Iron House']));
      final result = await DeleteAccount(account, local, workouts)(
        eraseLocalWorkouts: true,
      );
      expect(
        (result as Failed<void>).failure,
        isA<LastOwnerFailure>().having((f) => f.gymNames, 'gyms', [
          'Iron House',
        ]),
      );
      expect(local.workspace, const GymWorkspace('m1'));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(LocalWorkoutRepository.historyKey), isNotNull);
    });

    test('sign out turns push off first (server row and phone)', () async {
      final push = FakePushService(enabled: true);
      await SignOut(account, local, push: push)();
      expect(push.calls, ['disable']);
      expect(account.signOuts, 1);
    });

    test('a failing push never blocks a sign out', () async {
      final push = FakePushService(failDisable: true);
      final result = await SignOut(account, local, push: push)();
      expect(result, isA<Success<void>>());
      expect(account.signOuts, 1);
    });

    test('a failed sign out still stopped push (the session lives)', () async {
      account.signOutResult = offline;
      final push = FakePushService(enabled: true);
      await SignOut(account, local, push: push)();
      expect(push.calls, ['disable']);
    });

    test('delete stops push on the phone only, after the server', () async {
      final push = FakePushService(enabled: true);
      await DeleteAccount(account, local, workouts, push: push)(
        eraseLocalWorkouts: false,
      );
      expect(push.calls, ['stopLocal']);
    });

    test('a refused delete leaves push alone', () async {
      account.deleteResult = const Failed(LastOwnerFailure(['Iron House']));
      final push = FakePushService(enabled: true);
      await DeleteAccount(account, local, workouts, push: push)(
        eraseLocalWorkouts: false,
      );
      expect(push.calls, isEmpty);
      expect(push.enabled, isTrue);
    });

    test('a session ended from outside stops push on the phone only', () async {
      final push = FakePushService(enabled: true);
      await HandleSessionEnded(local, push: push)();
      expect(push.calls, ['stopLocal']);
      expect(local.workspace, const SoloWorkspace());
    });

    test('HandleSessionEnded forgets the gym state', () async {
      await HandleSessionEnded(local)();
      expect(local.workspace, const SoloWorkspace());
      expect(local.memberships, isEmpty);
    });
  });

  test(
    'LocalWorkoutRepository.clearHistory removes only workout state',
    () async {
      SharedPreferences.setMockInitialValues({
        LocalWorkoutRepository.historyKey: '[]',
        LocalWorkoutRepository.draftKey: '{}',
        LocalWorkoutRepository.chosenDayKey: '{}',
        LocalWorkoutRepository.levelKey: 'pro',
        LocalWorkoutRepository.planKey: '{}',
        'settings.locale': 'ar',
      });
      final prefs = await SharedPreferences.getInstance();
      final result = await LocalWorkoutRepository(prefs).clearHistory();
      expect(result, isA<Success<void>>());
      expect(prefs.getKeys(), {
        LocalWorkoutRepository.planKey,
        'settings.locale',
      });
    },
  );

  test('Gym keeps its history setting', () {
    expect(
      const Gym(id: 'g', name: 'x', historyAfterEnd: HistoryAfterEnd.locked),
      isNot(const Gym(id: 'g', name: 'x')),
    );
  });
}

/// Counts `clear` calls; nothing else is used here.
class _ClearCounter implements NotesRepository {
  int clears = 0;

  @override
  Future<Result<void>> clear() async {
    clears++;
    return const Success(null);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
