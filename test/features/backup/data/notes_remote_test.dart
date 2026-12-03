import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/backup/data/prefs_backup_settings.dart';
import 'package:gym_tracker/features/backup/data/restore_rows.dart';
import 'package:gym_tracker/features/backup/data/supabase_backup_remote.dart';
import 'package:gym_tracker/features/backup/domain/entities/restore.dart';
import 'package:gym_tracker/features/notes/domain/entities/note.dart';
import 'package:gym_tracker/features/notes/domain/repositories/notes_queue.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _id1 = '11111111-1111-4111-8111-111111111111';
const _id2 = '22222222-2222-4222-8222-222222222222';

Map<String, Object?> row({
  String id = _id1,
  Object? body = 'Seat on 4',
  Object? exerciseId = 'squat',
  Object? dayId,
  Object? createdAt = '2026-12-01T18:00:00+00:00',
  Object? updatedAt = '2026-12-01T18:00:00+00:00',
}) => {
  'client_id': id,
  'body': body,
  'exercise_id': exerciseId,
  'day_id': dayId,
  'created_at': createdAt,
  'updated_at': updatedAt,
};

void main() {
  group('RestoreRows.note', () {
    test('a good row is a note, in UTC', () {
      final n = RestoreRows.note(row())!;
      expect(n.id, _id1);
      expect(n.body, 'Seat on 4');
      expect(n.exerciseId, 'squat');
      expect(n.createdAt, DateTime.utc(2026, 12, 1, 18));
      expect(n.createdAt.isUtc, isTrue);
    });

    test('anything off is skipped, never stored', () {
      for (final bad in [
        row(id: 'not-a-uuid'),
        row(id: '11111111-1111-4111-8111-11111111111X'),
        row(body: ''),
        row(body: '   '),
        row(body: 'x' * 1001),
        row(body: List.filled(21, 'x').join('\n')),
        row(body: 'flip\u202Ethis'),
        row(body: '  padded  '),
        row(body: 7),
        row(exerciseId: '../etc'),
        row(exerciseId: 5),
        row(dayId: "x'--"),
        row(createdAt: 'yesterday'),
        row(createdAt: '2019-12-31T00:00:00Z'),
        row(updatedAt: '2026-11-01T00:00:00Z'),
        row(createdAt: null),
      ]) {
        expect(RestoreRows.note(bad), isNull, reason: '$bad');
      }
    });

    test('hostile text is kept as plain text', () {
      expect(
        RestoreRows.note(row(body: "'; drop table notes; --"))!.body,
        "'; drop table notes; --",
      );
    });
  });

  group('SupabaseBackupRemote notes', () {
    SupabaseBackupRemote remote({
      List<(String, Map<String, Object?>?)>? calls,
      Object? Function(String name)? answer,
      Future<List<Map<String, Object?>>> Function(RestoreCursor?, int)? read,
    }) => SupabaseBackupRemote(
      SupabaseClient('https://abcdefghijklmnopqrst.supabase.co', 'k'),
      retries: 0,
      readPerson: () async => 'p1',
      call: (name, params) async {
        calls?.add((name, params));
        return answer?.call(name);
      },
      readNotes: read,
    );

    final note = Note(
      id: _id1,
      body: 'Seat on 4',
      exerciseId: 'squat',
      dayId: 'day-1',
      createdAt: DateTime.utc(2026, 12, 1, 18),
      updatedAt: DateTime.utc(2026, 12, 2, 18),
    );

    test('sends notes and deletes in one call, reads the answer', () async {
      final calls = <(String, Map<String, Object?>?)>[];
      final r = remote(
        calls: calls,
        answer: (_) => {
          'stored': [_id1],
          'deleted': [_id2],
          'refused': [
            {'client_id': 'x', 'reason': 'invalid_note'},
            {'client_id': null, 'reason': 'invalid_note'},
          ],
        },
      );
      final saved = await r.saveNotes([
        NoteUpload(id: _id1, updatedAt: note.updatedAt, note: note),
        NoteUpload(id: _id2, updatedAt: DateTime.utc(2026, 12, 2)),
      ]);
      final value = (saved as Success<NotesSaved>).value;
      expect(value.stored, {_id1});
      expect(value.deleted, {_id2});
      expect(value.refused, {'x': 'invalid_note'});
      final (name, params) = calls.single;
      expect(name, 'save_personal_notes');
      expect(params!['p_notes'], [
        {
          'client_id': _id1,
          'body': 'Seat on 4',
          'exercise_id': 'squat',
          'day_id': 'day-1',
          'created_at': '2026-12-01T18:00:00.000Z',
          'updated_at': '2026-12-02T18:00:00.000Z',
        },
        {'client_id': _id2, 'deleted': true},
      ]);
    });

    test('nothing to send: no call', () async {
      final calls = <(String, Map<String, Object?>?)>[];
      expect(
        await remote(calls: calls).saveNotes(const []),
        isA<Success<NotesSaved>>(),
      );
      expect(calls, isEmpty);
    });

    test('more than 100 is refused before any call', () async {
      final calls = <(String, Map<String, Object?>?)>[];
      final r = await remote(calls: calls).saveNotes([
        for (var i = 0; i < 101; i++)
          NoteUpload(id: '$i', updatedAt: DateTime.utc(2026)),
      ]);
      expect((r as Failed<NotesSaved>).failure, isA<ValidationFailure>());
      expect(calls, isEmpty);
    });

    test(
      'a page: readable notes, skipped rows counted, the next position',
      () async {
        final r = remote(
          read: (after, limit) async => [
            row(),
            row(id: _id2, body: ''),
            row(id: '33333333-3333-4333-8333-333333333333'),
          ],
        );
        final page = await r.fetchNotes(limit: 2);
        final value = (page as Success<NotesPage>).value;
        expect(value.notes.map((n) => n.id), [_id1]);
        expect(value.skipped, 1);
        expect(
          value.next,
          const RestoreCursor('2026-12-01T18:00:00+00:00', _id2),
        );
      },
    );

    test('the last page has no next position', () async {
      final r = remote(read: (after, limit) async => [row()]);
      final page = (await r.fetchNotes()) as Success<NotesPage>;
      expect(page.value.next, isNull);
    });
  });

  test('the notes restore position is kept and can be cleared', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = PrefsBackupSettings(await SharedPreferences.getInstance());
    expect(settings.notesRestoreCursor, isNull);
    await settings.setNotesRestoreCursor('done');
    expect(settings.notesRestoreCursor, 'done');
    await settings.setNotesRestoreCursor(null);
    expect(settings.notesRestoreCursor, isNull);
  });
}
