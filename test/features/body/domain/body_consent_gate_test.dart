import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/storage/private_database.dart';
import 'package:gym_tracker/features/body/data/in_memory_body_photo_files.dart';
import 'package:gym_tracker/features/body/data/prefs_body_consent_store.dart';
import 'package:gym_tracker/features/body/data/sqlite_body_queue.dart';
import 'package:gym_tracker/features/body/data/sqlite_body_repository.dart';
import 'package:gym_tracker/features/body/domain/entities/body_consent.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';
import 'package:gym_tracker/features/body/domain/entities/body_share.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_consent_usecases.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_photo_usecases.dart';
import 'package:gym_tracker/features/body/domain/usecases/set_body_share.dart';
import 'package:gym_tracker/features/body/domain/usecases/share_for_checkin.dart';
import 'package:gym_tracker/features/body/domain/usecases/sync_body.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../../helpers/memory_body.dart';
import '../helpers.dart';

/// The account, writing down what was sent to it, in order.
class _Remote extends MemoryBodyRemote {
  final events = <String>[];
  String? refuseWith;
  AppFailure? removeFailure;
  AppFailure? downloadFailure;

  @override
  Future<Result<BodySaved>> saveEntries(List<BodyEntry> entries) async {
    events.add(
      'entries:${entries.map((e) => e.deleted ? 'del' : 'add').join(',')}',
    );
    if (refuseWith case final reason?) {
      return Success(
        BodySaved(refused: {for (final e in entries) e.id: reason}),
      );
    }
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
  Future<Result<BodySaved>> savePhotoRows(List<BodyPhotoItem> items) async {
    events.add('rows:${items.map((i) => i.deleted ? 'del' : 'add').join(',')}');
    return await super.savePhotoRows(items);
  }

  @override
  Future<Result<void>> uploadPhoto(String id, Uint8List bytes) async {
    events.add('upload');
    return await super.uploadPhoto(id, bytes);
  }

  @override
  Future<Result<void>> deletePhotoFile(String id) async {
    events.add('rmfile');
    return await super.deletePhotoFile(id);
  }

  @override
  Future<Result<Uint8List?>> downloadPhoto(String id) async {
    if (downloadFailure case final f?) return Failed(f);
    return await super.downloadPhoto(id);
  }

  @override
  Future<Result<void>> removeAllPhotoFiles() async {
    events.add('removeAll');
    if (removeFailure case final f?) return Failed(f);
    return await super.removeAllPhotoFiles();
  }
}

BodyConsent _answer({
  bool body = true,
  bool photos = true,
  bool withdrawn = false,
  int at = 29,
}) {
  BodyConsentChoice choice({required bool agreed}) => BodyConsentChoice(
    agreed: agreed,
    at: agreed || withdrawn ? DateTime.utc(2026, 12, at) : null,
  );
  return BodyConsent(
    version: '2026-12-29',
    body: choice(agreed: body),
    photos: choice(agreed: photos),
  );
}

void main() {
  sqfliteFfiInit();
  late PrivateDatabase db;
  late SharedPreferences prefs;
  late SqliteBodyRepository repo;
  late SqliteBodyQueue queue;
  late InMemoryBodyPhotoFiles files;
  late InMemoryBodyConsentStore store;
  late MemoryBodyConsentRemote consent;
  late _Remote remote;
  late int photosBackupOff;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    db = await PrivateDatabase.open(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    var clock = DateTime.utc(2026, 12, 18, 10);
    DateTime now() => clock = clock.add(const Duration(minutes: 1));
    repo = SqliteBodyRepository(db.database, now: now);
    queue = SqliteBodyQueue(db.database, prefs, now: now);
    files = InMemoryBodyPhotoFiles();
    store = InMemoryBodyConsentStore();
    consent = MemoryBodyConsentRemote();
    remote = _Remote();
    photosBackupOff = 0;
  });
  tearDown(() => db.close());

