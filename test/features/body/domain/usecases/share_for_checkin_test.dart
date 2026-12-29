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
import 'package:gym_tracker/features/body/domain/usecases/share_for_checkin.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../../../helpers/memory_body.dart';
import '../../helpers.dart';

/// The account's side, as a list of what happened.
class _Remote implements BodyRemote {
  final events = <String>[];
  Failed<Object?>? failEntries;
  Failed<Object?>? failRows;
  Failed<Object?>? failUpload;
  bool refuseEntries = false;

  @override
  Future<Result<BodySaved>> saveEntries(List<BodyEntry> entries) async {
    events.add('entries:${entries.map((e) => e.id).join(',')}');
    if (failEntries case final f?) return Failed(f.failure);
    return Success(
      BodySaved(
        stored: refuseEntries ? const {} : {for (final e in entries) e.id},
        refused: refuseEntries
            ? {for (final e in entries) e.id: 'invalid_body_entry'}
            : const {},
      ),
    );
  }

  @override
  Future<Result<BodySaved>> savePhotoRows(List<BodyPhotoItem> items) async {
    events.add('rows:${items.map((i) => i.id).join(',')}');
    if (failRows case final f?) return Failed(f.failure);
    return Success(BodySaved(stored: {for (final i in items) i.id}));
  }

  @override
  Future<Result<void>> uploadPhoto(String id, Uint8List bytes) async {
    events.add('upload:$id');
    if (failUpload case final f?) return Failed(f.failure);
    return const Success(null);
  }

  @override
  Future<Result<BodyPage>> pull(int afterSeq, {int limit = 200}) async =>
      Success(BodyPage(rows: const [], lastSeq: afterSeq, received: 0));

  @override
  Future<Result<List<BodyShare>>> myShares() async => const Success([]);

  @override
  Future<Result<void>> setShare(
    String membershipId, {
    required bool on,
    required bool photos,
  }) async => const Success(null);

  @override
  Future<Result<void>> deleteAll() async => const Success(null);

  @override
  Future<Result<void>> deletePhotoFile(String id) async => const Success(null);

  @override
  Future<Result<Uint8List?>> downloadPhoto(String id) async =>
      const Success(null);

  @override
  Future<Result<BodyPhotoPage>> pullPhotos(
    int afterSeq, {
    int limit = 200,
  }) async =>
      Success(BodyPhotoPage(rows: const [], lastSeq: afterSeq, received: 0));

  @override
  Future<Result<void>> removeAllPhotoFiles() async => const Success(null);
}

void main() {
  sqfliteFfiInit();
  late PrivateDatabase db;
  late SqliteBodyRepository repo;
  late SqliteBodyQueue queue;
  late InMemoryBodyPhotoFiles files;
  late _Remote remote;
  late MemoryBodyConsentRemote consent;
  late InMemoryBodyConsentStore consentStore;

  setUp(() async {
    consent = MemoryBodyConsentRemote();
    consentStore = InMemoryBodyConsentStore();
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
    remote = _Remote();
    ok(await repo.upsert(entry(1)));
    ok(await repo.upsert(entry(2)));
  });
  tearDown(() => db.close());

  UploadForCheckin share() => UploadForCheckin(
    repo: repo,
    remote: remote,
    queue: queue,
    files: files,
    consent: consent,
    consentStore: consentStore,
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

  Future<BodyEntry> theEntry(int n) async => entry(n);

  test('uploads the entry, the rows and the files, with backup and shares off '
      '(nothing else leaves)', () async {
    final a = await addPhoto(1);
    final b = await addPhoto(2);
    final other = await addPhoto(3, entryNo: 2);

    final result = await share()(entry: await theEntry(1), photoIds: [a, b]);
    expect(result, isA<Success<void>>());
    expect(remote.events, [
      'entries:${uuid(1)}',
      'rows:$a,$b',
      'upload:$a',
      'upload:$b',
    ]);
    // Marked as sent: the normal sync would not send them again.
    final pending = await queue.pending(10);
    expect(pending.map((e) => e.id), [
      uuid(2),
    ], reason: 'the other entry waits');
    final photos = ok(await repo.photosOf(uuid(1)));
    expect(photos.every((p) => p.rowSynced && p.uploadedAt != null), isTrue);
    final others = ok(await repo.photosOf(uuid(2)));
    expect(others.single.id, other);
    expect(others.single.rowSynced, isFalse);
    expect(remote.events.any((e) => e.contains(other)), isFalse);
  });

  test('skips what is already on the account', () async {
    final a = await addPhoto(1);
    expect(
      await share()(entry: await theEntry(1), photoIds: [a]),
      isA<Success<void>>(),
    );
    remote.events.clear();
    expect(
      await share()(entry: await theEntry(1), photoIds: [a]),
      isA<Success<void>>(),
    );
    expect(remote.events, isEmpty);
  });

  test('an entry alone: only the entry', () async {
    expect(
      await share()(entry: await theEntry(1), photoIds: const []),
      isA<Success<void>>(),
    );
    expect(remote.events, ['entries:${uuid(1)}']);
  });

  test('a photo of another entry, or a deleted one, is a validation failure '
      'and nothing is sent', () async {
    final other = await addPhoto(3, entryNo: 2);
    final gone = await addPhoto(4);
    ok(await repo.markPhotoDeleted(gone));
    for (final id in [other, gone, uuid(999)]) {
      final result = await share()(entry: await theEntry(1), photoIds: [id]);
      expect((result as Failed).failure, isA<ValidationFailure>());
    }
    expect(remote.events, isEmpty);
  });

  test(
    'no file on this phone and none on the account is photosMissing',
    () async {
      final a = await addPhoto(1);
      await files.delete(a);
      final result = await share()(entry: await theEntry(1), photoIds: [a]);
      expect(
        (result as Failed).failure,
        isA<CheckinFailure>().having(
          (f) => f.problem,
          'problem',
          CheckinProblem.photosMissing,
        ),
      );
    },
  );

  test('a file the account already has needs no local file', () async {
    final a = await addPhoto(1);
    ok(await repo.markPhotoSynced(a, uploaded: true));
    await files.delete(a);
    expect(
      await share()(entry: await theEntry(1), photoIds: [a]),
      isA<Success<void>>(),
    );
    expect(remote.events.any((e) => e.startsWith('upload')), isFalse);
  });

  test('the account failing stops the run and passes the failure on', () async {
    final a = await addPhoto(1);
    remote.failEntries = const Failed(NetworkFailure());
    var result = await share()(entry: await theEntry(1), photoIds: [a]);
    expect((result as Failed).failure, isA<NetworkFailure>());
    expect(remote.events, ['entries:${uuid(1)}'], reason: 'no rows after it');

    remote
      ..events.clear()
      ..failEntries = null
      ..failRows = const Failed(NetworkFailure());
    result = await share()(entry: await theEntry(1), photoIds: [a]);
    expect((result as Failed).failure, isA<NetworkFailure>());
    expect(remote.events.any((e) => e.startsWith('upload')), isFalse);

    remote
      ..failRows = null
      ..failUpload = const Failed(TimeoutFailure());
    result = await share()(entry: await theEntry(1), photoIds: [a]);
    expect((result as Failed).failure, isA<TimeoutFailure>());
  });

  test('an entry the account refuses is a validation failure', () async {
    remote.refuseEntries = true;
    final result = await share()(entry: await theEntry(1), photoIds: const []);
    expect((result as Failed).failure, isA<ValidationFailure>());
  });
}
