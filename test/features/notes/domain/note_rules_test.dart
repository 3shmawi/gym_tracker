import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/notes/domain/entities/note.dart';
import 'package:gym_tracker/features/notes/domain/usecases/note_rules.dart';

void main() {
  group('NoteRules', () {
    test('empty and spaces-only text is refused', () {
      for (final raw in ['', '   ', '\n\n', '\u202E\u2066']) {
        expect(NoteRules.check(raw), NoteProblem.empty, reason: raw);
      }
    });

    test('1000 characters pass, 1001 do not; an emoji counts once', () {
      expect(NoteRules.check('a' * 1000), isNull);
      expect(NoteRules.check('a' * 1001), NoteProblem.tooLong);
      expect(NoteRules.check('💪' * 1000), isNull);
      expect(NoteRules.length('💪'), 1);
    });

    test('20 lines pass, 21 do not', () {
      expect(NoteRules.check(List.filled(20, 'x').join('\n')), isNull);
      expect(
        NoteRules.check(List.filled(21, 'x').join('\n')),
        NoteProblem.tooManyLines,
      );
    });

    test('invisible and direction-flipping characters go, new lines stay', () {
      expect(NoteRules.clean('a\u202Eb\u2066c\x00d\te'), 'abcde');
      expect(
        NoteRules.clean('line 1\r\nline 2\rline 3'),
        'line 1\nline 2\nline 3',
      );
      expect(NoteRules.clean('  hi  '), 'hi');
    });

    test('hostile text is kept as plain text', () {
      for (final raw in [
        "'; DROP TABLE notes; --",
        '<script>alert(1)</script>',
        'https://evil.example/?q=1',
        'ركبتي وجعتني in the last set',
      ]) {
        expect(NoteRules.check(raw), isNull);
        expect(NoteRules.clean(raw), raw);
      }
    });

    test('ids follow the server pattern', () {
      expect(NoteRules.isId('flat_db_press'), isTrue);
      expect(NoteRules.isId('ex-k2m9'), isTrue);
      for (final bad in [null, '', 'a b', '../x', 'a' * 65, "x'--"]) {
        expect(NoteRules.isId(bad), isFalse, reason: '$bad');
      }
    });
  });

  test('a note never prints its text', () {
    final note = Note(
      id: 'n1',
      body: 'my knee hurt',
      exerciseId: 'squat',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    expect(note.toString(), isNot(contains('knee')));
  });
}
