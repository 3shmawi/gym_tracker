import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/backup/data/in_memory_backup.dart';
import 'package:gym_tracker/features/backup/domain/entities/backup_status.dart';
import 'package:gym_tracker/features/backup/domain/entities/restore.dart';
import 'package:gym_tracker/features/backup/domain/repositories/backup_repositories.dart';
import 'package:gym_tracker/features/backup/domain/usecases/restore_notes.dart';
import 'package:gym_tracker/features/backup/domain/usecases/run_backup.dart';
import 'package:gym_tracker/features/backup/domain/usecases/run_restore.dart';
import 'package:gym_tracker/features/notes/data/sqlite_notes_queue.dart';
import 'package:gym_tracker/features/notes/data/sqlite_notes_repository.dart';
import 'package:gym_tracker/features/notes/domain/entities/note.dart';
import 'package:gym_tracker/features/notes/domain/repositories/notes_queue.dart';
import 'package:gym_tracker/features/notes/domain/usecases/write_note.dart';
import 'package:gym_tracker/features/workout/data/local/workout_database.dart';
import 'package:gym_tracker/features/workout/data/repositories/local_workout_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../fakes.dart';

T ok<T>(Result<T> r) => switch (r) {
  Success(:final value) => value,
  Failed(:final failure) => fail('expected success, got $failure'),
};

/// One phone with its database, notes and backup settings, on [server].
class Phone {
  new _(this.server, this.db, this.workouts);

  static Future<Phone> make(FakeServer server) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final db = await WorkoutDatabase.open(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
      prefs: prefs,
    );
    return Phone._(server, db, LocalWorkoutRepository(prefs));
  }

  final FakeServer server;
  final WorkoutDatabase db;
  final LocalWorkoutRepository workouts;
  final settings = InMemoryBackupSettings(enabled: true);
  var _ids = 0;
  var _clock = DateTime.utc(2026, 12, 3, 18);

  SqliteNotesRepository get repo => SqliteNotesRepository(db.database);
  SqliteNotesQueue get queue => SqliteNotesQueue(db.database);
  WriteNote get write => WriteNote(
    repo,
    now: () => _clock = _clock.add(const Duration(minutes: 1)),
    newId: () =>
        '${(_ids++).toString().padLeft(8, '0')}-0000-4000-8000-000000000000',
  );

  Future<BackupStatus> backup() => RunBackup(
    remote: server.phone(),
    queue: FakeQueue(),
    settings: settings,
    workouts: workouts,
    notes: queue,
  )();

  RunRestore restore({int pageSize = 200}) => RunRestore(
    remote: server.phone(),
    sink: FakeSink(FakeQueue()),
    settings: settings,
    workouts: workouts,
    notes: queue,
    pageSize: pageSize,
  );
}

