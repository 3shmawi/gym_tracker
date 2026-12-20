import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/features/gym/data/in_memory_coach_message_store.dart';
import 'package:gym_tracker/features/gym/data/sqlite_coach_message_store.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_message.dart';
import 'package:gym_tracker/features/gym/domain/repositories/coach_messages_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../../helpers/message_fakes.dart';

OutboxMessage outboxItem(
  String id, {
  String membership = 'm1',
  int minute = 0,
}) => OutboxMessage(
  clientId: id,
  membershipId: membership,
  body: 'text $id',
  createdAt: DateTime.utc(2026, 12, 20, 12, minute),
);

/// The same promises from the SQLite store and the in-memory one.
void main() {
  sqfliteFfiInit();

  late Database db;

  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        singleInstance: false,
        onCreate: (db, _) => SqliteCoachMessageStore.createTables(db),
        version: 1,
      ),
    );
  });
  tearDown(() => db.close());

  final stores = <String, CoachMessageStore Function()>{
    'sqlite': () => SqliteCoachMessageStore(db),
    'memory': InMemoryCoachMessageStore.new,
  };

  for (final entry in stores.entries) {
    group(entry.key, () {
      late CoachMessageStore store;
      setUp(() => store = entry.value());

      test('the cache keeps what it was given, newest first', () async {
        await store.replaceCache('m1', [
          message('b', body: 'second'),
          message('a', body: 'first', minutesAgo: 5, mine: true),
          message('gone', deleted: true, minutesAgo: 9),
        ]);
        final cached = await store.cached('m1');
        expect(cached.map((m) => m.id), ['b', 'a', 'gone']);
        expect(cached[0].body, 'second');
        expect(cached[0].fromCoach, isTrue);
        expect(cached[1].mine, isTrue);
        expect(cached[2].deleted, isTrue);
        expect(cached[2].body, isNull);
        expect(cached[0].createdAt, DateTime.utc(2026, 12, 20, 12));
        expect(cached[0].createdAt.isUtc, isTrue);
      });

      test('a new first page replaces the cache and keeps 50', () async {
        await store.replaceCache('m1', [message('old')]);
        await store.replaceCache('m1', [
          for (var i = 0; i < 60; i++) message('n$i', minutesAgo: i),
        ]);
        final cached = await store.cached('m1');
        expect(cached, hasLength(50));
        expect(cached.first.id, 'n0');
        expect(cached.last.id, 'n49');
        expect(cached.any((m) => m.id == 'old'), isFalse);
      });

      test('threads are kept apart', () async {
        await store.replaceCache('m1', [message('a')]);
        await store.replaceCache('m2', [message('b')]);
        expect((await store.cached('m1')).single.id, 'a');
        expect((await store.cached('m2')).single.id, 'b');
        expect(await store.cached('m3'), isEmpty);
      });

      test('the outbox is oldest first, of one thread when asked', () async {
        await store.enqueue(outboxItem('c2', minute: 2));
        await store.enqueue(outboxItem('c1', minute: 1, membership: 'm2'));
        await store.enqueue(outboxItem('c3', minute: 3));
        expect((await store.outbox()).map((m) => m.clientId), [
          'c1',
          'c2',
          'c3',
        ]);
        expect(
          (await store.outbox(membershipId: 'm1')).map((m) => m.clientId),
          ['c2', 'c3'],
        );
      });

      test('an outbox message keeps its text and time', () async {
        final item = outboxItem('c1', minute: 7);
        await store.enqueue(item);
        expect((await store.outbox()).single, item);
      });

      test('failed, pending again and removed', () async {
        await store.enqueue(outboxItem('c1'));
        await store.markFailed('c1', MessageProblem.muted);
        var m = (await store.outbox()).single;
        expect(m.failed, isTrue);
        expect(m.problem, MessageProblem.muted);
        await store.markPending('c1');
        m = (await store.outbox()).single;
        expect(m.failed, isFalse);
        expect(m.problem, isNull);
        await store.remove('c1');
        expect(await store.outbox(), isEmpty);
      });

      test('the same client id is one message', () async {
        await store.enqueue(outboxItem('c1'));
        await store.enqueue(outboxItem('c1'));
        expect(await store.outbox(), hasLength(1));
      });

      test('clearAll erases both, for everyone', () async {
        await store.replaceCache('m1', [message('a')]);
        await store.replaceCache('m2', [message('b')]);
        await store.enqueue(outboxItem('c1'));
        await store.enqueue(outboxItem('c2', membership: 'm2'));
        await store.clearAll();
        expect(await store.cached('m1'), isEmpty);
        expect(await store.cached('m2'), isEmpty);
        expect(await store.outbox(), isEmpty);
      });

      test('hostile text is stored as text', () async {
        const text = "'); DROP TABLE coach_message_outbox;--";
        await store.enqueue(
          OutboxMessage(
            clientId: 'c1',
            membershipId: 'm1',
            body: text,
            createdAt: DateTime.utc(2026),
          ),
        );
        expect((await store.outbox()).single.body, text);
      });
    });
  }

  test('sqlite: clearAll leaves no text in the tables', () async {
    final store = SqliteCoachMessageStore(db);
    await store.replaceCache('m1', [message('a', body: 'private words')]);
    await store.enqueue(outboxItem('c1'));
    await store.clearAll();
    expect(await db.query(SqliteCoachMessageStore.cacheTable), isEmpty);
    expect(await db.query(SqliteCoachMessageStore.outboxTable), isEmpty);
  });

  test('sqlite: createTables is safe to run again', () async {
    await SqliteCoachMessageStore.createTables(db);
    await SqliteCoachMessageStore.createTables(db);
    final store = SqliteCoachMessageStore(db);
    await store.enqueue(outboxItem('c1'));
    await SqliteCoachMessageStore.createTables(db);
    expect(await store.outbox(), hasLength(1));
  });

  test('an unknown problem word in the outbox is read as no problem', () async {
    await db.insert(SqliteCoachMessageStore.outboxTable, {
      'client_id': 'c1',
      'membership_id': 'm1',
      'body': 'x',
      'created_at': 1,
      'state': 'failed',
      'problem': 'from_the_future',
    });
    final m = (await SqliteCoachMessageStore(db).outbox()).single;
    expect(m.failed, isTrue);
    expect(m.problem, isNull);
  });
}
