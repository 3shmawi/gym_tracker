import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/storage/move_private_rows.dart';
import 'package:gym_tracker/core/storage/private_database.dart';
import 'package:gym_tracker/features/workout/data/local/workout_database.dart';

import 'helpers.dart';

const _cursor = 'body.pull_cursor';
const _photoCursor = 'body.photo_pull_cursor';

void main() {
  late Phone phone;
  late WorkoutDatabase old;
  late PrivateDatabase private;

  setUp(() async {
    phone = await Phone.create();
    old = await phone.workout();
    private = await phone.private();
  });
  tearDown(() async {
    await old.close();
    await private.close();
    await phone.delete();
  });

  Future<void> move({bool fromRepaired = false}) => movePrivateRows(
    from: old.database,
    fromRepaired: fromRepaired,
    to: private,
    prefs: phone.prefs,
  );

  Future<int> count(String table, {bool inPrivate = true}) async {
    final db = inPrivate ? private.database : old.database;
    return (await db.query(table)).length;
  }

  Future<void> expectStep(String step) => expectLater(
    move(),
    throwsA(
      isA<PrivateMoveError>()
          .having((e) => e.step, 'step', step)
          .having((e) => '$e', 'text', 'PrivateMoveError($step)'),
    ),
  );

  Future<void> setCursors() async {
    await phone.prefs.setInt(_cursor, 42);
    await phone.prefs.setInt(_photoCursor, 7);
  }

  for (final n in [0, 1, 5000]) {
    test('moves $n measurements', () async {
      final batch = old.database.batch();
      for (var i = 0; i < n; i++) {
        batch.insert('body_entries', entryRow('e$i', note: 'note $i'));
      }
      await batch.commit(noResult: true);
      final before = await old.database.query('body_entries', orderBy: 'id');
      await move();
      expect(
        await private.database.query('body_entries', orderBy: 'id'),
        before,
      );
      expect(await count('body_entries', inPrivate: false), 0);
      expect(await private.getMeta(privateMovedKey), '1');
    });
  }

  test('all four tables move with every column, cursors too', () async {
    await fill(old.database);
    await setCursors();
    final before = await dump(old.database);
    await move();
    expect(await dump(private.database), before);
    for (final table in movedTables) {
      expect(await count(table, inPrivate: false), 0, reason: table);
    }
    expect(await private.getMeta(_cursor), '42');
    expect(await private.getMeta(_photoCursor), '7');
    expect(phone.prefs.containsKey(_cursor), isFalse);
    expect(phone.prefs.containsKey(_photoCursor), isFalse);

    // Again: nothing changes.
    await move();
    expect(await dump(private.database), before);
    expect(await private.getMeta(_cursor), '42');
  });

  test('a measurement that could not be read moves too', () async {
    await old.database.insert('quarantine', {
      'kind': 'body',
      'raw': '{"weight_kg":-1}',
      'at': 1,
    });
    await old.database.insert('quarantine', {
      'kind': 'row',
      'raw': 'a workout',
      'at': 2,
    });
    await move();
    expect((await private.database.query('quarantine')).single['kind'], 'body');
    expect((await old.database.query('quarantine')).single['kind'], 'row');
  });

  test('stopped before the delete: the next run doubles nothing', () async {
    await fill(old.database);
    final before = await dump(old.database);
    await old.database.execute(
      'CREATE TRIGGER stop BEFORE DELETE ON body_entries '
      "BEGIN SELECT RAISE(ABORT, 'full'); END",
    );
    await expectStep('delete');
    expect(await dump(old.database), before);
    expect(await dump(private.database), before);
    await old.database.execute('DROP TRIGGER stop');
    await move();
    expect(await dump(private.database), before);
    expect(await count('body_entries', inPrivate: false), 0);
  });

  test('a failed copy leaves the old rows and the cursors alone', () async {
    await fill(old.database);
    await setCursors();
    final before = await dump(old.database);
    await private.database.execute(
      'CREATE TRIGGER stop BEFORE INSERT ON body_photos '
      "BEGIN SELECT RAISE(ABORT, 'a note'); END",
    );
    await expectStep('copy');
    expect(await dump(old.database), before);
    expect(phone.prefs.getInt(_cursor), 42);
    expect(phone.prefs.getInt(_photoCursor), 7);
    for (final table in [...movedTables, 'meta']) {
      expect(await count(table), 0, reason: table);
    }
  });

  test('a row that did not arrive stops the move', () async {
    await fill(old.database);
    final before = await dump(old.database);
    await private.database.execute(
      'CREATE TRIGGER drop_it BEFORE INSERT ON $outboxTable '
      'BEGIN SELECT RAISE(IGNORE); END',
    );
    await expectStep('copy');
    expect(await dump(old.database), before);
    expect(await count('body_entries'), 0);
  });

  test('the same id on both sides', () async {
    for (final (id, mine, theirs) in [
      ('newer_old', 1, 2),
      ('newer_private', 2, 1),
      ('tie', 1, 1),
    ]) {
      await private.database.insert(
        'body_entries',
        entryRow(id, updatedAt: mine, weight: 70),
      );
      await old.database.insert(
        'body_entries',
        entryRow(id, updatedAt: theirs, weight: 90),
      );
    }
    await private.database.insert('body_photos', photoRow('gone', path: 'a'));
    await old.database.insert('body_photos', photoRow('gone', deleted: 1));
    await private.database.insert('body_photos', photoRow('mine', deleted: 1));
    await old.database.insert('body_photos', photoRow('mine', path: 'b'));
    await private.database.insert(cacheTable, cacheRow('c', body: 'private'));
    await old.database.insert(cacheTable, cacheRow('c', body: 'old'));
    await private.database.insert(outboxTable, outboxRow('o', body: 'private'));
    await old.database.insert(outboxTable, outboxRow('o', body: 'old'));
    await move();

    final weights = {
      for (final row in await private.database.query('body_entries'))
        row['id']: row['weight_kg'],
    };
    expect(weights, {'newer_old': 90, 'newer_private': 70, 'tie': 70});
    final photos = {
      for (final row in await private.database.query('body_photos'))
        row['id']: row['deleted'],
    };
    expect(photos, {'gone': 1, 'mine': 1});
    expect(
      (await private.database.query(cacheTable)).single['body'],
      'private',
    );
    expect(
      (await private.database.query(outboxTable)).single['body'],
      'private',
    );
  });

  test('a rebuilt azm.db: its cursors are not trusted', () async {
    await setCursors();
    await move(fromRepaired: true);
    expect(await private.getMeta(_cursor), isNull);
    expect(await private.getMeta(_photoCursor), isNull);
    expect(phone.prefs.containsKey(_cursor), isFalse);
  });

  test('after the first move the preferences cursors are ignored', () async {
    await move();
    await setCursors();
    await move();
    expect(await private.getMeta(_cursor), isNull);
    expect(phone.prefs.containsKey(_cursor), isFalse);
  });

  test('an older app version and back again', () async {
    await fill(old.database);
    await move();
    await old.close();
    old = await phone.workout();
    await old.database.insert('body_entries', entryRow('later'));
    await move();
    expect(await count('body_entries'), 2);
    expect(await count('body_entries', inPrivate: false), 0);
  });

  test('azm.db no longer holds the words', () async {
    const note = 'MARKER-IN-A-BODY-NOTE';
    const message = 'MARKER-IN-A-MESSAGE';
    await old.database.insert('body_entries', entryRow('e1', note: note));
    await old.database.insert(cacheTable, cacheRow('c1', body: message));
    expect(filesContain(phone.workoutPath, note), isTrue);
    expect(filesContain(phone.workoutPath, message), isTrue);
    await move();
    expect(filesContain(phone.workoutPath, note), isFalse);
    expect(filesContain(phone.workoutPath, message), isFalse);
    expect(filesContain(phone.privatePath, note), isTrue);
  });
}