void main() {
  sqfliteFfiInit();

  group('backing notes up', () {
    test('new, edited and deleted notes reach the account', () async {
      final server = FakeServer();
      final p = await Phone.make(server);
      final a = ok(await p.write.add('Seat on 4', exerciseId: 'squat'));
      final b = ok(await p.write.add('Gym was full'));
      var status = await p.backup();
      expect(status.state, BackupState.upToDate);
      expect(server.notes.keys, {a.id, b.id});

      ok(await p.write.edit(a, 'Seat on 5', exerciseId: 'squat'));
      ok(await p.write.delete(b));
      status = await p.backup();
      expect(status.state, BackupState.upToDate);
      expect(server.notes.keys, {a.id});
      expect(server.notes[a.id]!.body, 'Seat on 5');
      // The delete's row is gone from the phone once the account agreed.
      expect(await p.db.database.query('notes'), hasLength(1));
      await p.db.close();
    });

    test('nothing waiting: no call', () async {
      final server = FakeServer();
      final p = await Phone.make(server);
      await p.backup();
      expect(server.noteCalls, 0);
      await p.db.close();
    });

    test('offline: notes wait and the status says so', () async {
      final server = FakeServer();
      final p = await Phone.make(server);
      ok(await p.write.add('a'));
      ok(await p.write.add('b'));
      server.failWith = const NetworkFailure();
      final status = await p.backup();
      expect(status.state, BackupState.waiting);
      expect(status.notesPending, 2);
      expect(status.pending, 0);
      server.failWith = null;
      expect((await p.backup()).state, BackupState.upToDate);
      expect(server.notes, hasLength(2));
      await p.db.close();
    });

    test(
      'a refused note stays on the phone, does not block the others',
      () async {
        final server = FakeServer();
        final p = await Phone.make(server);
        final bad = ok(await p.write.add('refused'));
        final good = ok(await p.write.add('fine'));
        server.refusedNotes.add(bad.id);
        final status = await p.backup();
        expect(status.state, BackupState.failed);
        expect(status.notesProblems, 1);
        expect(server.notes.keys, {good.id});
        expect(ok(await p.repo.load()), hasLength(2));
        // Not sent again on the next run.
        final calls = server.noteCalls;
        await p.backup();
        expect(server.noteCalls, calls);
        await p.db.close();
      },
    );

    test('backup off: nothing is sent', () async {
      final server = FakeServer();
      final p = await Phone.make(server);
      await p.settings.setEnabled(value: false);
      ok(await p.write.add('a'));
      expect((await p.backup()).state, BackupState.off);
      expect(server.noteCalls, 0);
      await p.db.close();
    });
  });

  group('restoring notes on a new phone', () {
    Future<FakeServer> accountWith(int count) async {
      final server = FakeServer();
      for (var i = 0; i < count; i++) {
        final at = DateTime.utc(2026, 11).add(Duration(hours: i));
        final id =
            '${i.toString().padLeft(8, '0')}-1111-4111-8111-111111111111';
        server.notes[id] = Note(
          id: id,
          body: 'note $i',
          exerciseId: i.isEven ? 'squat' : null,
          createdAt: at,
          updatedAt: at,
        );
      }
      return server;
    }

    test('every note comes back, already backed up', () async {
      final server = await accountWith(5);
      final phone = await Phone.make(server);
      final summary = ok(await phone.restore()());
      expect(summary.notesAdded, 5);
      expect(ok(await phone.repo.load()), hasLength(5));
      expect(await phone.queue.pendingCount(), 0);
      expect(phone.settings.notesRestoreCursor, RestoreCursor.done);
      await phone.db.close();
    });

    test('a dropped connection carries on after the last page', () async {
      final server = await accountWith(5);
      final phone = await Phone.make(server);
      // Two notes a page; the account goes down after the first page.
      var pages = 0;
      final restore = RestoreNotes(
        remote: _DropAfter(server, () => ++pages > 1),
        notes: phone.queue,
        settings: phone.settings,
        pageSize: 2,
      );
      expect(await restore(), isA<Failed<int>>());
      expect(ok(await phone.repo.load()), hasLength(2));
      expect(phone.settings.notesRestoreCursor, isNot(RestoreCursor.done));

      final again = RestoreNotes(
        remote: server.phone(),
        notes: phone.queue,
        settings: phone.settings,
        pageSize: 2,
      );
      expect(ok(await again()), 3);
      expect(ok(await phone.repo.load()), hasLength(5));
      await phone.db.close();
    });

    test('done once: a second restore asks nothing', () async {
      final server = await accountWith(3);
      final phone = await Phone.make(server);
      ok(await phone.restore()());
      final fetches = server.noteFetches;
      ok(await phone.restore()());
      expect(server.noteFetches, fetches);
      await phone.db.close();
    });

    test('a rebuilt database asks again from the start', () async {
      final server = await accountWith(3);
      final phone = await Phone.make(server);
      ok(await phone.restore()());
      await phone.db.database.delete('notes');
      await phone.settings.setNotesRestoreCursor(RestoreNotes.fromStart);
      final added = await RestoreNotes(
        remote: server.phone(),
        notes: phone.queue,
        settings: phone.settings,
      )();
      expect(ok(added), 3);
      await phone.db.close();
    });

    test("this phone's own notes are kept and then sent up", () async {
      final server = await accountWith(2);
      final phone = await Phone.make(server);
      final mine = ok(await phone.write.add('mine'));
      ok(await phone.restore()());
      expect(ok(await phone.repo.load()), hasLength(3));
      await phone.backup();
      expect(server.notes.containsKey(mine.id), isTrue);
      await phone.db.close();
    });
  });
}

/// The account, going down after some pages.
class _DropAfter implements BackupRemote {
  new(this.server, this.down);

  final FakeServer server;
  final bool Function() down;

  @override
  Future<Result<NotesPage>> fetchNotes({
    RestoreCursor? after,
    int limit = 200,
  }) async => down()
      ? const Failed(NetworkFailure())
      : await server.phone().fetchNotes(after: after, limit: limit);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