  SyncBody sync() => SyncBody(
    remote: remote,
    repo: repo,
    queue: queue,
    backupOn: () => true,
    consent: consent,
    consentStore: store,
    files: files,
    photosBackupOn: () => true,
    onPhotosWithdrawn: () async => photosBackupOff++,
  );

  Future<String> addPhoto(int n, {int entryNo = 1}) async => ok(
    await AddBodyPhoto(repo, files, newId: () => uuid(200 + n))(
      entryId: uuid(entryNo),
      pose: BodyPose.front,
      jpeg: Uint8List.fromList([0xFF, 0xD8, n, 1]),
    ),
  ).id;

  /// Entry 1 with a photo, both on the account; a gym's entry 2; a photo only
  /// the account has (from another phone).
  Future<void> synced() async {
    ok(await repo.upsert(entry(1)));
    await addPhoto(1);
    expect(await sync()(), BodySyncOutcome.done);
    ok(
      await repo.applyRemote([
        RemoteBodyRow(
          id: uuid(2),
          seq: 7,
          entry: entry(2, source: BodySource.gym),
        ),
      ]),
    );
    ok(
      await repo.applyRemotePhotos([
        RemoteBodyPhotoRow(
          id: uuid(300),
          seq: 8,
          entryId: uuid(2),
          pose: BodyPose.side,
          createdAt: DateTime.utc(2026, 12, 18),
        ),
      ]),
    );
    await queue.setPullCursor(7);
    await queue.setPhotoPullCursor(8);
    await queue.setCachedShares(const [
      BodyShare(membershipId: 'm', photos: true),
    ]);
    remote.events.clear();
  }

  group('the gate', () {
    test('a consent that fails to load sends and pulls nothing', () async {
      ok(await repo.upsert(entry(1)));
      consent.failWith = const NetworkFailure();
      expect(await sync()(), BodySyncOutcome.retry);
      consent.failWith = const UnauthorizedFailure();
      expect(await sync()(), BodySyncOutcome.localOnly);
      expect(remote.events, isEmpty);
    });

    test('no answer: nothing new leaves, deletes do', () async {
      await synced();
      consent.state = _answer(body: false, photos: false);
      ok(await repo.upsert(entry(3)));
      await addPhoto(3);
      ok(await repo.markPhotoDeleted(uuid(201)));
      ok(await repo.markDeleted(uuid(2)));
      expect(await sync()(), BodySyncOutcome.done);
      expect(remote.events, ['entries:del', 'rmfile', 'rows:del']);
      expect(await queue.pending(10), hasLength(1), reason: 'entry 3 waits');
    });

    test('photos not agreed: entries go, photos stay', () async {
      consent.state = _answer(photos: false);
      ok(await repo.upsert(entry(1)));
      await addPhoto(1);
      await sync()();
      expect(remote.events, ['entries:add']);
      expect(files.local, hasLength(1));
    });

    test('consent_required is not a problem: the entry waits', () async {
      ok(await repo.upsert(entry(1)));
      remote.refuseWith = 'consent_required';
      expect(await sync()(), BodySyncOutcome.needsConsent);
      expect(await queue.pending(10), hasLength(1));
    });

    test('files still to remove: first, and no photo goes before', () async {
      store.filesToRemove = true;
      remote.removeFailure = const NetworkFailure();
      ok(await repo.upsert(entry(1)));
      await addPhoto(1);
      expect(await sync()(), BodySyncOutcome.retry);
      expect(remote.events, ['removeAll', 'entries:add']);
      expect(store.filesToRemove, isTrue);
      remote
        ..removeFailure = null
        ..events.clear();
      expect(await sync()(), BodySyncOutcome.done);
      expect(remote.events, ['removeAll', 'rows:add', 'upload']);
      expect(store.filesToRemove, isFalse);
    });
  });

