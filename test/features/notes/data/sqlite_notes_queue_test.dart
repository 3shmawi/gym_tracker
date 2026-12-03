import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/notes/data/sqlite_notes_queue.dart';
import 'package:gym_tracker/features/notes/data/sqlite_notes_repository.dart';
import 'package:gym_tracker/features/notes/domain/entities/note.dart';
import 'package:gym_tracker/features/notes/domain/usecases/write_note.dart';
import 'package:gym_tracker/features/workout/data/local/workout_database.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

T ok<T>(Result<T> r) => switch (r) {
  Success(:final value) => value,
  Failed(:final failure) => fail('expected success, got $failure'),
};

void main() {
  sqfliteFfiInit();
  late WorkoutDatabase db;
  late SqliteNotesRepository repo;
  late SqliteNotesQueue queue;
  late WriteNote write;
  late DateTime clock;
  var ids = 0;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = await WorkoutDatabase.open(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
      prefs: await SharedPreferences.getInstance(),
    );
    repo = SqliteNotesRepository(db.database);
    queue = SqliteNotesQueue(db.database);
    clock = DateTime.utc(2026, 12, 3, 18);
    ids = 0;
    write = WriteNote(
      repo,
      now: () => clock = clock.add(const Duration(minutes: 1)),
      newId: () => 'n${ids++}',
    );
  });
  tearDown(() => db.close());

  test('new notes wait, oldest change first', () async {
    final a = ok(await write.add('a'));
    final b = ok(await write.add('b'));
    final waiting = await queue.pending(10);
    expect([for (final u in waiting) u.id], [a.id, b.id]);
    expect(waiting.first.note, a);
    expect(await queue.pendingCount(), 2);
  });

  test('synced at the version sent: no longer waiting', () async {
    final a = ok(await write.add('a'));
    await queue.markSynced(a.id, a.updatedAt);
    expect(await queue.pending(10), isEmpty);
    expect(ok(await repo.load()), [a], reason: 'the note stays on the phone');
  });

  test('an edit made while it was sending stays queued', () async {
    final a = ok(await write.add('a'));
    final sent = (await queue.pending(10)).single;
    ok(await write.edit(a, 'a, edited', exerciseId: null));
    await queue.markSynced(sent.id, sent.updatedAt);
    final again = await queue.pending(10);
    expect(again.single.note!.body, 'a, edited');
  });

  test(
    'a backed-up note deleted on the phone waits as a delete, then goes',
    () async {
      final a = ok(await write.add('my knee hurt'));
      await queue.markSynced(a.id, a.updatedAt);
      ok(await write.delete(a));
      final del = (await queue.pending(10)).single;
      expect(del.deleted, isTrue);
      expect(del.note, isNull);
      await queue.markSynced(del.id, del.updatedAt);
      expect(await db.database.query('notes'), isEmpty);
    },
  );

  test('a refused note is kept, not sent again, counted', () async {
    final a = ok(await write.add('a'));
    await queue.markProblem(a.id, 'invalid_note');
    expect(await queue.pending(10), isEmpty);
    expect(await queue.problemCount(), 1);
    expect(ok(await repo.load()), [a]);
    // An edit gives it another chance.
    ok(await write.edit(a, 'a2', exerciseId: null));
    expect(await queue.pendingCount(), 1);
    expect(await queue.problemCount(), 0);
  });

  test(
    'erasing the backup: everything waits again, deletes are dropped',
    () async {
      final a = ok(await write.add('a'));
      final b = ok(await write.add('b'));
      await queue.markSynced(a.id, a.updatedAt);
      await queue.markSynced(b.id, b.updatedAt);
      ok(await write.delete(b));
      await queue.resetAll();
      final waiting = await queue.pending(10);
      expect([for (final u in waiting) u.id], [a.id]);
      expect(waiting.single.deleted, isFalse);
    },
  );

  test('restored notes are added once, already backed up', () async {
    final mine = ok(await write.add('on this phone'));
    final from = Note(
      id: 'remote-1',
      body: 'from the account',
      exerciseId: 'squat',
      createdAt: DateTime.utc(2026, 11),
      updatedAt: DateTime.utc(2026, 11),
    );
    expect(await queue.addBackedUp([from, mine]), 1);
    expect(await queue.addBackedUp([from]), 0);
    expect(ok(await repo.load()).map((n) => n.id), [from.id, mine.id]);
    expect(await queue.pendingCount(), 1, reason: "only this phone's");
  });
}
