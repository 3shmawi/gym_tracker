import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/data/in_memory_body_photo_files.dart';
import 'package:gym_tracker/features/body/data/local_body_photo_files.dart';
import 'package:gym_tracker/features/body/data/prefs_body_photo_prefs.dart';
import 'package:gym_tracker/features/body/data/sqlite_body_queue.dart';
import 'package:gym_tracker/features/body/data/sqlite_body_repository.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_entry_usecases.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_photo_usecases.dart';
import 'package:gym_tracker/features/body/domain/usecases/set_body_share.dart';
import 'package:gym_tracker/features/workout/data/local/workout_database.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../../helpers/memory_body.dart';
import '../helpers.dart';

class _FailingAdd extends MemoryBodyRepository {
  @override
  Future<Result<void>> addPhoto(BodyPhoto photo) async =>
      const Failed(BodyUnavailableFailure());
}

BodyPhoto photo(
  int i, {
  int entry = 1,
  BodyPose pose = BodyPose.front,
  DateTime? at,
}) => BodyPhoto(
  id: uuid(100 + i),
  entryId: uuid(entry),
  pose: pose,
  createdAt: at ?? DateTime.utc(2026, 12, 3, i),
);

void main() {
  sqfliteFfiInit();

  group('LocalBodyPhotoFiles', () {
    late Directory support;
    late Directory temp;
    late List<String> excluded;
    late LocalBodyPhotoFiles files;

    setUp(() {
      support = Directory.systemTemp.createTempSync('azm_support');
      temp = Directory.systemTemp.createTempSync('azm_temp');
      excluded = [];
      files = LocalBodyPhotoFiles(
        support: () async => support,
        temp: () async => temp,
        exclude: (dir) async {
          excluded.add(dir.path);
          return true;
        },
      );
    });
    tearDown(() {
      support.deleteSync(recursive: true);
      temp.deleteSync(recursive: true);
    });

    test('writes <id>.jpg in body_photos/ and reads it back', () async {
      await files.write(uuid(1), Uint8List.fromList([1, 2, 3]));
      final file = File('${support.path}/body_photos/${uuid(1)}.jpg');
      expect(file.existsSync(), isTrue);
      expect(await files.read(uuid(1)), [1, 2, 3]);
      expect(
        Directory('${support.path}/body_photos').listSync().length,
        1,
        reason: 'no temp file is left behind',
      );
    });

    test('the folder is left out of the backup when it is made', () async {
      await files.write(uuid(1), Uint8List(1));
      expect(excluded, ['${support.path}/body_photos']);
    });

    test('a missing file reads as null; delete removes it', () async {
      expect(await files.read(uuid(2)), isNull);
      await files.write(uuid(2), Uint8List.fromList([5]));
      await files.delete(uuid(2));
      expect(await files.read(uuid(2)), isNull);
      await files.delete(uuid(2)); // twice is fine
    });

    test('a downloaded copy goes to the temporary cache, and clearCache '
        'empties it but not the photos', () async {
      await files.write(uuid(1), Uint8List.fromList([1]));
      await files.writeCache(uuid(2), Uint8List.fromList([2]));
      expect(
        File('${temp.path}/body_photos_cache/${uuid(2)}.jpg').existsSync(),
        isTrue,
      );
      expect(await files.read(uuid(2)), [2]);
      await files.clearCache();
      expect(await files.read(uuid(2)), isNull);
      expect(await files.read(uuid(1)), [1]);
    });

    test('deleteAll removes every photo and every copy', () async {
      await files.write(uuid(1), Uint8List(1));
      await files.write(uuid(2), Uint8List(1));
      await files.writeCache(uuid(3), Uint8List(1));
      await files.deleteAll();
      expect(await files.read(uuid(1)), isNull);
      expect(await files.read(uuid(2)), isNull);
      expect(await files.read(uuid(3)), isNull);
    });

    test('a name that is not a UUID never touches the disk', () async {
      final outside = File('${support.path}/secret.jpg')..writeAsBytesSync([1]);
      for (final bad in ['../secret', '../../x', 'a/b', '', 'x']) {
        await expectLater(
          files.write(bad, Uint8List(1)),
          throwsA(isA<ArgumentError>()),
        );
        expect(await files.read(bad), isNull);
        await files.delete(bad);
      }
      expect(outside.existsSync(), isTrue);
    });
  });

  group('PrefsBodyPhotoPrefs', () {
    test('photo backup is off by default and is kept', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final a = PrefsBodyPhotoPrefs(prefs);
      expect(a.backupOn, isFalse);
      await a.setBackupOn(value: true);
      expect(PrefsBodyPhotoPrefs(prefs).backupOn, isTrue);
      await a.setBackupOn(value: false);
      expect(PrefsBodyPhotoPrefs(prefs).backupOn, isFalse);
    });
  });

  group('sqlite photos', () {
    late WorkoutDatabase db;
    late SqliteBodyRepository repo;
    late SqliteBodyQueue queue;
    late SharedPreferences prefs;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      db = await WorkoutDatabase.open(
        factory: databaseFactoryFfi,
        path: inMemoryDatabasePath,
        prefs: prefs,
      );
      var clock = DateTime.utc(2026, 12, 18, 10);
      DateTime now() => clock = clock.add(const Duration(minutes: 1));
      repo = SqliteBodyRepository(db.database, now: now);
      queue = SqliteBodyQueue(db.database, prefs, now: now);
      ok(await repo.upsert(entry(1)));
    });
    tearDown(() => db.close());

    test('add, list per entry and all (newest first), count', () async {
      ok(await repo.addPhoto(photo(1)));
      ok(await repo.addPhoto(photo(2, pose: BodyPose.side)));
      ok(await repo.addPhoto(photo(3, entry: 2)));
      final of1 = ok(await repo.photosOf(uuid(1)));
      expect(of1.map((p) => p.pose), [BodyPose.front, BodyPose.side]);
      expect(of1.first.hasLocalFile, isTrue);
      expect(of1.first.rowSynced, isFalse);
      expect(of1.first.onAccount, isFalse);
      expect(ok(await repo.allPhotos()).map((p) => p.id), [
        uuid(103),
        uuid(102),
        uuid(101),
      ]);
      expect(ok(await repo.countLivePhotos()), 3);
    });

    test('the row keeps a file name, never a full path', () async {
      ok(await repo.addPhoto(photo(1)));
      final rows = await db.database.query('body_photos');
      expect(rows.single['local_path'], '${uuid(101)}.jpg');
    });

    test('deleting a photo the account never had removes the row', () async {
      ok(await repo.addPhoto(photo(1)));
      ok(await repo.markPhotoDeleted(uuid(101)));
      expect(await db.database.query('body_photos'), isEmpty);
    });

    test('deleting a photo the account has leaves a tombstone', () async {
      ok(await repo.addPhoto(photo(1)));
      ok(await repo.markPhotoSynced(uuid(101), uploaded: true));
      ok(await repo.markPhotoDeleted(uuid(101)));
      expect(ok(await repo.allPhotos()), isEmpty);
      final waiting = ok(await repo.photosToSync());
      expect(waiting.single.deleted, isTrue);
      expect(waiting.single.onAccount, isTrue);
      expect(waiting.single.hasLocalFile, isFalse);
      ok(await repo.markPhotoSynced(uuid(101), deleted: true));
      expect(await db.database.query('body_photos'), isEmpty);
    });

    test('a photo deleted after it was sent keeps its tombstone', () async {
      ok(await repo.addPhoto(photo(1)));
      ok(await repo.markPhotoSynced(uuid(101)));
      ok(await repo.markPhotoDeleted(uuid(101)));
      // The confirmation of the earlier send arrives late.
      ok(await repo.markPhotoSynced(uuid(101), uploaded: true));
      expect(ok(await repo.photosToSync()).single.deleted, isTrue);
    });

    test('photosToSync: a row waits for its entry to be on the account, '
        'then the file waits for the row', () async {
      ok(await repo.addPhoto(photo(1)));
      expect(
        ok(await repo.photosToSync()),
        isEmpty,
        reason: 'the entry is not on the account yet',
      );
      await queue.markSynced(uuid(1), entry(1).updatedAt);
      final rows = ok(await repo.photosToSync());
      expect(rows.single.rowSynced, isFalse);
      ok(await repo.markPhotoSynced(uuid(101)));
      final files = ok(await repo.photosToSync());
      expect(files.single.rowSynced, isTrue);
      expect(files.single.uploadedAt, isNull);
      ok(await repo.markPhotoSynced(uuid(101), uploaded: true));
      expect(ok(await repo.photosToSync()), isEmpty);
      expect(ok(await repo.photosOf(uuid(1))).single.uploadedAt, isNotNull);
    });

    test('applyRemotePhotos adds another phone photo without a file, '
        'a delete there removes it here', () async {
      final created = DateTime.utc(2026, 12, 5, 7);
      final n = ok(
        await repo.applyRemotePhotos([
          RemoteBodyPhotoRow(
            id: uuid(150),
            seq: 7,
            entryId: uuid(1),
            pose: BodyPose.back,
            createdAt: created,
          ),
        ]),
      );
      expect(n, 1);
      final p = ok(await repo.photosOf(uuid(1))).single;
      expect(p.hasLocalFile, isFalse);
      expect(p.onAccount, isTrue);
      expect(p.createdAt, created);
      // Again: nothing changes.
      expect(
        ok(
          await repo.applyRemotePhotos([
            RemoteBodyPhotoRow(
              id: uuid(150),
              seq: 7,
              entryId: uuid(1),
              pose: BodyPose.back,
              createdAt: created,
            ),
          ]),
        ),
        0,
      );
      expect(ok(await repo.photosToSync()), isEmpty);
      ok(
        await repo.applyRemotePhotos([
          RemoteBodyPhotoRow(id: uuid(150), seq: 8),
        ]),
      );
      expect(ok(await repo.photosOf(uuid(1))), isEmpty);
    });

    test('a delete that waits here beats the account row', () async {
      ok(await repo.addPhoto(photo(1)));
      ok(await repo.markPhotoSynced(uuid(101), uploaded: true));
      ok(await repo.markPhotoDeleted(uuid(101)));
      ok(
        await repo.applyRemotePhotos([
          RemoteBodyPhotoRow(
            id: uuid(101),
            seq: 9,
            entryId: uuid(1),
            pose: BodyPose.front,
            createdAt: DateTime.utc(2026, 12, 3, 1),
          ),
        ]),
      );
      expect(ok(await repo.photosToSync()).single.deleted, isTrue);
    });

    test('clear removes the photo rows too', () async {
      ok(await repo.addPhoto(photo(1)));
      ok(await repo.clear());
      expect(await db.database.query('body_photos'), isEmpty);
    });

    test('errors name the step only, never a path or a value', () async {
      await db.database.execute('DROP TABLE body_photos');
      final r = await repo.addPhoto(photo(1));
      expect(r, isA<Failed<void>>());
      expect('${(r as Failed).failure.cause}', 'BodyStoreError(photo_add)');
    });

    test('queue: cursor, problems and the file-delete retries', () async {
      expect(await queue.photoPullCursor(), 0);
      await queue.setPhotoPullCursor(42);
      expect(await queue.photoPullCursor(), 42);
      await queue.markPhotoProblem(uuid(5));
      await queue.markPhotoProblem(uuid(5));
      expect(await queue.photoProblems(), {uuid(5)});
      await queue.addFileDeleteRetry(uuid(6));
      await queue.addFileDeleteRetry(uuid(7));
      await queue.clearFileDeleteRetry(uuid(6));
      expect(await queue.fileDeleteRetries(), {uuid(7)});
    });

    test(
      'queue.resetAll: the account was erased, files here wait again',
      () async {
        ok(await repo.addPhoto(photo(1)));
        ok(await repo.markPhotoSynced(uuid(101), uploaded: true));
        ok(
          await repo.applyRemotePhotos([
            RemoteBodyPhotoRow(
              id: uuid(150),
              seq: 3,
              entryId: uuid(1),
              pose: BodyPose.back,
              createdAt: DateTime.utc(2026, 12, 5),
            ),
          ]),
        );
        await queue.setPhotoPullCursor(9);
        await queue.markPhotoProblem(uuid(101));
        await queue.addFileDeleteRetry(uuid(101));
        await queue.resetAll();
        final left = ok(await repo.photosOf(uuid(1)));
        expect(
          left.map((p) => p.id),
          [uuid(101)],
          reason:
              "the other phone's "
              'picture was only on the account',
        );
        expect(left.single.onAccount, isFalse);
        expect(left.single.uploadedAt, isNull);
        expect(await queue.photoPullCursor(), 0);
        expect(await queue.photoProblems(), isEmpty);
        expect(await queue.fileDeleteRetries(), isEmpty);
      },
    );

    group('use cases', () {
      late InMemoryBodyPhotoFiles files;
      setUp(() => files = InMemoryBodyPhotoFiles());

      test('AddBodyPhoto writes the file, then the row', () async {
        final added = ok(
          await AddBodyPhoto(repo, files, newId: () => uuid(120))(
            entryId: uuid(1),
            pose: BodyPose.side,
            jpeg: Uint8List.fromList([1, 2]),
          ),
        );
        expect(files.local[added.id], [1, 2]);
        expect(ok(await repo.photosOf(uuid(1))).single.pose, BodyPose.side);
      });

      test('AddBodyPhoto refuses a 4th photo on an entry and leaves no '
          'file', () async {
        var n = 0;
        Future<Result<BodyPhoto>> add() => AddBodyPhoto(
          repo,
          files,
          newId: () => uuid(130 + n++),
        )(entryId: uuid(1), pose: BodyPose.other, jpeg: Uint8List(1));
        for (var i = 0; i < 3; i++) {
          ok(await add());
        }
        final fourth = await add();
        expect((fourth as Failed).failure, isA<BodyPhotoLimitFailure>());
        expect(files.local, hasLength(3));
        expect(ok(await repo.countLivePhotos()), 3);
      });

      test('AddBodyPhoto refuses past 300 on the phone', () async {
        for (var e = 0; e < 101; e++) {
          ok(await repo.upsert(entry(10 + e)));
        }
        for (var i = 0; i < 300; i++) {
          ok(await repo.addPhoto(photo(i + 1, entry: 10 + i ~/ 3)));
        }
        final r = await AddBodyPhoto(repo, files)(
          entryId: uuid(1),
          pose: BodyPose.front,
          jpeg: Uint8List(1),
        );
        expect((r as Failed).failure, isA<BodyPhotoLimitFailure>());
      });

      test('AddBodyPhoto takes the file back when the row fails', () async {
        final failing = _FailingAdd();
        final r = await AddBodyPhoto(failing, files, newId: () => uuid(140))(
          entryId: uuid(1),
          pose: BodyPose.front,
          jpeg: Uint8List(1),
        );
        expect(r, isA<Failed<BodyPhoto>>());
        expect(files.local, isEmpty);
      });

      test('DeleteBodyPhoto removes the row and the file here', () async {
        await files.write(uuid(101), Uint8List(1));
        ok(await repo.addPhoto(photo(1)));
        ok(await DeleteBodyPhoto(repo, files)(uuid(101)));
        expect(files.local, isEmpty);
        expect(ok(await repo.photosOf(uuid(1))), isEmpty);
      });

      test('DeleteBodyEntry takes its photos with it', () async {
        await files.write(uuid(101), Uint8List(1));
        ok(await repo.addPhoto(photo(1)));
        ok(await repo.markPhotoSynced(uuid(101), uploaded: true));
        ok(await DeleteBodyEntry(repo, files)(uuid(1)));
        expect(files.local, isEmpty);
        expect(ok(await repo.allPhotos()), isEmpty);
        expect(
          ok(await repo.photosToSync()).single.deleted,
          isTrue,
          reason: 'the account still has to delete it',
        );
      });

      test('EraseBodyOnPhone removes rows, files, cursors', () async {
        await files.write(uuid(101), Uint8List(1));
        await files.writeCache(uuid(102), Uint8List(1));
        ok(await repo.addPhoto(photo(1)));
        await queue.setPhotoPullCursor(5);
        await EraseBodyOnPhone(repo, queue, files)();
        expect(files.local, isEmpty);
        expect(files.cache, isEmpty);
        expect(await db.database.query('body_photos'), isEmpty);
        expect(await queue.photoPullCursor(), 0);
      });
    });
  });
}
