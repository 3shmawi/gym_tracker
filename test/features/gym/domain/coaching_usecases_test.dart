import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/data/repositories/in_memory_gym_local_repository.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_request_name.dart';
import 'package:gym_tracker/features/gym/domain/entities/coaching.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/gym/domain/entities/workspace.dart';
import 'package:gym_tracker/features/gym/domain/usecases/coaching_usecases.dart';
import 'package:gym_tracker/features/gym/domain/usecases/refresh_memberships.dart';
import 'package:gym_tracker/features/workout/data/repositories/local_workout_repository.dart';
import 'package:gym_tracker/features/workout/domain/entities/chosen_day.dart';
import 'package:gym_tracker/features/workout/domain/entities/workout_draft.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../helpers/gym_fakes.dart';

void main() {
  group(CoachRequestName, () {
    test('trims, and takes 1 to 40 characters', () {
      expect(CoachRequestName.tryClean('  Ali  '), 'Ali');
      expect(CoachRequestName.tryClean('a'), 'a');
      expect(CoachRequestName.tryClean('x' * 40), 'x' * 40);
      expect(CoachRequestName.tryClean('😀' * 40), '😀' * 40, reason: 'runes');
      expect(CoachRequestName.tryClean('محمد علي'), 'محمد علي');
    });

    test('hostile text is not a name', () {
      for (final raw in <String?>[
        null,
        '',
        '   ',
        'x' * 41,
        '😀' * 41,
        'a\u0000b',
        'a\nb',
        'a\tb',
        'a\u007Fb',
        'a\u202Eb', // right-to-left override
        'a\u2066b',
        'a\u200Fb',
        'x' * 100000,
      ]) {
        expect(
          CoachRequestName.tryClean(raw),
          isNull,
          reason: '$raw'.substring(0, '$raw'.length.clamp(0, 20)),
        );
      }
    });

    test('an injection-like name is plain text, kept as typed', () {
      expect(
        CoachRequestName.tryClean("'; drop table x;--"),
        "'; drop table x;--",
      );
    });
  });

  group(SetCoachRequestName, () {
    test('sends the cleaned name', () async {
      final gyms = FakeGymRepository();
      final result = await SetCoachRequestName(gyms)('r1', '  Ali ');
      expect(result, isA<Success<void>>());
      expect(gyms.namesSet, [('r1', 'Ali')]);
    });

    test('a bad name never reaches the server', () async {
      final gyms = FakeGymRepository();
      for (final bad in ['', '  ', 'x' * 41, 'a\u0001b', 'a\u202Eb']) {
        final result = await SetCoachRequestName(gyms)('r1', bad);
        expect((result as Failed).failure, isA<ValidationFailure>());
      }
      expect(gyms.namesSet, isEmpty);
    });

    test('a server failure passes through', () async {
      final gyms = FakeGymRepository()..setNameResult = offline;
      final result = await SetCoachRequestName(gyms)('r1', 'Ali');
      expect((result as Failed).failure, isA<NetworkFailure>());
    });
  });

  group(CancelCoachRequest, () {
    test('asks the server, and a failure passes through', () async {
      final gyms = FakeGymRepository();
      expect(await CancelCoachRequest(gyms)('r1'), isA<Success<void>>());
      expect(gyms.cancelled, ['r1']);
      gyms.cancelResult = offline;
      expect(
        (await CancelCoachRequest(gyms)('r2') as Failed).failure,
        isA<NetworkFailure>(),
      );
    });
  });

  group(LoadCoachRequests, () {
    test('lists the requests; pending ones are the waiting ones', () async {
      final gyms = FakeGymRepository()
        ..requestsResult = Success([
          coachJoinRequest(),
          coachJoinRequest(id: 'r2', status: CoachRequestStatus.declined),
        ]);
      final view =
          (await LoadCoachRequests(gyms)() as Success<CoachRequestsView>).value;
      expect(view.requests, hasLength(2));
      expect(view.pending.map((r) => r.id), ['r1']);
      expect(view.accepted, isFalse);
    });

    test('says when a request the phone knew as pending is accepted', () async {
      final gyms = FakeGymRepository()
        ..requestsResult = Success([
          coachJoinRequest(status: CoachRequestStatus.accepted),
        ]);
      final seen = (await LoadCoachRequests(gyms)(
        knownPending: {'r1'},
      ) as Success<CoachRequestsView>).value;
      expect(seen.accepted, isTrue);
      // An accepted request the phone never saw waiting is not news.
      final fresh =
          (await LoadCoachRequests(gyms)() as Success<CoachRequestsView>).value;
      expect(fresh.accepted, isFalse);
    });

    test('a failure passes through', () async {
      final gyms = FakeGymRepository()..requestsResult = offline;
      expect(
        (await LoadCoachRequests(gyms)() as Failed).failure,
        isA<NetworkFailure>(),
      );
    });
  });

  group(SetCoachSharing, () {
    test('turns it on and off for the membership', () async {
      final gyms = FakeGymRepository();
      await SetCoachSharing(gyms)('cm1', on: true);
      await SetCoachSharing(gyms)('cm1', on: false);
      expect(gyms.sharingSet, [('cm1', true), ('cm1', false)]);
    });
  });

  group(LeaveCoach, () {
    test('ends the membership on the phone and goes back to solo', () async {
      final gyms = FakeGymRepository();
      final local = InMemoryGymLocalRepository(
        workspace: const GymWorkspace('cm1'),
        memberships: [member(), coachMember()],
      );
      final snapshot = (await LeaveCoach(gyms, local)(
        'cm1',
        now: DateTime.utc(2026, 12, 18),
      ) as Success<GymSnapshot>).value;

      expect(gyms.left, ['cm1']);
      expect(snapshot.workspace, const SoloWorkspace());
      final ended = snapshot.memberships.firstWhere((m) => m.id == 'cm1');
      expect(ended.status, MembershipStatus.ended);
      expect(ended.gym.kind, GymKind.coach, reason: 'kind survives');
      expect(ended.endedAt, DateTime.utc(2026, 12, 18));
      expect(
        snapshot.memberships.firstWhere((m) => m.id == 'm1').isActive,
        isTrue,
      );
      expect(local.workspace, const SoloWorkspace());
    });

    test("the space's workout in progress and picked day go", () async {
      SharedPreferences.setMockInitialValues({});
      final workouts = LocalWorkoutRepository(
        await SharedPreferences.getInstance(),
      );
      final draft = WorkoutDraft(
        dayId: 'day-1',
        startedAt: DateTime.utc(2026, 12, 18),
      );
      for (final id in ['cm1', 'm1']) {
        await workouts.forWorkspace(id).saveDraft(draft);
        await workouts.forWorkspace(id).saveChosenDay(const ChosenDay('day-2'));
      }
      await LeaveCoach(
        FakeGymRepository(),
        InMemoryGymLocalRepository(memberships: [coachMember()]),
        workouts: workouts,
      )('cm1');

      Future<Object?> read(String id) async => [
        ((await workouts.forWorkspace(id).loadDraft())
                as Success<WorkoutDraft?>)
            .value
            ?.dayId,
        ((await workouts.forWorkspace(id).loadChosenDay())
                as Success<ChosenDay?>)
            .value
            ?.dayId,
      ];
      expect(await read('cm1'), [null, null]);
      expect(await read('m1'), ['day-1', 'day-2']);
    });

    test('leaving a coach while training in another space keeps it', () async {
      final gyms = FakeGymRepository();
      final local = InMemoryGymLocalRepository(
        workspace: const GymWorkspace('m1'),
        memberships: [member(), coachMember()],
      );
      await LeaveCoach(gyms, local)('cm1');
      expect(local.workspace, const GymWorkspace('m1'));
    });

    test('a refused leave changes nothing', () async {
      final gyms = FakeGymRepository()..leaveResult = offline;
      final local = InMemoryGymLocalRepository(
        workspace: const GymWorkspace('cm1'),
        memberships: [coachMember()],
      );
      final result = await LeaveCoach(gyms, local)('cm1');
      expect((result as Failed).failure, isA<NetworkFailure>());
      expect(local.workspace, const GymWorkspace('cm1'));
      expect(local.memberships.single.isActive, isTrue);
    });
  });

  group('entities', () {
    test('Gym.kind: coach, and anything else is a gym', () {
      Gym read(Object? kind) =>
          Gym.fromJson({'id': 'g', 'name': 'n', 'kind': kind});
      expect(read('coach').isCoach, isTrue);
      for (final other in <Object?>['gym', null, 'x', 5, true, <String>[]]) {
        expect(read(other).kind, GymKind.gym, reason: '$other');
      }
    });

    test('a cached membership with no kind (older app) is a gym', () {
      final cached = member().toJson();
      (cached['gym']! as Map<String, Object?>).remove('kind');
      expect(Membership.fromJson(cached).gym.kind, GymKind.gym);
      expect(Membership.fromJson(member().toJson()).gym.kind, GymKind.gym);
    });

    test('a coach membership survives the cache round trip', () {
      final back = Membership.fromJson(coachMember().toJson());
      expect(back.gym.kind, GymKind.coach);
      expect(back, coachMember());
    });

    test('CoachingInfo keeps only a phone shaped like one', () {
      for (final ok in ['+201001234567', '0100123456', '123456']) {
        expect(
          CoachingInfo.fromJson({'ok': true, 'contact_phone': ok}).contactPhone,
          ok,
        );
      }
      for (final bad in [
        '12345',
        '+',
        'abc',
        '01 00',
        '<b>',
        '1' * 20,
        '',
        5,
        null,
      ]) {
        expect(
          CoachingInfo.fromJson({'ok': true, 'contact_phone': bad})
              .contactPhone,
          isNull,
          reason: '$bad',
        );
      }
      expect(
        () => CoachingInfo.fromJson(const {'ok': false}),
        throwsFormatException,
      );
    });
  });
}
