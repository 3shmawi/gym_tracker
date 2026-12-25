import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/core/storage/private_database.dart';
import 'package:gym_tracker/features/body/data/sqlite_body_queue.dart';
import 'package:gym_tracker/features/body/data/sqlite_body_repository.dart';
import 'package:gym_tracker/features/body/domain/entities/body_entry.dart';
import 'package:gym_tracker/features/body/domain/entities/body_metric.dart';
import 'package:gym_tracker/features/body/domain/entities/body_share.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';
import 'package:gym_tracker/features/body/domain/usecases/body_entry_usecases.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../helpers.dart';

void main() {
  sqfliteFfiInit();
  late PrivateDatabase db;
  late SqliteBodyRepository repo;
  late SqliteBodyQueue queue;
  late SharedPreferences prefs;
  late DateTime clock;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    db = await PrivateDatabase.open(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    clock = DateTime.utc(2026, 12, 18, 10);
    DateTime now() => clock = clock.add(const Duration(minutes: 1));
    repo = SqliteBodyRepository(db.database, now: now);
    queue = SqliteBodyQueue(db.database, prefs, now: now);
  });
  tearDown(() => db.close());

  Future<Map<String, Object?>?> row(String id) async {
    final rows = await db.database.query(
      'body_entries',
      where: 'id = ?',
      whereArgs: [id],
    );
    return rows.isEmpty ? null : rows.first;
  }

  group('repository', () {
    test('stores every metric and reads it back, newest first', () async {
      final all = entry(
        1,
        values: {
          for (final m in BodyMetric.values)
            m: m.integer ? m.min.toDouble() : m.min + 0.5,
        },
        note: 'after lunch',
      );
      ok(await repo.upsert(all));
      ok(await repo.upsert(entry(2)));
      final list = ok(await repo.list());
      expect([for (final e in list) e.id], [uuid(2), uuid(1)]);
      expect(list.last, all);
    });

    test('an edit keeps the row and queues it again', () async {
      final e = entry(1);
      ok(await repo.upsert(e));
      await queue.markSynced(e.id, e.updatedAt);
      expect(await queue.pending(10), isEmpty);
      final edited = e.copyWith(
        values: {BodyMetric.weight: 80},
        updatedAt: e.updatedAt.add(const Duration(minutes: 1)),
      );
      ok(await repo.upsert(edited));
      expect(ok(await repo.get(e.id)), edited);
      expect(await queue.pending(10), [edited]);
      expect((await row(e.id))!['server_seq'], 0, reason: 'still on account');
    });

    test('deleting a never-sent entry removes the row', () async {
      ok(await repo.upsert(entry(1)));
      ok(await repo.markDeleted(uuid(1)));
      expect(await row(uuid(1)), isNull);
    });

    test('deleting a synced entry leaves a tombstone without data', () async {
      final e = entry(1, note: 'private');
      ok(await repo.upsert(e));
      await queue.markSynced(e.id, e.updatedAt);
      ok(await repo.markDeleted(e.id));
      final r = (await row(e.id))!;
      expect(r['deleted'], 1);
      expect(r['weight_kg'], isNull);
      expect(r['note'], isNull);
      expect(r['synced_at'], isNull);
      expect(ok(await repo.list()), isEmpty);
      expect(ok(await repo.countLive()), 0);
      final pending = await queue.pending(10);
      expect(pending.single.deleted, isTrue);
      await queue.markSynced(pending.single.id, pending.single.updatedAt);
      expect(await row(e.id), isNull, reason: 'confirmed delete removes it');
    });

    test(
      'a synced-then-edited entry (synced_at null) still tombstones',
      () async {
        final e = entry(1);
        ok(await repo.upsert(e));
        await queue.markSynced(e.id, e.updatedAt);
        ok(await repo.upsert(e.copyWith(updatedAt: clock)));
        ok(await repo.markDeleted(e.id));
        expect((await row(e.id))!['deleted'], 1);
      },
    );

    test('changes fire after writes', () async {
      var n = 0;
      final sub = repo.changes.listen((_) => n++);
      ok(await repo.upsert(entry(1)));
      ok(await repo.markDeleted(uuid(1)));
      await Future<void>.delayed(Duration.zero);
      expect(n, 2);
      await sub.cancel();
    });

    test('an unreadable row is set aside', () async {
      await db.database.insert('body_entries', {
        'id': uuid(5),
        'measured_at': 1,
        'source': 'martian',
        'kind': 'manual',
        'weight_kg': 80.0,
        'created_at': 1,
        'updated_at': 1,
      });
      expect(ok(await repo.list()), isEmpty);
      expect(await row(uuid(5)), isNull);
      expect(await db.database.query('quarantine'), hasLength(1));
    });

    test('clear removes entries', () async {
      ok(await repo.upsert(entry(1)));
      ok(await repo.clear());
      expect(ok(await repo.countLive()), 0);
    });

    test('a database error carries no values', () async {
      await db.database.execute(
        'CREATE TRIGGER boom BEFORE UPDATE ON body_entries '
        "BEGIN SELECT RAISE(ABORT, 'weight 81.5 secret'); END",
      );
      final e = entry(1, note: 'secret');
      ok(await repo.upsert(e));
      final result = await repo.upsert(e.copyWith(updatedAt: clock));
      final failure = (result as Failed<void>).failure;
      expect(failure.cause, isA<BodyStoreError>());
      expect('${failure.cause}', isNot(contains('81.5')));
      expect('${failure.cause}', isNot(contains('secret')));
      await expectLater(
        queue.markProblem(e.id, 'x'),
        throwsA(
          isA<BodyStoreError>().having(
            (e) => e.toString(),
            'text',
            isNot(contains('81.5')),
          ),
        ),
      );
    });
  });

  group('applyRemote merge rules', () {
    RemoteBodyRow remote(BodyEntry e, int seq) =>
        RemoteBodyRow(id: e.id, seq: seq, entry: e);

    test('a new server row is stored as synced with its position', () async {
      final gym = entry(1, source: BodySource.gym, weight: 90);
      expect(ok(await repo.applyRemote([remote(gym, 7)])), 1);
      final r = (await row(gym.id))!;
      expect(r['server_seq'], 7);
      expect(r['synced_at'], isNotNull);
      expect(await queue.pending(10), isEmpty);
      expect(ok(await repo.get(gym.id)), gym);
    });

    test('a gym row replaces the local one', () async {
      final old = entry(1, source: BodySource.gym, weight: 90);
      await repo.applyRemote([remote(old, 1)]);
      final newer = entry(
        1,
        source: BodySource.gym,
        weight: 88,
        updatedAt: old.updatedAt.add(const Duration(days: 1)),
      );
      await repo.applyRemote([remote(newer, 2)]);
      expect(ok(await repo.get(old.id))!.values[BodyMetric.weight], 88);
    });

    test('an unsent local self edit is kept', () async {
      final e = entry(1, weight: 81);
      ok(await repo.upsert(e));
      await queue.markSynced(e.id, e.updatedAt);
      final edit = e.copyWith(
        values: {BodyMetric.weight: 79},
        updatedAt: e.updatedAt.add(const Duration(hours: 1)),
      );
      ok(await repo.upsert(edit));
      final server = entry(1, weight: 81);
      expect(ok(await repo.applyRemote([remote(server, 5)])), 0);
      expect(ok(await repo.get(e.id))!.values[BodyMetric.weight], 79);
      expect(await queue.pending(10), [edit]);
    });

    test('a synced self row is replaced by the server row', () async {
      final e = entry(1, weight: 81);
      ok(await repo.upsert(e));
      await queue.markSynced(e.id, e.updatedAt);
      await repo.applyRemote([remote(entry(1, weight: 80.123), 5)]);
      expect(ok(await repo.get(e.id))!.values[BodyMetric.weight], 80.123);
    });

    test('a server delete removes a synced row', () async {
      final e = entry(1);
      ok(await repo.upsert(e));
      await queue.markSynced(e.id, e.updatedAt);
      expect(ok(await repo.applyRemote([RemoteBodyRow(id: e.id, seq: 9)])), 1);
      expect(await row(e.id), isNull);
    });

    test('a server delete does not remove an unsent local edit', () async {
      final e = entry(1);
      ok(await repo.upsert(e));
      await repo.applyRemote([RemoteBodyRow(id: e.id, seq: 9)]);
      expect(await row(e.id), isNotNull);
    });

    test('a local pending delete beats a coach edit (delete wins)', () async {
      final gym = entry(1, source: BodySource.gym, weight: 90);
      await repo.applyRemote([remote(gym, 1)]);
      ok(await repo.markDeleted(gym.id));
      await repo.applyRemote([
        remote(entry(1, source: BodySource.gym, weight: 91), 2),
      ]);
      expect((await row(gym.id))!['deleted'], 1);
      expect((await queue.pending(10)).single.deleted, isTrue);
    });

    test('a server delete of an unknown row does nothing', () async {
      expect(
        ok(await repo.applyRemote([RemoteBodyRow(id: uuid(3), seq: 1)])),
        0,
      );
    });
  });

  group('queue', () {
    test('oldest change first; gym entries are never sent', () async {
      final a = entry(1, updatedAt: DateTime.utc(2026, 12, 2));
      final b = entry(2, updatedAt: DateTime.utc(2026, 12));
      ok(await repo.upsert(a));
      ok(await repo.upsert(b));
      await db.database.insert('body_entries', {
        'id': uuid(3),
        'measured_at': 1,
        'source': 'gym',
        'kind': 'manual',
        'weight_kg': 70.0,
        'created_at': 1,
        'updated_at': 1,
      });
      expect([for (final e in await queue.pending(10)) e.id], [b.id, a.id]);
      expect(await queue.pendingCount(), 2);
      expect(await queue.pending(1), hasLength(1));
    });

    test('an edit made while sending stays queued', () async {
      final e = entry(1);
      ok(await repo.upsert(e));
      final edit = e.copyWith(
        values: {BodyMetric.weight: 80},
        updatedAt: e.updatedAt.add(const Duration(hours: 1)),
      );
      ok(await repo.upsert(edit));
      await queue.markSynced(e.id, e.updatedAt);
      expect(await queue.pending(10), [edit]);
    });

    test('a refused entry is set aside until edited', () async {
      final e = entry(1);
      ok(await repo.upsert(e));
      await queue.markProblem(e.id, 'invalid_body_entry');
      expect(await queue.pending(10), isEmpty);
      ok(await repo.upsert(e.copyWith(updatedAt: clock)));
      expect(await queue.pending(10), hasLength(1));
    });

    test(
      'resetAll: everything waits again, tombstones and gym rows go',
      () async {
        final a = entry(1);
        final b = entry(2);
        ok(await repo.upsert(a));
        ok(await repo.upsert(b));
        await queue.markSynced(a.id, a.updatedAt);
        await queue.markSynced(b.id, b.updatedAt);
        ok(await repo.markDeleted(b.id));
        await repo.applyRemote([
          RemoteBodyRow(
            id: uuid(3),
            seq: 3,
            entry: entry(3, source: BodySource.gym),
          ),
        ]);
        await queue.setPullCursor(3);
        await queue.resetAll();
        expect([for (final e in await queue.pending(10)) e.id], [a.id]);
        expect(await row(b.id), isNull);
        expect(await row(uuid(3)), isNull);
        expect(await queue.pullCursor(), 0);
        expect((await row(a.id))!['server_seq'], isNull);
      },
    );

    test(
      'cursors live in the database, cached shares in the preferences',
      () async {
        expect(await queue.pullCursor(), 0);
        await queue.setPullCursor(42);
        expect(await db.getMeta('body.pull_cursor'), '42');
        expect(prefs.containsKey('body.pull_cursor'), isFalse);
        expect(await queue.pullCursor(), 42);
        await queue.setPullCursor(null);
        expect(await queue.pullCursor(), 0);
        await queue.setPhotoPullCursor(9);
        expect(await db.getMeta('body.photo_pull_cursor'), '9');
        expect(await queue.photoPullCursor(), 9);
        await db.setMeta('body.pull_cursor', 'not a number');
        expect(await queue.pullCursor(), 0);
        const s = BodyShare(membershipId: 'm1', photos: true);
        await queue.setCachedShares([s]);
        expect(await queue.cachedShares(), [s]);
        await queue.setCachedShares(const []);
        expect(await queue.cachedShares(), isEmpty);
        await prefs.setString('body.shares', 'not json');
        expect(await queue.cachedShares(), isEmpty);
      },
    );
  });

  group('use cases on a real database', () {
    late AddBodyEntry add;
    late EditBodyEntry edit;
    late DeleteBodyEntry delete;
    var ids = 0;

    setUp(() {
      ids = 0;
      DateTime now() => DateTime.utc(2026, 12, 18, 12);
      add = AddBodyEntry(repo, now: now, newId: () => uuid(100 + ids++));
      edit = EditBodyEntry(repo, now: now);
      delete = DeleteBodyEntry(repo);
    });

    test('add, edit, delete', () async {
      final e = ok(
        await add(
          values: {BodyMetric.weight: 81.5},
          measuredAt: DateTime.utc(2026, 12, 18, 7),
          note: '  morning ',
        ),
      );
      expect(e.note, 'morning');
      final edited = ok(
        await edit(
          e.id,
          values: {BodyMetric.weight: 80},
          measuredAt: e.measuredAt,
        ),
      );
      expect(edited.updatedAt.isAfter(e.updatedAt), isTrue);
      expect(edited.note, isNull);
      ok(await delete(e.id));
      expect(ok(await repo.list()), isEmpty);
    });

    test('invalid data is refused without writing', () async {
      final r = await add(
        values: {BodyMetric.weight: 5},
        measuredAt: DateTime.utc(2026, 12, 18),
      );
      expect((r as Failed).failure, isA<ValidationFailure>());
      expect(ok(await repo.countLive()), 0);
    });

    test('a gym entry cannot be edited but can be deleted', () async {
      final gym = entry(1, source: BodySource.gym);
      await repo.applyRemote([RemoteBodyRow(id: gym.id, seq: 1, entry: gym)]);
      final r = await edit(
        gym.id,
        values: {BodyMetric.weight: 70},
        measuredAt: gym.measuredAt,
      );
      expect((r as Failed).failure, isA<BodyGymEntryFailure>());
      ok(await delete(gym.id));
      expect(ok(await repo.list()), isEmpty);
    });

    test('editing a missing entry is not found', () async {
      final r = await edit(
        uuid(77),
        values: {BodyMetric.weight: 70},
        measuredAt: DateTime.utc(2026, 12),
      );
      expect((r as Failed).failure, isA<NotFoundFailure>());
    });

    test('the cap of 5,000 live entries', () async {
      final batch = db.database.batch();
      for (var i = 0; i < 5000; i++) {
        batch.insert('body_entries', {
          'id': 'e$i',
          'measured_at': 1,
          'source': 'self',
          'kind': 'manual',
          'weight_kg': 80.0,
          'created_at': 1,
          'updated_at': 1,
        });
      }
      await batch.commit(noResult: true);
      final r = await add(
        values: {BodyMetric.weight: 81},
        measuredAt: DateTime.utc(2026, 12, 18),
      );
      expect((r as Failed).failure, isA<BodyLimitFailure>());
    });
  });
}
