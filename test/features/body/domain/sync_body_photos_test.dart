import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/storage/private_database.dart';
import 'package:gym_tracker/features/body/data/in_memory_body_photo_files.dart';
import 'package:gym_tracker/features/body/data/prefs_body_consent_store.dart';
import 'package:gym_tracker/features/body/data/sqlite_body_queue.dart';
import 'package:gym_tracker/features/body/data/sqlite_body_repository.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';
import 'package:gym_tracker/features/body/domain/entities/body_share.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_photo_usecases.dart';
import 'package:gym_tracker/features/body/domain/usecases/sync_body.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../../helpers/memory_body.dart';
import '../helpers.dart';

/// The account's side, as a list of what happened in what order.
class OrderRemote implements BodyRemote {
  final events = <String>[];
  List<BodyShare> shares = [];
  Set<String> refusePhotos = {};
  bool failFileDelete = false;
  bool failUpload = false;
  List<List<RemoteBodyPhotoRow>> photoPages = [];

  @override
  Future<Result<BodySaved>> saveEntries(List<BodyEntry> entries) async {
    events.add('entries');
    return Success(
      BodySaved(
        stored: {
          for (final e in entries)
            if (!e.deleted) e.id,
        },
        deleted: {
          for (final e in entries)
            if (e.deleted) e.id,
        },
      ),
    );
  }

  @override
  Future<Result<BodyPage>> pull(int afterSeq, {int limit = 200}) async =>
      Success(BodyPage(rows: const [], lastSeq: afterSeq, received: 0));

  @override
  Future<Result<List<BodyShare>>> myShares() async => Success(shares);

  @override
  Future<Result<void>> setShare(
    String membershipId, {
    required bool on,
    required bool photos,
  }) async => const Success(null);

  @override
  Future<Result<void>> deleteAll() async => const Success(null);

  @override
  Future<Result<BodySaved>> savePhotoRows(List<BodyPhotoItem> items) async {
    final names = [
      for (final i in items) '${i.deleted ? 'del' : 'add'}-${i.id}',
    ];
    events.add('rows:${names.join(',')}');
    return Success(
      BodySaved(
        stored: {
          for (final i in items)
            if (!i.deleted && !refusePhotos.contains(i.id)) i.id,
        },
        deleted: {
          for (final i in items)
            if (i.deleted) i.id,
        },
        refused: {
          for (final i in items)
            if (refusePhotos.contains(i.id)) i.id: 'too_many_body_photos',
        },
      ),
    );
  }

  @override
  Future<Result<void>> uploadPhoto(String id, Uint8List bytes) async {
    events.add('upload:$id');
    if (failUpload) return const Failed(NetworkFailure());
    return const Success(null);
  }

  @override
  Future<Result<void>> deletePhotoFile(String id) async {
    events.add('rmfile:$id');
    if (failFileDelete) return const Failed(NetworkFailure());
    return const Success(null);
  }

  @override
  Future<Result<Uint8List?>> downloadPhoto(String id) async =>
      const Success(null);

  @override
  Future<Result<BodyPhotoPage>> pullPhotos(
    int afterSeq, {
    int limit = 200,
  }) async {
    events.add('pullphotos:$afterSeq');
    final rows = photoPages.isEmpty
        ? <RemoteBodyPhotoRow>[]
        : photoPages.removeAt(0);
    return Success(
      BodyPhotoPage(
        rows: rows,
        lastSeq: rows.isEmpty ? afterSeq : rows.last.seq,
        received: rows.length,
      ),
    );
  }

  @override
  Future<Result<void>> removeAllPhotoFiles() async => const Success(null);
}

