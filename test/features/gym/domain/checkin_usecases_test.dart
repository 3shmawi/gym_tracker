import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/gym/domain/entities/checkin.dart';
import 'package:gym_tracker/features/gym/domain/usecases/checkin_usecases.dart';

import '../../../helpers/gym_fakes.dart';

const _entry = '11111111-2222-4333-8444-555555555555';
const _photo = 'aaaaaaaa-1111-4111-8111-aaaaaaaaaaaa';

final _measurement = BodyEntry(
  id: _entry,
  measuredAt: DateTime.utc(2026, 12, 17, 8),
  values: const {BodyMetric.weight: 81.4},
  createdAt: DateTime.utc(2026, 12, 17, 8),
  updatedAt: DateTime.utc(2026, 12, 17, 8),
);

void main() {
  test('LoadCheckinState and LoadCheckins pass the answers through', () async {
    final gyms = FakeGymRepository()..checkinsResult = Success([sentCheckin()]);
    final state = await LoadCheckinState(gyms)('cm1');
    expect((state as Success<CheckinState>).value.open, isTrue);
    final list = await LoadCheckins(gyms)('cm1');
    expect((list as Success<List<Checkin>>).value.single.id, 'c1');
    gyms.checkinStateResult = offline;
    expect(
      ((await LoadCheckinState(gyms)('cm1')) as Failed).failure,
      isA<NetworkFailure>(),
    );
  });

  group(SubmitCheckin, () {
    test('sends a valid draft', () async {
      final gyms = FakeGymRepository();
      final result = await SubmitCheckin(gyms)(
        'cm1',
        const CheckinDraft(mood: 4, energy: 2),
      );
      expect((result as Success<CheckinReceipt>).value.id, 'c1');
      expect(gyms.checkinsSent.single.$1, 'cm1');
      expect(gyms.checkinsSent.single.$2.energy, 2);
    });

    test('a draft the server would refuse never reaches it', () async {
      final gyms = FakeGymRepository();
      for (final draft in const [
        CheckinDraft(mood: null),
        CheckinDraft(mood: 9),
        CheckinDraft(mood: 3, adherence: 33),
        CheckinDraft(mood: 3, entryId: 'not-a-uuid'),
      ]) {
        final result = await SubmitCheckin(gyms)('cm1', draft);
        expect((result as Failed).failure, isA<ValidationFailure>());
      }
      expect(gyms.checkinsSent, isEmpty);
    });

    test('hostile notes are refused like the server would', () async {
      final gyms = FakeGymRepository();
      for (final notes in ['a' * 1001, 'x\u0000y', 'x\u202ey']) {
        final result = await SubmitCheckin(gyms)(
          'cm1',
          CheckinDraft(mood: 3, notes: notes),
        );
        expect((result as Failed).failure, isA<ValidationFailure>());
      }
      expect(gyms.checkinsSent, isEmpty);
    });

    test(
      'the body sync runs once, before, only when a measurement goes in',
      () async {
        final gyms = FakeGymRepository();
        final order = <String>[];
        var syncs = 0;
        Future<void> sync() async {
          syncs++;
          order.add('sync:${gyms.checkinsSent.length}');
        }

        await SubmitCheckin(gyms, syncBody: sync)(
          'cm1',
          const CheckinDraft(mood: 3),
        );
        expect(syncs, 0);
        await SubmitCheckin(gyms, syncBody: sync)(
          'cm1',
          const CheckinDraft(mood: 3, entryId: _entry),
        );
        expect(syncs, 1);
        expect(order, ['sync:1'], reason: 'before the second send');
        expect(gyms.checkinsSent, hasLength(2));
      },
    );

    test('the upload runs after the sync and before the send', () async {
      final gyms = FakeGymRepository();
      final order = <String>[];
      List<String>? ids;
      final result =
          await SubmitCheckin(
            gyms,
            syncBody: () async => order.add('sync'),
            upload: (entry, photoIds) async {
              order.add('upload:${gyms.checkinsSent.length}');
              ids = photoIds;
              return const Success(null);
            },
          )(
            'cm1',
            const CheckinDraft(mood: 3, entryId: _entry, photoIds: [_photo]),
            entry: _measurement,
          );
      expect(result, isA<Success<CheckinReceipt>>());
      expect(order, ['sync', 'upload:0']);
      expect(ids, [_photo]);
      expect(gyms.checkinsSent.single.$2.photoIds, [_photo]);
    });

    test('no upload without a measurement', () async {
      final gyms = FakeGymRepository();
      var uploads = 0;
      await SubmitCheckin(
        gyms,
        upload: (entry, photoIds) async {
          uploads++;
          return const Success(null);
        },
      )('cm1', const CheckinDraft(mood: 3), entry: _measurement);
      expect(uploads, 0);
      expect(gyms.checkinsSent, hasLength(1));
    });

    test(
      'an upload that fails stops the send and comes back as it is',
      () async {
        final gyms = FakeGymRepository();
        for (final failure in const [
          NetworkFailure(),
          CheckinFailure(CheckinProblem.photosMissing),
        ]) {
          final result =
              await SubmitCheckin(
                gyms,
                upload: (entry, photoIds) async => Failed(failure),
              )(
                'cm1',
                const CheckinDraft(
                  mood: 3,
                  entryId: _entry,
                  photoIds: [_photo],
                ),
                entry: _measurement,
              );
          expect((result as Failed).failure, same(failure));
        }
        expect(gyms.checkinsSent, isEmpty);
      },
    );

    test('photos without a measurement, too many, or bad never reach the '
        'server', () async {
      final gyms = FakeGymRepository();
      for (final draft in const [
        CheckinDraft(mood: 3, photoIds: [_photo]),
        CheckinDraft(mood: 3, entryId: _entry, photoIds: [_photo, _photo]),
        CheckinDraft(mood: 3, entryId: _entry, photoIds: ['x']),
      ]) {
        final result = await SubmitCheckin(gyms)('cm1', draft);
        expect((result as Failed).failure, isA<ValidationFailure>());
      }
      expect(gyms.checkinsSent, isEmpty);
    });

    test('a failing sync does not stop the send', () async {
      final gyms = FakeGymRepository();
      final result = await SubmitCheckin(
        gyms,
        syncBody: () async => throw StateError('x'),
      )('cm1', const CheckinDraft(mood: 3, entryId: _entry));
      expect(result, isA<Success<CheckinReceipt>>());
    });

    test('the server failure comes back as it is', () async {
      final gyms = FakeGymRepository()
        ..submitCheckinResult = const Failed(
          CheckinFailure(CheckinProblem.invalidEntry),
        );
      final result = await SubmitCheckin(gyms)(
        'cm1',
        const CheckinDraft(mood: 3, entryId: _entry),
      );
      expect(
        (result as Failed).failure,
        isA<CheckinFailure>().having(
          (f) => f.problem,
          'problem',
          CheckinProblem.invalidEntry,
        ),
      );
    });
  });

  test('StopSharingCheckin asks for that check-in', () async {
    final gyms = FakeGymRepository();
    expect(
      await StopSharingCheckin(gyms)('c1', withPhotos: true),
      isA<Success<void>>(),
    );
    expect(gyms.bodyUnshared, ['c1']);
    expect(gyms.unsharedWithPhotos, [true]);
    gyms.stopSharingResult = offline;
    expect(
      await StopSharingCheckin(gyms)('c1', withPhotos: false),
      isA<Failed<void>>(),
    );
  });
}
