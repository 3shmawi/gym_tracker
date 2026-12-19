import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/gym/domain/entities/checkin.dart';
import 'package:gym_tracker/features/gym/presentation/checkin_providers.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';

import '../../../helpers/gym_fakes.dart';
import '../../../helpers/memory_body.dart';
import '../../body/helpers.dart';

void main() {
  final now = DateTime.utc(2026, 12, 19, 12);
  late FakeGymRepository gyms;
  late MemoryBodyRepository body;
  late List<String> events;

  ProviderContainer make() {
    final container = ProviderContainer(
      overrides: [
        gymRepositoryProvider.overrideWithValue(gyms),
        bodyRepositoryProvider.overrideWithValue(body),
        clockProvider.overrideWithValue(() => now),
        checkinBodySyncProvider.overrideWithValue(() async {
          events.add('sync:${gyms.checkinsSent.length}');
        }),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  setUp(() {
    gyms = FakeGymRepository();
    body = MemoryBodyRepository();
    events = [];
  });

  final provider = checkinPageControllerProvider('cm1');

  Future<CheckinPageController> open(ProviderContainer c) async {
    c.listen(provider, (_, _) {});
    await c.read(provider.future);
    final controller = c.read(provider.notifier);
    return controller;
  }

  CheckinPageData data(ProviderContainer c) => c.read(provider).requireValue;

  group('loading', () {
    test(
      'an empty form, the window, the list and the latest measurement',
      () async {
        await body.upsert(entry(1, at: DateTime.utc(2026, 12, 17)));
        gyms.checkinsResult = Success([sentCheckin(id: 'old')]);
        final c = make();
        await open(c);
        expect(data(c).state.open, isTrue);
        expect(data(c).past.single.id, 'old');
        expect(data(c).entry?.id, uuid(1));
        expect(data(c).form.mood, isNull);
        expect(data(c).form.shareBody, isFalse, reason: 'sharing is opt-in');
        expect(data(c).sent, isNull);
      },
    );

    test('a sent check-in loads into the form to change it', () async {
      await body.upsert(entry(1, at: DateTime.utc(2026, 12, 17)));
      gyms
        ..checkinStateResult = Success(openCheckinState(submitted: true))
        ..checkinsResult = Success([
          sentCheckin(mood: 5, energy: 2, adherence: 60, bodyShared: true),
        ]);
      final c = make();
      await open(c);
      final form = data(c).form;
      expect(form.mood, 5);
      expect(form.energy, 2);
      expect(form.adherence, 60);
      expect(form.notes, 'Good week');
      expect(form.shareBody, isTrue);
      expect(data(c).sent?.id, 'c1');
    });

    test(
      'a shared measurement that cannot be offered again is flagged',
      () async {
        gyms
          ..checkinStateResult = Success(openCheckinState(submitted: true))
          ..checkinsResult = Success([sentCheckin(bodyShared: true)]);
        final c = make();
        await open(c);
        expect(data(c).entry, isNull);
        expect(data(c).form.shareBody, isFalse);
        expect(data(c).bodyWouldBeDropped, isTrue);
      },
    );

    test('a failed load is the failure', () async {
      gyms.checkinStateResult = offline;
      final c = make()..listen(provider, (_, _) {});
      await expectLater(
        c.read(provider.future),
        throwsA(isA<NetworkFailure>()),
      );
      gyms
        ..checkinStateResult = Success(openCheckinState())
        ..checkinsResult = const Failed(ServerFailure());
      c.invalidate(provider);
      await expectLater(c.read(provider.future), throwsA(isA<ServerFailure>()));
    });
  });

  group('editing', () {
    test('every answer lands in the form; editing clears a result', () async {
      final c = make();
      final controller = await open(c);
      controller
        ..setMood(4)
        ..setEnergy(2)
        ..setSleep(5)
        ..setHunger(1)
        ..setAdherence(90)
        ..setNotes(' hi ')
        ..setShareBody(on: true);
      final form = data(c).form;
      expect(
        [form.mood, form.energy, form.sleep, form.hunger, form.adherence],
        [4, 2, 5, 1, 90],
      );
      expect(form.notes, ' hi ');
      expect(form.shareBody, isTrue);
      controller.setEnergy(null);
      expect(data(c).form.energy, isNull);
    });

    test('notesInvalid: too long and forbidden characters', () {
      expect(const CheckinForm().notesInvalid, isFalse);
      expect(const CheckinForm(notes: '  ').notesInvalid, isFalse);
      expect(CheckinForm(notes: 'a' * 1001).notesInvalid, isTrue);
      expect(const CheckinForm(notes: 'a\u202eb').notesInvalid, isTrue);
      expect(const CheckinForm(notes: '<script>').notesInvalid, isFalse);
    });
  });

  group('submit', () {
    test('sends the draft, then reads again and says sent', () async {
      final c = make();
      final controller = await open(c);
      gyms
        ..checkinStateResult = Success(openCheckinState(submitted: true))
        ..checkinsResult = Success([sentCheckin()]);
      controller
        ..setMood(4)
        ..setSleep(3)
        ..setNotes(' fine ');
      await controller.submit();
      final sent = gyms.checkinsSent.single;
      expect(sent.$1, 'cm1');
      expect(sent.$2.toPayload(), {'mood': 4, 'sleep': 3, 'notes': 'fine'});
      expect(data(c).submit, isA<CheckinSentNow>());
      expect(data(c).state.submitted, isTrue);
      expect(data(c).past.single.id, 'c1');
      expect(data(c).form.mood, 4, reason: 'the form stays');
      // Editing it again leaves the "sent" state.
      controller.setMood(5);
      expect(data(c).submit, isA<CheckinIdle>());
    });

    test('a measurement goes in with its id, after the body sync', () async {
      await body.upsert(entry(1, at: DateTime.utc(2026, 12, 17)));
      final c = make();
      final controller = await open(c);
      controller
        ..setMood(3)
        ..setShareBody(on: true);
      await controller.submit();
      expect(gyms.checkinsSent.single.$2.entryId, uuid(1));
      expect(events, ['sync:0'], reason: 'the sync ran before the send');
    });

    test('with the switch off the measurement is not sent', () async {
      await body.upsert(entry(1, at: DateTime.utc(2026, 12, 17)));
      final c = make();
      final controller = await open(c);
      controller.setMood(3);
      await controller.submit();
      expect(gyms.checkinsSent.single.$2.entryId, isNull);
      expect(events, isEmpty);
    });

    test('no mood, nothing is sent', () async {
      final c = make();
      final controller = await open(c);
      await controller.submit();
      expect(gyms.checkinsSent, isEmpty);
      expect(data(c).submit, isA<CheckinIdle>());
    });

    test('hostile notes are not sent', () async {
      final c = make();
      final controller = await open(c);
      controller
        ..setMood(3)
        ..setNotes('a' * 1001);
      await controller.submit();
      expect(gyms.checkinsSent, isEmpty);
    });

    test('a failure keeps the form and says why', () async {
      final c = make();
      final controller = await open(c);
      gyms.submitCheckinResult = const Failed(
        CheckinFailure(CheckinProblem.invalidEntry),
      );
      controller
        ..setMood(2)
        ..setNotes('mine');
      await controller.submit();
      final submit = data(c).submit;
      expect(submit, isA<CheckinSendFailed>());
      expect(
        (submit as CheckinSendFailed).failure,
        isA<CheckinFailure>().having(
          (f) => f.problem,
          'problem',
          CheckinProblem.invalidEntry,
        ),
      );
      expect(data(c).form.mood, 2);
      expect(data(c).form.notes, 'mine');
      // Try again after the fix.
      gyms.submitCheckinResult = const Success(CheckinReceipt(id: 'c1'));
      await controller.submit();
      expect(data(c).submit, isA<CheckinSentNow>());
      expect(gyms.checkinsSent, hasLength(2));
    });

    test('offline keeps the values and can be retried', () async {
      final c = make();
      final controller = await open(c);
      gyms.submitCheckinResult = offline;
      controller.setMood(5);
      await controller.submit();
      expect(
        (data(c).submit as CheckinSendFailed).failure,
        isA<NetworkFailure>(),
      );
      expect(data(c).form.mood, 5);
    });

    test('a second tap while sending does nothing', () async {
      final c = make();
      final controller = await open(c);
      final hold = Completer<void>();
      gyms.hold = hold;
      controller.setMood(3);
      final first = controller.submit();
      await Future<void>.delayed(Duration.zero);
      expect(data(c).submit, isA<CheckinSending>());
      await controller.submit();
      controller.setMood(1);
      expect(data(c).form.mood, 3, reason: 'locked while sending');
      hold.complete();
      await first;
      expect(gyms.checkinsSent, hasLength(1));
    });
  });

  group('refresh', () {
    test('reads again and keeps what was typed', () async {
      final c = make();
      final controller = await open(c);
      controller
        ..setMood(2)
        ..setNotes('typed');
      gyms.checkinsResult = Success([sentCheckin(id: 'new', reply: 'Hi')]);
      await controller.refresh();
      expect(data(c).past.single.id, 'new');
      expect(data(c).form.mood, 2);
      expect(data(c).form.notes, 'typed');
    });

    test('a failed refresh keeps what is shown', () async {
      final c = make();
      final controller = await open(c);
      gyms.checkinStateResult = offline;
      await controller.refresh();
      expect(c.read(provider).hasError, isFalse);
      expect(data(c).state.open, isTrue);
    });
  });

  group('stop sharing', () {
    test(
      'asks for that check-in, reads again, and does not re-share',
      () async {
        await body.upsert(entry(1, at: DateTime.utc(2026, 12, 17)));
        gyms
          ..checkinStateResult = Success(openCheckinState(submitted: true))
          ..checkinsResult = Success([sentCheckin(bodyShared: true)]);
        final c = make();
        final controller = await open(c);
        expect(data(c).form.shareBody, isTrue);
        gyms.checkinsResult = Success([sentCheckin()]);
        expect(await controller.stopSharing('c1'), isNull);
        expect(gyms.bodyUnshared, ['c1']);
        expect(data(c).past.single.bodyShared, isFalse);
        expect(data(c).form.shareBody, isFalse);
      },
    );

    test('a failure is returned', () async {
      final c = make();
      final controller = await open(c);
      gyms.stopSharingResult = offline;
      expect(await controller.stopSharing('c1'), isA<NetworkFailure>());
    });
  });

  group('the card controller', () {
    test('loads the window and refreshes silently', () async {
      final c = make();
      final p = checkinStateControllerProvider('cm1');
      c.listen(p, (_, _) {});
      expect((await c.read(p.future)).open, isTrue);
      gyms.checkinStateResult = Success(openCheckinState(submitted: true));
      await c.read(p.notifier).refresh();
      expect(c.read(p).requireValue.submitted, isTrue);
      gyms.checkinStateResult = offline;
      await c.read(p.notifier).refresh();
      expect(c.read(p).requireValue.submitted, isTrue, reason: 'kept');
    });

    test('a failed first load is an error', () async {
      gyms.checkinStateResult = offline;
      final c = make();
      final p = checkinStateControllerProvider('cm1');
      c.listen(p, (_, _) {});
      await expectLater(c.read(p.future), throwsA(isA<NetworkFailure>()));
    });
  });
}
