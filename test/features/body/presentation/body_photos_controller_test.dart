import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/data/in_memory_body_photo_files.dart';
import 'package:gym_tracker/features/body/data/prefs_body_photo_prefs.dart';
import 'package:gym_tracker/features/body/data/prefs_body_units_store.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';
import 'package:gym_tracker/features/body/presentation/body_controller.dart';
import 'package:gym_tracker/features/body/presentation/body_photo_changes.dart';
import 'package:gym_tracker/features/body/presentation/body_photos_controller.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/body/presentation/body_sync.dart';
import 'package:gym_tracker/features/workout/presentation/next_workout_controller.dart';

import '../../../helpers/memory_body.dart';
import '../helpers.dart';

final DateTime _now = DateTime.utc(2026, 12, 19, 12);

Uint8List jpeg([int fill = 1]) =>
    Uint8List.fromList([0xFF, 0xD8, fill, fill, 0xFF, 0xD9]);

void main() {
  late MemoryBodyRepository repo;
  late MemoryBodyQueue queue;
  late MemoryBodyRemote remote;
  late InMemoryBodyPhotoFiles files;
  late InMemoryBodyPhotoPrefs prefs;

  setUp(() {
    repo = MemoryBodyRepository();
    queue = MemoryBodyQueue();
    remote = MemoryBodyRemote();
    files = InMemoryBodyPhotoFiles();
    prefs = InMemoryBodyPhotoPrefs();
  });

  ProviderContainer app() {
    final c = ProviderContainer(
      overrides: [
        bodyRepositoryProvider.overrideWithValue(repo),
        bodyQueueProvider.overrideWithValue(queue),
        bodyRemoteProvider.overrideWithValue(remote),
        bodyConsentRemoteProvider.overrideWithValue(MemoryBodyConsentRemote()),
        bodyUnitsStoreProvider.overrideWithValue(InMemoryBodyUnitsStore()),
        bodyPhotoFilesProvider.overrideWithValue(files),
        bodyPhotoPrefsProvider.overrideWithValue(prefs),
        clockProvider.overrideWithValue(() => _now),
        bodySyncProvider.overrideWith(FakeBodySync.new),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<(ProviderContainer, BodyController)> open() async {
    final c = app()..listen(bodyControllerProvider, (_, _) {});
    await c.read(bodyControllerProvider.future);
    return (c, c.read(bodyControllerProvider.notifier));
  }

  BodyEntry put(int daysAgo, {double kg = 80}) {
    final t = _now.subtract(Duration(days: daysAgo));
    final e = BodyEntry(
      id: uuid(100 + daysAgo),
      measuredAt: t,
      values: {BodyMetric.weight: kg},
      createdAt: t,
      updatedAt: t,
    );
    repo.entries[e.id] = e;
    return e;
  }

  BodyPhoto putPhoto(int n, BodyEntry e, {BodyPose pose = BodyPose.front}) {
    final p = BodyPhoto(
      id: uuid(300 + n),
      entryId: e.id,
      pose: pose,
      createdAt: e.createdAt.add(Duration(minutes: n)),
    );
    repo.photos[p.id] = p;
    return p;
  }

  group('BodyController with photos', () {
    test('add saves the entry and its photos together', () async {
      final (c, controller) = await open();
      final result = await controller.add(
        values: {BodyMetric.weight: 80},
        measuredAt: _now,
        photos: BodyPhotoChanges(
          add: [
            PendingBodyPhoto(jpeg(), BodyPose.front),
            PendingBodyPhoto(jpeg(2), BodyPose.side),
          ],
        ),
      );
      final entry = ok(result);
      final photos = ok(await repo.photosOf(entry.id));
      expect(photos.map((p) => p.pose), [BodyPose.front, BodyPose.side]);
      expect(files.local, hasLength(2));
      expect(files.local[photos.first.id], jpeg());
      expect(c.read(bodyControllerProvider).value!.photoCounts, {entry.id: 2});
    });

    test('a 4th photo is refused and nothing is saved', () async {
      final (_, controller) = await open();
      final result = await controller.add(
        values: {BodyMetric.weight: 80},
        measuredAt: _now,
        photos: BodyPhotoChanges(
          add: [
            for (var i = 0; i < 4; i++)
              PendingBodyPhoto(jpeg(), BodyPose.other),
          ],
        ),
      );
      expect((result as Failed).failure, isA<BodyPhotoLimitFailure>());
      expect(repo.entries, isEmpty);
      expect(files.local, isEmpty);
    });

    test(
      'over 300 photos on the phone is refused and nothing is saved',
      () async {
        final e = put(5);
        for (var i = 0; i < 300; i++) {
          putPhoto(i, e);
        }
        final (_, controller) = await open();
        final result = await controller.add(
          values: {BodyMetric.weight: 80},
          measuredAt: _now,
          photos: BodyPhotoChanges(
            add: [PendingBodyPhoto(jpeg(), BodyPose.front)],
          ),
        );
        expect((result as Failed).failure, isA<BodyPhotoLimitFailure>());
        expect(repo.entries, hasLength(1));
      },
    );

    test('when a photo cannot be written the entry is taken back', () async {
      final failing = _FailingFiles();
      final c = ProviderContainer(
        overrides: [
          bodyRepositoryProvider.overrideWithValue(repo),
          bodyQueueProvider.overrideWithValue(queue),
          bodyRemoteProvider.overrideWithValue(remote),
          bodyConsentRemoteProvider.overrideWithValue(
            MemoryBodyConsentRemote(),
          ),
          bodyUnitsStoreProvider.overrideWithValue(InMemoryBodyUnitsStore()),
          bodyPhotoFilesProvider.overrideWithValue(failing),
          clockProvider.overrideWithValue(() => _now),
          bodySyncProvider.overrideWith(FakeBodySync.new),
        ],
      );
      addTearDown(c.dispose);
      c.listen(bodyControllerProvider, (_, _) {});
      await c.read(bodyControllerProvider.future);
      final result = await c
          .read(bodyControllerProvider.notifier)
          .add(
            values: {BodyMetric.weight: 80},
            measuredAt: _now,
            photos: BodyPhotoChanges(
              add: [PendingBodyPhoto(jpeg(), BodyPose.front)],
            ),
          );
      expect(result, isA<Failed<BodyEntry>>());
      expect(repo.entries, isEmpty, reason: 'no entry without its photos');
      expect(repo.photos, isEmpty);
    });

    test('edit removes and adds photos, within 3', () async {
      final e = put(3);
      final keep = putPhoto(1, e);
      final drop = putPhoto(2, e, pose: BodyPose.side);
      await files.write(drop.id, jpeg());
      final (_, controller) = await open();
      final result = await controller.edit(
        e.id,
        values: {BodyMetric.weight: 79},
        measuredAt: e.measuredAt,
        photos: BodyPhotoChanges(
          add: [PendingBodyPhoto(jpeg(7), BodyPose.back)],
          removeIds: {drop.id},
        ),
      );
      ok(result);
      final now = ok(await repo.photosOf(e.id));
      expect(
        now.map((p) => p.pose),
        unorderedEquals([BodyPose.front, BodyPose.back]),
      );
      expect(now.any((p) => p.id == keep.id), isTrue);
      expect(files.local.containsKey(drop.id), isFalse);
    });

    test('edit past 3 photos is refused before anything changes', () async {
      final e = put(3);
      putPhoto(1, e);
      putPhoto(2, e);
      putPhoto(3, e);
      final (_, controller) = await open();
      final result = await controller.edit(
        e.id,
        values: {BodyMetric.weight: 70},
        measuredAt: e.measuredAt,
        photos: BodyPhotoChanges(
          add: [PendingBodyPhoto(jpeg(), BodyPose.front)],
        ),
      );
      expect((result as Failed).failure, isA<BodyPhotoLimitFailure>());
      expect(repo.entries[e.id]!.values[BodyMetric.weight], 80);
    });

    test('deleting an entry deletes its photos and their files', () async {
      final e = put(3);
      final p = putPhoto(1, e);
      await files.write(p.id, jpeg());
      final (_, controller) = await open();
      ok(await controller.delete(e.id));
      expect(files.local, isEmpty);
      expect(repo.photos, isEmpty);
    });

    test('photosOf lists the photos of one entry', () async {
      final e = put(3);
      putPhoto(1, e);
      final (_, controller) = await open();
      expect(await controller.photosOf(e.id), hasLength(1));
    });

    test('sharing with photos: the real flag reaches the account', () async {
      final (_, controller) = await open();
      ok(await controller.setShare('m1', on: true, photos: true));
      expect(remote.calls.single, (id: 'm1', on: true, photos: true));
      ok(await controller.setShare('m1', on: false, photos: true));
      expect(
        remote.calls.last.photos,
        isFalse,
        reason: 'photos can not be on while sharing is off',
      );
    });
  });

  group('BodyPhotosController', () {
    test(
      'groups photos by measurement day, newest first, with the entry',
      () async {
        final a = put(10, kg: 84);
        final b = put(1, kg: 81);
        putPhoto(1, a);
        putPhoto(2, b);
        putPhoto(3, b, pose: BodyPose.side);
        final c = app()..listen(bodyPhotosControllerProvider, (_, _) {});
        final data = await c.read(bodyPhotosControllerProvider.future);
        final days = data.days;
        expect(days, hasLength(2));
        expect(days.first.entry!.id, b.id);
        expect(days.first.photos, hasLength(2));
        expect(days.last.entry!.values[BodyMetric.weight], 84);
      },
    );

    test('a photo whose entry this phone does not have is grouped by the '
        'photo date', () async {
      repo.photos[uuid(1)] = BodyPhoto(
        id: uuid(1),
        entryId: uuid(99),
        pose: BodyPose.front,
        createdAt: DateTime.utc(2026, 12, 2, 12),
        hasLocalFile: false,
      );
      final c = app()..listen(bodyPhotosControllerProvider, (_, _) {});
      final data = await c.read(bodyPhotosControllerProvider.future);
      expect(data.days.single.entry, isNull);
    });

    test('a read error is an error state with the failure', () async {
      repo.failWith = const BodyUnavailableFailure();
      final c = app()..listen(bodyPhotosControllerProvider, (_, _) {});
      await expectLater(
        c.read(bodyPhotosControllerProvider.future),
        throwsA(isA<BodyUnavailableFailure>()),
      );
    });

    test('bytes come from the phone or a downloaded copy', () async {
      final c = app();
      final controller = c.read(bodyPhotosControllerProvider.notifier);
      expect(await controller.bytes(uuid(1)), isNull);
      await files.writeCache(uuid(1), jpeg(3));
      expect(await controller.bytes(uuid(1)), jpeg(3));
    });

    test('download puts the account copy in the cache', () async {
      remote.files[uuid(5)] = jpeg(9);
      final c = app();
      final controller = c.read(bodyPhotosControllerProvider.notifier);
      expect(ok(await controller.download(uuid(5))), jpeg(9));
      expect(files.cache[uuid(5)], jpeg(9));
      expect(files.local, isEmpty, reason: "never as the phone's own file");
    });

    test('download: no file on the account is NotFound', () async {
      final c = app();
      final r = await c
          .read(bodyPhotosControllerProvider.notifier)
          .download(uuid(5));
      expect((r as Failed).failure, isA<NotFoundFailure>());
    });

    test('download: offline is the network failure, nothing cached', () async {
      remote.failWith = const NetworkFailure();
      final c = app();
      final r = await c
          .read(bodyPhotosControllerProvider.notifier)
          .download(uuid(5));
      expect((r as Failed).failure, isA<NetworkFailure>());
      expect(files.cache, isEmpty);
    });

    test('download: bytes that are not a small JPEG are refused', () async {
      final c = app();
      final controller = c.read(bodyPhotosControllerProvider.notifier);
      remote.files[uuid(5)] = Uint8List.fromList([1, 2, 3, 4, 5]);
      expect(
        ((await controller.download(uuid(5))) as Failed).failure,
        isA<BodyPhotoInvalidFailure>(),
      );
      remote.files[uuid(6)] = Uint8List(3 * 1024 * 1024)
        ..[0] = 0xFF
        ..[1] = 0xD8;
      expect(
        ((await controller.download(uuid(6))) as Failed).failure,
        isA<BodyPhotoInvalidFailure>(),
      );
      expect(files.cache, isEmpty);
    });

    test('delete removes the photo, the file, and nudges the sync', () async {
      final e = put(3);
      final p = putPhoto(1, e);
      await files.write(p.id, jpeg());
      final c = app()..listen(bodyPhotosControllerProvider, (_, _) {});
      await c.read(bodyPhotosControllerProvider.future);
      ok(await c.read(bodyPhotosControllerProvider.notifier).delete(p.id));
      expect(repo.photos, isEmpty);
      expect(files.local, isEmpty);
      expect((c.read(bodySyncProvider) as FakeBodySync).nudges, 1);
    });
  });

  group('photo backup switch', () {
    test(
      'is off by default, is kept, and nudges the sync when turned on',
      () async {
        final c = app();
        expect(c.read(bodyPhotosBackupProvider), isFalse);
        await c.read(bodyPhotosBackupProvider.notifier).set(value: true);
        expect(prefs.backupOn, isTrue);
        expect(c.read(bodyPhotosBackupProvider), isTrue);
        expect((c.read(bodySyncProvider) as FakeBodySync).nudges, 1);
        await c.read(bodyPhotosBackupProvider.notifier).set(value: false);
        expect(prefs.backupOn, isFalse);
        expect((c.read(bodySyncProvider) as FakeBodySync).nudges, 1);
      },
    );
  });
}

class _FailingFiles extends InMemoryBodyPhotoFiles {
  @override
  Future<void> write(String id, Uint8List bytes) =>
      throw StateError('disk full /secret/path');
}
