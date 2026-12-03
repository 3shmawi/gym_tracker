import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/notes/data/sqlite_notes_repository.dart';
import 'package:gym_tracker/features/notes/domain/entities/note.dart';
import 'package:gym_tracker/features/notes/domain/usecases/note_rules.dart';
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
  late WriteNote write;
  var clock = DateTime.utc(2026, 12, 2, 18);
  var ids = 0;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = await WorkoutDatabase.open(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
      prefs: await SharedPreferences.getInstance(),
    );
    repo = SqliteNotesRepository(db.database);
    clock = DateTime.utc(2026, 12, 2, 18);
    ids = 0;
    write = WriteNote(
      repo,
      now: () => clock = clock.add(const Duration(minutes: 1)),
      newId: () => 'note-${ids++}',
    );
  });
  tearDown(() => db.close());

  test('notes come back oldest first, cleaned, with their link', () async {
    ok(await write.add('  gym was full  '));
    ok(await write.add('seat on 4', exerciseId: 'chest_press', dayId: 'day-1'));
    final all = ok(await repo.load());
    expect([for (final n in all) n.body], ['gym was full', 'seat on 4']);
    expect(all.last.exerciseId, 'chest_press');
    expect(all.last.dayId, 'day-1');
    expect(all.last.createdAt.isUtc, isTrue);
  });

  test("only one exercise's notes when asked", () async {
    ok(await write.add('a', exerciseId: 'squat'));
    ok(await write.add('b'));
    ok(await write.add('c', exerciseId: 'squat'));
    expect(
      [for (final n in ok(await repo.load(exerciseId: 'squat'))) n.body],
      ['a', 'c'],
    );
  });

  test("each exercise's newest note, deleted ones left out", () async {
    ok(await write.add('old', exerciseId: 'squat'));
    final newest = ok(await write.add('newest', exerciseId: 'squat'));
    ok(await write.add('bench', exerciseId: 'bench'));
    final gone = ok(await write.add('gone', exerciseId: 'row'));
    ok(await write.add('day note'));
    ok(await write.delete(gone));
    final latest = ok(await repo.latestByExercise());
    expect(latest.keys.toSet(), {'squat', 'bench'});
    expect(latest['squat'], newest);
    expect(latest['bench']!.body, 'bench');
  });

  test('invalid text or a bad link: refused or dropped', () async {
    expect(await write.add('   '), isA<Failed<Note>>());
    expect(await write.add('x' * 1001), isA<Failed<Note>>());
    final note = ok(await write.add('ok', exerciseId: '../etc', dayId: "x'--"));
    expect(note.exerciseId, isNull);
    expect(note.dayId, isNull);
    expect(ok(await repo.load()), hasLength(1));
  });

  test(
    'editing changes text, link and time, and waits for the backup',
    () async {
      final note = ok(await write.add('seat on 4', exerciseId: 'squat'));
      await db.database.update('notes', {'synced_at': 1});
      final edited = ok(await write.edit(note, 'seat on 5', exerciseId: null));
      expect(edited.updatedAt.isAfter(note.updatedAt), isTrue);
      final back = ok(await repo.load()).single;
      expect(back.body, 'seat on 5');
      expect(back.exerciseId, isNull);
      final row = (await db.database.query('notes')).single;
      expect(row['synced_at'], isNull);
    },
  );

  test('editing a note that is gone is a failure, not a crash', () async {
    final note = ok(await write.add('a'));
    ok(await write.delete(note));
    expect(await write.edit(note, 'b', exerciseId: null), isA<Failed<Note>>());
  });

  test('deleting: gone at once when never backed up', () async {
    final note = ok(await write.add('a'));
    ok(await write.delete(note));
    expect(await db.database.query('notes'), isEmpty);
  });

  test('deleting a backed-up note keeps an empty row for the backup', () async {
    final note = ok(await write.add('my knee hurt'));
    await db.database.update('notes', {'synced_at': 1});
    ok(await write.delete(note));
    expect(ok(await repo.load()), isEmpty);
    final row = (await db.database.query('notes')).single;
    expect(row['deleted'], 1);
    expect(row['body'], '');
    expect(row['synced_at'], isNull);
  });

  test('the cap counts every row and refuses the next note', () async {
    final batch = db.database.batch();
    for (var i = 0; i < NoteRules.maxNotes; i++) {
      batch.insert('notes', {
        'id': 'bulk-$i',
        'body': 'x',
        'created_at': i,
        'updated_at': i,
      });
    }
    await batch.commit(noResult: true);
    final r = await write.add('one more');
    expect(
      (r as Failed<Note>).failure,
      isA<NotesFailure>().having(
        (f) => f.problem,
        'problem',
        NotesProblem.limitReached,
      ),
    );
  });

  test('clear removes every note', () async {
    ok(await write.add('a'));
    ok(await write.add('b'));
    ok(await repo.clear());
    expect(ok(await repo.count()), 0);
  });

  test('a row the app cannot read is set aside, the rest still load', () async {
    ok(await write.add('good'));
    await db.database.insert('notes', {
      'id': 'bad',
      'body': '',
      'exercise_id': '../../x',
      'created_at': 1,
      'updated_at': 1,
    });
    expect([for (final n in ok(await repo.load())) n.body], ['good']);
    expect(await db.database.query('quarantine'), hasLength(1));
    expect(await db.database.query('notes', where: "id = 'bad'"), isEmpty);
  });

  test('a database error never carries the note text', () async {
    final note = ok(await write.add('my knee hurt'));
    // The same id twice: the database refuses it.
    final r = await repo.add(note);
    final failure = (r as Failed<void>).failure;
    expect(failure.cause, isA<NotesStoreError>());
    expect('${failure.cause}', isNot(contains('knee')));
    expect('$failure', isNot(contains('knee')));
  });

  test('without a database every call says notes are unavailable', () async {
    const none = UnavailableNotesRepository();
    final r = await const WriteNote(none).add('hello');
    expect(
      (r as Failed<Note>).failure,
      isA<NotesFailure>().having(
        (f) => f.problem,
        'problem',
        NotesProblem.unavailable,
      ),
    );
    expect(await none.clear(), isA<Success<void>>());
  });
}
