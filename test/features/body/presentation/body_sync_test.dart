import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/backup/data/in_memory_backup.dart';
import 'package:gym_tracker/features/backup/presentation/backup_sync.dart';
import 'package:gym_tracker/features/body/data/prefs_body_consent_store.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_photo.dart';
import 'package:gym_tracker/features/body/domain/entities/body_share.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';
import 'package:gym_tracker/features/body/domain/usecases/set_body_share.dart';
import 'package:gym_tracker/features/body/domain/usecases/sync_body.dart';
import 'package:gym_tracker/features/body/presentation/body_providers.dart';
import 'package:gym_tracker/features/body/presentation/body_sync.dart';
import 'package:gym_tracker/features/gym/domain/entities/account_session.dart';
import 'package:gym_tracker/features/gym/domain/entities/gym_signal.dart';
import 'package:gym_tracker/features/gym/presentation/gym_providers.dart';

import '../../../helpers/memory_body.dart';
import '../helpers.dart';

class FakeBodyRemote implements BodyRemote {
  Result<List<BodyShare>> shares = const Success([]);
  Failure? saveFailure;
  Failure? pullFailure;
  Map<String, String> refuse = {};
  List<List<RemoteBodyRow>> pages = [];
  final saved = <List<BodyEntry>>[];
  final pulls = <int>[];
  Exception? throwOn;

  @override
  Future<Result<BodySaved>> saveEntries(List<BodyEntry> entries) async {
    if (throwOn != null) throw throwOn!;
    saved.add(entries);
    if (saveFailure case final f?) return Failed(f.failure);
    return Success(
      BodySaved(
        stored: {
          for (final e in entries)
            if (!e.deleted && !refuse.containsKey(e.id)) e.id,
        },
        deleted: {
          for (final e in entries)
            if (e.deleted) e.id,
        },
        refused: refuse,
      ),
    );
  }

  @override
  Future<Result<BodyPage>> pull(int afterSeq, {int limit = 200}) async {
    pulls.add(afterSeq);
    if (pullFailure case final f?) return Failed(f.failure);
    final rows = pages.isEmpty ? <RemoteBodyRow>[] : pages.removeAt(0);
    return Success(
      BodyPage(
        rows: rows,
        lastSeq: rows.isEmpty ? afterSeq : rows.last.seq,
        received: rows.length,
      ),
    );
  }

  @override
  Future<Result<List<BodyShare>>> myShares() async => shares;

  @override
  Future<Result<void>> setShare(
    String membershipId, {
    required bool on,
    required bool photos,
  }) async => const Success(null);

  @override
  Future<Result<void>> deleteAll() async => const Success(null);

  @override
  Future<Result<BodySaved>> savePhotoRows(List<BodyPhotoItem> items) async =>
      const Success(BodySaved());

  @override
  Future<Result<void>> uploadPhoto(String id, Uint8List bytes) async =>
      const Success(null);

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

class Failure {
  const new(this.failure);
  final AppFailure failure;
}

class FakeRepo implements BodyRepository {
  final applied = <RemoteBodyRow>[];

  @override
  Stream<void> get changes => const Stream.empty();

  @override
  Future<Result<int>> applyRemote(List<RemoteBodyRow> rows) async {
    applied.addAll(rows);
    return Success(rows.length);
  }

  @override
  Future<Result<void>> clear() async => const Success(null);

  @override
  Future<Result<int>> countLive() async => const Success(0);

  @override
  Future<Result<BodyEntry?>> get(String id) async => const Success(null);

  @override
  Future<Result<List<BodyEntry>>> list() async => const Success([]);

  @override
  Future<Result<void>> markDeleted(String id) async => const Success(null);

  @override
  Future<Result<void>> upsert(BodyEntry entry) async => const Success(null);

  @override
  Future<Result<void>> addPhoto(BodyPhoto photo) async => const Success(null);

  @override
  Future<Result<List<BodyPhoto>>> photosOf(String entryId) async =>
      const Success([]);

  @override
  Future<Result<List<BodyPhoto>>> allPhotos() async => const Success([]);

  @override
  Future<Result<int>> countLivePhotos() async => const Success(0);

  @override
  Future<Result<void>> markPhotoDeleted(String id) async => const Success(null);

  @override
  Future<Result<List<BodyPhoto>>> photosToSync() async => const Success([]);

  @override
  Future<Result<void>> markPhotoSynced(
    String id, {
    bool uploaded = false,
    bool deleted = false,
    int? seq,
  }) async => const Success(null);

  @override
  Future<Result<int>> applyRemotePhotos(List<RemoteBodyPhotoRow> rows) async =>
      const Success(0);

  @override
  Future<Result<void>> markPhotoLocal(String id) async => const Success(null);

  @override
  Future<Result<void>> detachFromAccount({required bool photosOnly}) async =>
      const Success(null);
}

class FakeQueue implements BodyQueue {
  @override
  Future<int> photoPullCursor() async => 0;

  @override
  Future<void> setPhotoPullCursor(int? value) async {}

  @override
  Future<Set<String>> photoProblems() async => const {};