  group('detach', () {
    test('withdrawn on another phone: once, keeping what is here', () async {
      await synced();
      consent.state = _answer(body: false, photos: false, withdrawn: true);
      expect(await sync()(), BodySyncOutcome.done);
      final entries = ok(await repo.list());
      expect(entries.map((e) => e.id), unorderedEquals([uuid(1), uuid(2)]));
      expect(entries.every((e) => e.source == BodySource.self), isTrue);
      expect(entries.every((e) => e.gymId == null), isTrue);
      expect(files.local.keys, [uuid(201)]);
      final photos = ok(await repo.allPhotos());
      expect(photos.map((p) => p.id), [uuid(201)]);
      expect(photos.single.onAccount, isFalse);
      expect(await queue.pullCursor(), 0);
      expect(await queue.photoPullCursor(), 0);
      expect(await queue.cachedShares(), isEmpty);
      expect(await queue.pending(10), hasLength(2));
      expect(photosBackupOff, 1);
      expect(remote.events, isEmpty);
      await sync()();
      expect(photosBackupOff, 1, reason: 'once per withdrawal');
    });

    test('photos only: entries stay as they are', () async {
      await synced();
      consent.state = BodyConsent(
        version: '2026-12-29',
        body: _answer().body,
        photos: BodyConsentChoice(at: DateTime.utc(2026, 12, 30)),
      );
      remote.shares.add(const BodyShare(membershipId: 'm', photos: false));
      await sync()();
      final entries = ok(await repo.list());
      expect(entries.where((e) => e.source == BodySource.gym), hasLength(1));
      expect(await queue.pullCursor(), 7);
      expect(ok(await repo.allPhotos()).map((p) => p.id), [uuid(201)]);
      expect(files.local, hasLength(1));
      expect(await queue.cachedShares(), const [
        BodyShare(membershipId: 'm', photos: false),
      ]);
    });

    test('a waiting delete is dropped, never a live entry', () async {
      await synced();
      ok(await repo.markDeleted(uuid(1)));
      ok(await repo.detachFromAccount(photosOnly: false));
      expect(ok(await repo.list()).map((e) => e.id), [uuid(2)]);
      expect(await queue.pending(10), hasLength(1));
    });
  });

  group('withdraw', () {
    WithdrawBodyConsent withdraw() => WithdrawBodyConsent(
      consent: consent,
      remote: remote,
      store: store,
      detach: DetachWithdrawnBody(
        repo: repo,
        queue: queue,
        store: store,
        onPhotosWithdrawn: () async => photosBackupOff++,
      ),
    );

    test('the server refuses: nothing changes', () async {
      await synced();
      consent.failWith = const NetworkFailure();
      final result = await withdraw()({BodyConsentKind.body});
      expect(result, isA<Failed<BodyWithdrawal>>());
      expect(store.filesToRemove, isFalse);
      expect(await queue.pullCursor(), 7);
      expect(ok(await repo.allPhotos()), hasLength(2));
      expect(photosBackupOff, 0);
      expect(remote.events, isEmpty);
    });

    test('done: detached, backup off, files removed', () async {
      await synced();
      final done = ok(await withdraw()({BodyConsentKind.body}));
      expect(done.finished, isTrue);
      expect(store.filesToRemove, isFalse);
      expect(remote.events, ['removeAll']);
      expect(photosBackupOff, 1);
      expect(ok(await repo.list()), hasLength(2));
      expect(files.local, hasLength(1));
    });

    test('files not removed: kept to do, and sync finishes it', () async {
      await synced();
      remote.removeFailure = const NetworkFailure();
      final done = ok(await withdraw()({BodyConsentKind.photos}));
      expect(done.finished, isFalse);
      expect(store.filesToRemove, isTrue);
      remote.removeFailure = null;
      await sync()();
      expect(store.filesToRemove, isFalse);
    });

    test('the phone store fails: the server copy is still gone', () async {
      final result = await WithdrawBodyConsent(
        consent: consent,
        remote: remote,
        store: store,
        detach: DetachWithdrawnBody(
          repo: const UnavailableBodyRepository(),
          queue: queue,
          store: store,
        ),
      )({BodyConsentKind.body});
      expect(result, isA<Success<BodyWithdrawal>>());
      expect(store.handledBodyWithdrawal, isNull, reason: 'sync tries again');
      expect(remote.events, ['removeAll']);
    });
  });