void main() {
  sqfliteFfiInit();
  late PrivateDatabase db;
  late SqliteBodyRepository repo;
  late SqliteBodyQueue queue;
  late InMemoryBodyPhotoFiles files;
  late OrderRemote remote;
  late bool backupOn;
  late bool photosBackupOn;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    db = await PrivateDatabase.open(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    var clock = DateTime.utc(2026, 12, 18, 10);
    DateTime now() => clock = clock.add(const Duration(minutes: 1));
    repo = SqliteBodyRepository(db.database, now: now);
    queue = SqliteBodyQueue(db.database, prefs, now: now);
    files = InMemoryBodyPhotoFiles();
    remote = OrderRemote();
    backupOn = true;
    photosBackupOn = true;
    ok(await repo.upsert(entry(1)));
  });
  tearDown(() => db.close());

  SyncBody sync() => SyncBody(
    remote: remote,
    repo: repo,
    queue: queue,
    backupOn: () => backupOn,
    consent: MemoryBodyConsentRemote(),
    consentStore: InMemoryBodyConsentStore(),
    files: files,
    photosBackupOn: () => photosBackupOn,
  );

  Future<String> addPhoto(int n, {int entryNo = 1}) async {
    final p = ok(
      await AddBodyPhoto(repo, files, newId: () => uuid(200 + n))(
        entryId: uuid(entryNo),
        pose: BodyPose.front,
        jpeg: Uint8List.fromList([n]),
      ),
    );
    return p.id;
  }

  group('what may leave the phone', () {
    test(
      'nothing: backup on but photo backup off, no share with photos',
      () async {
        photosBackupOn = false;
        final id = await addPhoto(1);
        expect(await sync()(), BodySyncOutcome.done);
        expect(remote.events, ['entries', 'pullphotos:0']);
        final p = ok(await repo.photosOf(uuid(1))).single;
        expect(p.id, id);
        expect(p.rowSynced, isFalse);
        expect(files.local, hasLength(1));
      },
    );

    test('nothing: photo backup on but backup off and no share', () async {
      backupOn = false;
      await addPhoto(1);
      await sync()();
      expect(remote.events.any((e) => e.startsWith('rows')), isFalse);
      expect(remote.events.any((e) => e.startsWith('upload')), isFalse);
    });

    test('a share with photos lets them go (backup off)', () async {
      backupOn = false;
      photosBackupOn = false;
      remote.shares = const [BodyShare(membershipId: 'm1', photos: true)];
      await addPhoto(1);
      await sync()();
      expect(remote.events, contains('upload:${uuid(201)}'));
    });

    test('a share WITHOUT photos does not', () async {
      photosBackupOn = false;
      remote.shares = const [BodyShare(membershipId: 'm1', photos: false)];
      await addPhoto(1);
      await sync()();
      expect(remote.events.any((e) => e.startsWith('upload')), isFalse);
    });

    test('without the photo files the photo sync is off', () async {
      await addPhoto(1);
      final plain = SyncBody(
        remote: remote,
        repo: repo,
        queue: queue,
        backupOn: () => true,
        consent: MemoryBodyConsentRemote(),
        consentStore: InMemoryBodyConsentStore(),
      );
      await plain();
      expect(remote.events, ['entries']);
    });
  });

  group('order', () {
    test('the entry, then the photo row, then the file', () async {
      await addPhoto(1);
      expect(await sync()(), BodySyncOutcome.done);
      expect(remote.events.take(3), [
        'entries',
        'rows:add-${uuid(201)}',
        'upload:${uuid(201)}',
      ]);
      final p = ok(await repo.photosOf(uuid(1))).single;
      expect(p.rowSynced, isTrue);
      expect(p.uploadedAt, isNotNull);
      // A second run sends nothing more.
      remote.events.clear();
      await sync()();
      expect(remote.events, ['pullphotos:0']);
    });

    test('rows go in one call for all new photos, before any file', () async {
      await addPhoto(1);
      await addPhoto(2);
      await sync()();
      final rowsAt = remote.events.indexWhere((e) => e.startsWith('rows'));
      final firstUpload = remote.events.indexWhere(
        (e) => e.startsWith('upload'),
      );
      expect(rowsAt, lessThan(firstUpload));
      expect(remote.events.where((e) => e.startsWith('rows')), hasLength(1));
    });

    test('a file that fails to upload is tried again next run', () async {
      await addPhoto(1);
      remote.failUpload = true;
      expect(await sync()(), BodySyncOutcome.retry);
      expect(ok(await repo.photosOf(uuid(1))).single.uploadedAt, isNull);
      remote.failUpload = false;
      remote.events.clear();
      expect(await sync()(), BodySyncOutcome.done);
      expect(remote.events, contains('upload:${uuid(201)}'));
      expect(
        remote.events.any((e) => e.startsWith('rows')),
        isFalse,
        reason: 'the row was already sent',
      );
    });

    test('the file delete comes before the tombstone', () async {
      await addPhoto(1);
      await sync()();
      remote.events.clear();
      ok(await DeleteBodyPhoto(repo, files)(uuid(201)));
      await sync()();
      expect(remote.events.take(2), [
        'rmfile:${uuid(201)}',
        'rows:del-${uuid(201)}',
      ]);
      expect(ok(await repo.photosToSync()), isEmpty);
    });

    test('a failed file delete still tombstones and is retried', () async {
      await addPhoto(1);
      await sync()();
      remote.events.clear();
      ok(await DeleteBodyPhoto(repo, files)(uuid(201)));
      remote.failFileDelete = true;
      expect(await sync()(), BodySyncOutcome.done);
      expect(remote.events.take(2), [
        'rmfile:${uuid(201)}',
        'rows:del-${uuid(201)}',
      ]);
      expect(await queue.fileDeleteRetries(), {uuid(201)});
      expect(ok(await repo.photosToSync()), isEmpty);

      // Next sync: the retry list is tried first.
      remote.events.clear();
      remote.failFileDelete = false;
      await sync()();
      expect(remote.events.first, 'rmfile:${uuid(201)}');
      expect(await queue.fileDeleteRetries(), isEmpty);
    });

    test(
      'a retry that still fails keeps the id and ends the run as retry',
      () async {
        await queue.addFileDeleteRetry(uuid(201));
        remote.failFileDelete = true;
        expect(await sync()(), BodySyncOutcome.retry);
        expect(await queue.fileDeleteRetries(), {uuid(201)});
      },
    );

    test('deletes go out even with both switches off', () async {
      await addPhoto(1);
      await sync()();
      photosBackupOn = false;
      backupOn = false;
      remote.events.clear();
      ok(await DeleteBodyPhoto(repo, files)(uuid(201)));
      await sync()();
      expect(remote.events, contains('rows:del-${uuid(201)}'));
    });

    test('a photo of an entry that is not on the account waits', () async {
      ok(await repo.upsert(entry(2)));
      // Entry 2 is sent in the same run (backup on), so its photo goes too.
      await addPhoto(1, entryNo: 2);
      await sync()();
      expect(remote.events, contains('upload:${uuid(201)}'));
    });
  });

  group('refused', () {
    test(
      'too_many_body_photos marks a problem and is not sent again',
      () async {
        await addPhoto(1);
        remote.refusePhotos = {uuid(201)};
        expect(await sync()(), BodySyncOutcome.done);
        expect(await queue.photoProblems(), {uuid(201)});
        remote.events.clear();
        await sync()();
        expect(remote.events.any((e) => e.startsWith('rows')), isFalse);
        expect(remote.events.any((e) => e.startsWith('upload')), isFalse);
        expect(
          files.local,
          hasLength(1),
          reason: 'the photo stays on the phone',
        );
      },
    );
  });

  group('pull', () {
    test('another phone photo arrives as a row and a delete removes the '
        'file', () async {
      remote.photoPages = [
        [
          RemoteBodyPhotoRow(
            id: uuid(300),
            seq: 4,
            entryId: uuid(1),
            pose: BodyPose.side,
            createdAt: DateTime.utc(2026, 12, 2),
          ),
        ],
      ];
      await sync()();
      final p = ok(await repo.photosOf(uuid(1))).single;
      expect(p.id, uuid(300));
      expect(p.hasLocalFile, isFalse);
      expect(await queue.photoPullCursor(), 4);

      await files.writeCache(uuid(300), Uint8List(1));
      remote.photoPages = [
        [RemoteBodyPhotoRow(id: uuid(300), seq: 5)],
      ];
      await sync()();
      expect(ok(await repo.photosOf(uuid(1))), isEmpty);
      expect(files.cache, isEmpty);
      expect(await queue.photoPullCursor(), 5);
    });

    test(
      'pulling needs neither switch: another phone photo shows up',
      () async {
        backupOn = false;
        photosBackupOn = false;
        remote.photoPages = [
          [
            RemoteBodyPhotoRow(
              id: uuid(300),
              seq: 1,
              entryId: uuid(1),
              pose: BodyPose.front,
              createdAt: DateTime.utc(2026, 12, 2),
            ),
          ],
        ];
        await sync()();
        expect(ok(await repo.photosOf(uuid(1))), hasLength(1));
      },
    );
  });
}