  @override
  Future<void> markPhotoProblem(String id) async {}

  @override
  Future<Set<String>> fileDeleteRetries() async => const {};

  @override
  Future<void> addFileDeleteRetry(String id) async {}

  @override
  Future<void> clearFileDeleteRetry(String id) async {}

  final waiting = <BodyEntry>[];
  final synced = <String>[];
  final problems = <String, String>{};
  int cursor = 0;
  List<BodyShare> shares = [];

  @override
  Future<void> clearConsentProblems() async {}

  @override
  Future<void> detachFromAccount({required bool photosOnly}) async {}

  @override
  Future<List<BodyEntry>> pending(
    int limit, {
    bool deletesOnly = false,
  }) async => [
    for (final e in waiting)
      if (!synced.contains(e.id) && !problems.containsKey(e.id)) e,
  ].take(limit).toList();

  @override
  Future<void> markSynced(String id, DateTime updatedAt) async =>
      synced.add(id);

  @override
  Future<void> markProblem(String id, String reason) async =>
      problems[id] = reason;

  @override
  Future<int> pendingCount() async => (await pending(1 << 20)).length;

  @override
  Future<void> resetAll() async {
    synced.clear();
    problems.clear();
    cursor = 0;
  }

  @override
  Future<int> pullCursor() async => cursor;

  @override
  Future<void> setPullCursor(int? value) async => cursor = value ?? 0;

  @override
  Future<List<BodyShare>> cachedShares() async => shares;