  group('save to this phone first', () {
    SaveAccountPhotos save() => SaveAccountPhotos(repo, remote, files);

    test('downloads the photos only the account has', () async {
      await synced();
      remote.files[uuid(300)] = Uint8List.fromList([0xFF, 0xD8, 3, 4]);
      expect(ok(await save().pending()), hasLength(1));
      ok(await save()());
      expect(ok(await save().pending()), isEmpty);
      expect(files.local, hasLength(2));
    });

    test('stops at a failure, a missing or a wrong file', () async {
      await synced();
      for (final bytes in <List<int>?>[
        null,
        [1, 2, 3, 4],
        [0xFF, 0xD8],
      ]) {
        remote.files.remove(uuid(300));
        if (bytes != null) remote.files[uuid(300)] = Uint8List.fromList(bytes);
        expect(await save()(), isA<Failed<void>>(), reason: '$bytes');
      }
      remote.downloadFailure = const NetworkFailure();
      expect(await save()(), isA<Failed<void>>());
      expect(files.local, hasLength(1));
    });
  });

  group('shares and check-ins need a yes', () {
    BodyConsentProblem? problem(Result<Object?> r) => switch (r) {
      Failed(failure: BodyConsentFailure(:final problem)) => problem,
      _ => null,
    };

    test('turning a share on is refused without it, off never', () async {
      consent.state = _answer(body: false, photos: false);
      final share = SetBodyShare(remote, queue, consent);
      expect(problem(await share('m', on: true)), BodyConsentProblem.required);
      expect(remote.calls, isEmpty);
      ok(await share('m', on: false));
      // Photos off on a share that is on never asks either.
      await queue.setCachedShares(const [
        BodyShare(membershipId: 'm', photos: true),
      ]);
      ok(await share('m', on: true));
      expect(
        problem(await share('m', on: true, photos: true)),
        BodyConsentProblem.required,
      );
    });

    test('a check-in sends nothing without it', () async {
      ok(await repo.upsert(entry(1)));
      final photo = await addPhoto(1);
      final upload = UploadForCheckin(
        repo: repo,
        remote: remote,
        queue: queue,
        files: files,
        consent: consent,
        consentStore: store,
      );
      consent.state = _answer(body: false, photos: false);
      expect(
        problem(await upload(entry: entry(1), photoIds: const [])),
        BodyConsentProblem.required,
      );
      consent.state = _answer(photos: false);
      expect(
        problem(await upload(entry: entry(1), photoIds: [photo])),
        BodyConsentProblem.required,
      );
      expect(remote.events, isEmpty);
    });
  });

  test('a yes clears what was refused for want of it', () async {
    ok(await repo.upsert(entry(1)));
    await queue.markProblem(uuid(1), 'consent_required');
    await queue.markPhotoProblem('p');
    ok(
      await GiveBodyConsent(consent, queue)(
        {BodyConsentKind.body},
        version: '2026-12-29',
        locale: 'en',
        adultOrGuardian: true,
      ),
    );
    expect(await queue.pending(10), hasLength(1));
    expect(await queue.photoProblems(), isEmpty);
  });

  test('the store keeps times and flags, and clears', () async {
    final kept = PrefsBodyConsentStore(prefs);
    final at = DateTime.utc(2026, 12, 29, 1, 2, 3, 4, 5);
    await kept.setHandledWithdrawals(body: at, photos: at);
    await kept.setFilesToRemove(value: true);
    await kept.setAskedAfterSave();
    await kept.setAskedExistingAt(at);
    expect(kept.handledBodyWithdrawal, at);
    expect(kept.handledPhotosWithdrawal, at);
    expect(kept.filesToRemove, isTrue);
    expect(kept.askedAfterSave, isTrue);
    expect(kept.askedExistingAt, at);
    await EraseBodyOnPhone(repo, queue, files, kept)();
    expect(prefs.getKeys().where((k) => k.startsWith('body.consent')), isEmpty);
  });
}