  @override
  Future<void> setCachedShares(List<BodyShare> value) async => shares = value;
}

class _SignedIn extends AccountSessionNotifier {
  @override
  AccountSession build() =>
      const AccountSession(isSignedIn: true, email: 'a@b.c');
}

void main() {
  late FakeBodyRemote remote;
  late FakeRepo repo;
  late FakeQueue queue;
  var backupOn = false;

  SyncBody sync() => SyncBody(
    remote: remote,
    repo: repo,
    queue: queue,
    backupOn: () => backupOn,
    consent: MemoryBodyConsentRemote(),
    consentStore: InMemoryBodyConsentStore(),
  );

  setUp(() {
    remote = FakeBodyRemote();
    repo = FakeRepo();
    queue = FakeQueue();
    backupOn = false;
  });

  group('SyncBody', () {
    test('no person: local only, nothing sent or pulled', () async {
      remote.shares = const Failed(UnauthorizedFailure());
      queue.waiting.add(entry(1));
      backupOn = true;
      expect(await sync()(), BodySyncOutcome.localOnly);
      expect(remote.saved, isEmpty);
      expect(remote.pulls, isEmpty);
    });

    test('backup off and no share: nothing sent, the pull runs', () async {
      queue.waiting.add(entry(1));
      expect(await sync()(), BodySyncOutcome.done);
      expect(remote.saved, isEmpty);
      expect(remote.pulls, [0]);
    });

    test('backup on: sends, marks synced', () async {
      backupOn = true;
      queue.waiting.addAll([entry(1), entry(2)]);
      expect(await sync()(), BodySyncOutcome.done);
      expect(queue.synced, [uuid(1), uuid(2)]);
      expect(remote.saved, hasLength(1));
    });

    test('a share on: sends even with backup off; shares are cached', () async {
      const share = BodyShare(membershipId: 'm1', photos: false);
      remote.shares = const Success([share]);
      queue.waiting.add(entry(1));
      expect(await sync()(), BodySyncOutcome.done);
      expect(queue.synced, [uuid(1)]);
      expect(queue.shares, [share]);
    });

    test('uploads in chunks of 100', () async {
      backupOn = true;
      queue.waiting.addAll([for (var i = 1; i <= 250; i++) entry(i)]);
      await sync()();
      expect([for (final c in remote.saved) c.length], [100, 100, 50]);
      expect(queue.synced, hasLength(250));
    });

    test('a refused entry becomes a problem and is not resent', () async {
      backupOn = true;
      remote.refuse = {uuid(1): 'invalid_body_entry'};
      queue.waiting.addAll([entry(1), entry(2)]);
      expect(await sync()(), BodySyncOutcome.done);
      expect(queue.problems, {uuid(1): 'invalid_body_entry'});
      expect(queue.synced, [uuid(2)]);
      expect(remote.saved, hasLength(1), reason: 'not sent again');
    });

    test('a confirmed delete is marked synced', () async {
      backupOn = true;
      queue.waiting.add(
        BodyEntry(
          id: uuid(1),
          measuredAt: DateTime.utc(2026),
          values: const {},
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
          deleted: true,
        ),
      );
      await sync()();
      expect(queue.synced, [uuid(1)]);
    });

    test('a network failure stops the run (retry), nothing is lost', () async {
      backupOn = true;
      queue.waiting.add(entry(1));
      remote.saveFailure = const Failure(NetworkFailure());
      expect(await sync()(), BodySyncOutcome.retry);
      expect(queue.synced, isEmpty);
      expect(remote.pulls, isEmpty, reason: 'the pull waits for the upload');
    });

    test(
      'an answer that settles nothing ends the run instead of looping',
      () async {
        backupOn = true;
        queue.waiting.add(entry(1));
        remote.saveFailure = null;
        final silent = _SilentRemote(remote);
        final out = await SyncBody(
          remote: silent,
          repo: repo,
          queue: queue,
          backupOn: () => true,
          consent: MemoryBodyConsentRemote(),
          consentStore: InMemoryBodyConsentStore(),
        )();
        expect(out, BodySyncOutcome.failed);
      },
    );

    test('pull: pages after the cursor, the cursor advances', () async {
      queue.cursor = 10;
      List<RemoteBodyRow> page(int from, int n) => [
        for (var i = 0; i < n; i++)
          RemoteBodyRow(id: uuid(from + i), seq: from + i),
      ];
      remote.pages = [page(11, 200), page(211, 5)];
      expect(await sync()(), BodySyncOutcome.done);
      expect(remote.pulls, [10, 210]);
      expect(queue.cursor, 215);
      expect(repo.applied, hasLength(205));
    });

    test(
      'a pull failure keeps the cursor of the pages already taken',
      () async {
        remote.pages = [
          [for (var i = 1; i <= 200; i++) RemoteBodyRow(id: uuid(i), seq: i)],
        ];
        // Second call fails.
        final flaky = _FailSecondPull(remote);
        final out = await SyncBody(
          remote: flaky,
          repo: repo,
          queue: queue,
          backupOn: () => false,
          consent: MemoryBodyConsentRemote(),
          consentStore: InMemoryBodyConsentStore(),
        )();
        expect(out, BodySyncOutcome.retry);
        expect(queue.cursor, 200);
      },
    );

    test('a non-network failure is failed, not retry', () async {
      remote.pullFailure = const Failure(ValidationFailure());
      expect(await sync()(), BodySyncOutcome.failed);
    });
  });

  group('BodySync', () {
    ProviderContainer app({BodyRemote? server}) {
      final c = ProviderContainer(
        overrides: [
          bodyRemoteProvider.overrideWithValue(server ?? remote),
          bodyConsentRemoteProvider.overrideWithValue(
            MemoryBodyConsentRemote(),
          ),
          bodyRepositoryProvider.overrideWithValue(repo),
          bodyQueueProvider.overrideWithValue(queue),
          backupSettingsProvider.overrideWithValue(InMemoryBackupSettings()),
          accountSessionProvider.overrideWith(_SignedIn.new),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    test('runs, and never throws when the remote does', () async {
      final c = app();
      queue.waiting.add(entry(1));
      remote
        ..shares = const Success([BodyShare(membershipId: 'm', photos: false)])
        ..throwOn = Exception('boom 81.5');
      await c.read(bodySyncProvider).run();
      remote.throwOn = null;
      await c.read(bodySyncProvider).run();
      expect(queue.synced, [uuid(1)]);
    });

    test(
      'backup run also runs the body sync, and never breaks on it',
      () async {
        final c = app();
        remote.pages = [
          [RemoteBodyRow(id: uuid(1), seq: 1)],
        ];
        await c.read(backupSyncProvider).run();
        expect(remote.pulls, [0]);
        final broken = app(server: _Throwing());
        await broken.read(backupSyncProvider).run();
      },
    );

    test('nudge waits and makes one run', () async {
      final c = app();
      c.read(bodySyncProvider)
        ..nudge()
        ..nudge();
      expect(remote.pulls, isEmpty);
      await Future<void>.delayed(
        BodySync.nudgeDelay + const Duration(milliseconds: 300),
      );
      expect(remote.pulls, hasLength(1));
    });
  });

  test('SetBodyShare keeps the shares read back; erase clears them', () async {
    remote.shares = const Success([BodyShare(membershipId: 'm', photos: true)]);
    ok(
      await SetBodyShare(remote, queue, MemoryBodyConsentRemote())(
        'm',
        on: true,
        photos: true,
      ),
    );
    expect(queue.shares, hasLength(1));
    queue.cursor = 9;
    await EraseBodyOnPhone(repo, queue)();
    expect(queue.shares, isEmpty);
    expect(queue.cursor, 0);
  });

  test('GymSignal parses body', () {
    expect(GymSignal.fromKind('body'), GymSignal.body);
    expect(GymSignal.fromKind('bodyx'), isNull);
    expect(GymSignal.fromKind(5), isNull);
  });
}

class _Throwing extends FakeBodyRemote {
  @override
  Future<Result<List<BodyShare>>> myShares() async => throw StateError('x');
}

class _SilentRemote extends FakeBodyRemote {
  new(this.inner);
  final FakeBodyRemote inner;

  @override
  Future<Result<BodySaved>> saveEntries(List<BodyEntry> entries) async =>
      const Success(BodySaved());
}

class _FailSecondPull extends FakeBodyRemote {
  new(this.inner);
  final FakeBodyRemote inner;
  int calls = 0;

  @override
  Future<Result<BodyPage>> pull(int afterSeq, {int limit = 200}) async {
    calls++;
    if (calls == 1) return await inner.pull(afterSeq, limit: limit);
    return const Failed(NetworkFailure());
  }
}
