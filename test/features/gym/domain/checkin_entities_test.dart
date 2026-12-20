import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/features/gym/domain/entities/checkin.dart';

const _entry = '11111111-2222-4333-8444-555555555555';

Map<String, Object?> _state({
  Object? ok = true,
  Object? weekStart = '2026-12-12',
  Object? due = '2026-12-18',
  Object? opens = '2026-12-17T22:00:00+00:00',
  Object? closes = '2026-12-20T21:59:59.999+00:00',
  Object? open = true,
  Object? submitted = false,
  Object? id,
}) => {
  'ok': ok,
  'week_start': weekStart,
  'due': due,
  'opens': opens,
  'closes': closes,
  'open': open,
  'submitted': submitted,
  'checkin_id': id,
};

Map<String, Object?> _row({
  Object? id = 'c1',
  Object? week = '2026-12-12',
  Object? at = '2026-12-18T09:00:00+00:00',
  Object? mood = 4,
  Object? energy = 3,
  Object? adherence = 80,
  Object? notes = 'ok',
  Object? entry,
  Object? photos = const <Object?>[],
  Object? reply,
  Object? repliedAt,
}) => {
  'id': id,
  'week_start': week,
  'submitted_at': at,
  'mood': mood,
  'energy': energy,
  'sleep': null,
  'hunger': null,
  'adherence': adherence,
  'notes': notes,
  'entry_id': entry,
  'photo_ids': photos,
  'coach_reply': reply,
  'replied_at': repliedAt,
};

const _p1 = 'aaaaaaaa-1111-4111-8111-aaaaaaaaaaaa';
const _p2 = 'bbbbbbbb-2222-4222-8222-bbbbbbbbbbbb';
const _p3 = 'cccccccc-3333-4333-8333-cccccccccccc';
const _p4 = 'dddddddd-4444-4444-8444-dddddddddddd';

void main() {
  group('CheckinState.fromJson (my_checkin_state)', () {
    test('reads the window', () {
      final s = CheckinState.fromJson(_state());
      expect(s.weekStart, DateTime(2026, 12, 12));
      expect(s.due, DateTime(2026, 12, 18));
      expect(s.opens, DateTime.utc(2026, 12, 17, 22));
      expect(s.closes.isUtc, isTrue);
      expect(s.open, isTrue);
      expect(s.submitted, isFalse);
      expect(s.checkinId, isNull);
      expect(s.closesOn, DateTime(2026, 12, 20), reason: 'due + 2 days');
    });

    test('a sent check-in has its id', () {
      final s = CheckinState.fromJson(_state(submitted: true, id: 'c1'));
      expect(s.submitted, isTrue);
      expect(s.checkinId, 'c1');
    });

    test('anything of the wrong shape is a FormatException', () {
      for (final bad in <Map<String, Object?>>[
        _state(ok: false),
        _state(ok: null),
        _state(weekStart: 'soon'),
        _state(weekStart: 5),
        _state(due: null),
        _state(opens: 'x'),
        _state(closes: null),
        _state(open: 'yes'),
        _state(submitted: 1),
        _state(submitted: true), // sent but no id
        _state(submitted: true, id: 7),
        _state(submitted: true, id: ''),
        {},
      ]) {
        expect(() => CheckinState.fromJson(bad), throwsFormatException);
      }
    });

    test('the phase: before, inside, after', () {
      final open = CheckinState.fromJson(_state());
      expect(open.phaseAt(DateTime.utc(2030)), CheckinPhase.open);
      final waiting = CheckinState.fromJson(_state(open: false));
      expect(waiting.phaseAt(DateTime.utc(2026, 12, 15)), CheckinPhase.notYet);
      expect(waiting.phaseAt(DateTime.utc(2026, 12, 22)), CheckinPhase.closed);
    });
  });

  group('Checkin.tryFromJson (own coach_checkins rows)', () {
    test('photo_ids: a good list is kept, a bad one reads as none', () {
      expect(Checkin.tryFromJson(_row(photos: [_p1, _p2, _p3]))!.photoCount, 3);
      for (final bad in <Object?>[
        [_p1, _p2, _p3, _p4],
        ['x'],
        [1],
        [null],
        'x',
        {'a': 1},
        ['a' * 10000],
      ]) {
        expect(
          Checkin.tryFromJson(_row(photos: bad))!.photoIds,
          isEmpty,
          reason: '$bad'.length > 60 ? 'long' : '$bad',
        );
      }
    });

    test('equality includes the photos', () {
      final a = Checkin.tryFromJson(_row(photos: [_p1]))!;
      expect(a, Checkin.tryFromJson(_row(photos: [_p1])));
      expect(a, isNot(Checkin.tryFromJson(_row(photos: [_p2]))));
      expect(a.hashCode, Checkin.tryFromJson(_row(photos: [_p1]))!.hashCode);
      expect(a.toString(), isNot(contains(_p1)));
    });

    test('reads a full row', () {
      final c = Checkin.tryFromJson(
        _row(
          entry: _entry,
          photos: [_p1],
          reply: 'Great week',
          repliedAt: '2026-12-19T08:00:00+00:00',
        ),
      )!;
      expect(c.id, 'c1');
      expect(c.weekStart, DateTime(2026, 12, 12));
      expect(c.mood, 4);
      expect(c.energy, 3);
      expect(c.sleep, isNull);
      expect(c.adherence, 80);
      expect(c.bodyShared, isTrue);
      expect(c.photoCount, 1);
      expect(c.photoIds, [_p1]);
      expect(c.coachReply, 'Great week');
      expect(c.hasReply, isTrue);
      expect(c.repliedAt, DateTime.utc(2026, 12, 19, 8));
    });

    test('rows that do not read right are dropped', () {
      for (final bad in <Map<String, Object?>>[
        _row(id: null),
        _row(id: ''),
        _row(id: 5),
        _row(week: 'x'),
        _row(at: null),
        _row(mood: 0),
        _row(mood: 6),
        _row(mood: 2.5),
        _row(mood: '4'),
        _row(mood: null),
        {},
      ]) {
        expect(Checkin.tryFromJson(bad), isNull);
      }
    });

    test('a bad optional value reads as not set', () {
      final c = Checkin.tryFromJson(
        _row(energy: 9, adherence: 75, notes: 5, photos: 'x'),
      )!;
      expect(c.energy, isNull);
      expect(c.adherence, isNull, reason: 'not a multiple of 10');
      expect(c.notes, isNull);
      expect(c.photoCount, 0);
    });

    test('the coach reply is shown without control or bidi characters', () {
      final c = Checkin.tryFromJson(
        _row(reply: '\u202eHello\u0007 \u2066there\u2069'),
      )!;
      expect(c.coachReply, 'Hello there');
      expect(
        Checkin.tryFromJson(_row(reply: '\u202e\u202c'))!.coachReply,
        isNull,
      );
    });

    test('toString never prints what the person wrote', () {
      final c = Checkin.tryFromJson(_row(notes: 'my secret knee'))!;
      expect(c.toString(), isNot(contains('knee')));
      expect(c.toString(), isNot(contains('4')));
    });
  });

  group('CheckinText (the server rule: checkin_text_ok)', () {
    test(r'clean trims and turns every line break into \n', () {
      expect(CheckinText.clean('  hi\r\nthere\rnow \n'), 'hi\nthere\nnow');
      expect(CheckinText.clean('   '), '');
    });

    test('1 to 1000 characters; counts characters, not bytes', () {
      expect(CheckinText.isValid(''), isFalse);
      expect(CheckinText.isValid('a'), isTrue);
      expect(CheckinText.isValid('a' * 1000), isTrue);
      expect(CheckinText.isValid('a' * 1001), isFalse);
      expect(CheckinText.isValid('ع' * 1000), isTrue);
      expect(CheckinText.isValid('😀' * 1000), isTrue, reason: 'one each');
      expect(CheckinText.isValid('😀' * 1001), isFalse);
    });

    test('a new line is fine; other control characters are not', () {
      expect(CheckinText.isValid('line one\nline two'), isTrue);
      for (final c in [
        '\u0000',
        '\u0007',
        '\t',
        '\u000b',
        '\u000c',
        '\r',
        '\u001b',
        '\u007f',
        '\u0085',
        '\u009f',
        '\u2028',
        '\u2029',
      ]) {
        expect(
          CheckinText.isValid('a${c}b'),
          isFalse,
          reason: c.codeUnits.join(),
        );
      }
    });

    test('bidi controls are refused (they reorder what the coach reads)', () {
      for (final c in [
        '\u200e',
        '\u200f',
        '\u202a',
        '\u202b',
        '\u202c',
        '\u202d',
        '\u202e',
        '\u2066',
        '\u2067',
        '\u2068',
        '\u2069',
      ]) {
        expect(
          CheckinText.isValid('a${c}b'),
          isFalse,
          reason: c.codeUnits.join(),
        );
      }
      // Next to the ranges: allowed.
      expect(CheckinText.isValid('a\u200db'), isTrue, reason: 'ZWJ');
      expect(CheckinText.isValid('a\u2065b\u206ac'), isTrue);
    });

    test('hostile text is just text: it passes or fails like any other', () {
      for (final text in [
        '<script>alert(1)</script>',
        "x'; DROP TABLE coach_checkins; --",
        '../../etc/passwd',
        '{"mood": 5}',
        '%00 %0d%0a',
        r'$(rm -rf /)',
        '"><img src=x onerror=alert(1)>',
        'null',
        '🏋️ يوم ممتاز',
      ]) {
        expect(CheckinText.isValid(text), isTrue, reason: text);
      }
    });
  });

  group('CheckinDraft (the server rule: submit_checkin)', () {
    test('mood 1..5 is required', () {
      expect(const CheckinDraft(mood: null).problem, CheckinDraftProblem.mood);
      expect(const CheckinDraft(mood: 0).problem, CheckinDraftProblem.mood);
      expect(const CheckinDraft(mood: 6).problem, CheckinDraftProblem.mood);
      for (var m = 1; m <= 5; m++) {
        expect(CheckinDraft(mood: m).problem, isNull);
      }
    });

    test('energy, sleep, hunger: 1..5 or not set', () {
      for (final v in [0, 6, -1, 10]) {
        expect(
          CheckinDraft(mood: 3, energy: v).problem,
          CheckinDraftProblem.energy,
        );
        expect(
          CheckinDraft(mood: 3, sleep: v).problem,
          CheckinDraftProblem.sleep,
        );
        expect(
          CheckinDraft(mood: 3, hunger: v).problem,
          CheckinDraftProblem.hunger,
        );
      }
      expect(
        const CheckinDraft(mood: 3, energy: 1, sleep: 5, hunger: 3).isValid,
        isTrue,
      );
    });

    test('adherence: 0..100 in steps of 10', () {
      for (final v in [-10, 5, 15, 101, 110, 99]) {
        expect(
          CheckinDraft(mood: 3, adherence: v).problem,
          CheckinDraftProblem.adherence,
          reason: '$v',
        );
      }
      for (var v = 0; v <= 100; v += 10) {
        expect(CheckinDraft(mood: 3, adherence: v).isValid, isTrue);
      }
    });

    test('notes: trimmed, empty means none, rules as the server', () {
      expect(const CheckinDraft(mood: 3, notes: '   ').isValid, isTrue);
      expect(const CheckinDraft(mood: 3, notes: '   ').cleanNotes, isNull);
      expect(const CheckinDraft(mood: 3, notes: ' hi ').cleanNotes, 'hi');
      expect(
        CheckinDraft(mood: 3, notes: 'a' * 1001).problem,
        CheckinDraftProblem.notes,
      );
      // Spaces around do not count towards the 1000.
      expect(CheckinDraft(mood: 3, notes: ' ${'a' * 1000} ').isValid, isTrue);
      expect(
        const CheckinDraft(mood: 3, notes: 'a\u202eb').problem,
        CheckinDraftProblem.notes,
      );
      expect(
        const CheckinDraft(mood: 3, notes: 'a\u0000b').problem,
        CheckinDraftProblem.notes,
      );
      expect(
        const CheckinDraft(mood: 3, notes: '<script>alert(1)</script>').isValid,
        isTrue,
      );
    });

    test('the measurement id must be a UUID', () {
      expect(const CheckinDraft(mood: 3, entryId: _entry).isValid, isTrue);
      for (final bad in [
        '',
        'x',
        '../../x',
        '$_entry\n',
        _entry.substring(1),
      ]) {
        expect(
          CheckinDraft(mood: 3, entryId: bad).problem,
          CheckinDraftProblem.entry,
          reason: bad,
        );
      }
    });

    test('the payload has only the keys the server knows, none for unset', () {
      expect(const CheckinDraft(mood: 3).toPayload(), {'mood': 3});
      final full = const CheckinDraft(
        mood: 5,
        energy: 4,
        sleep: 2,
        hunger: 1,
        adherence: 90,
        notes: '  fine \r\n week ',
        entryId: _entry,
      ).toPayload();
      expect(full, {
        'mood': 5,
        'energy': 4,
        'sleep': 2,
        'hunger': 1,
        'adherence': 90,
        'notes': 'fine \n week',
        'entry_id': _entry,
        'photo_ids': <String>[],
      });
      const known = {
        'mood',
        'energy',
        'sleep',
        'hunger',
        'adherence',
        'notes',
        'entry_id',
        'photo_ids',
      };
      expect(full.keys.toSet().difference(known), isEmpty);
    });

    test('photo_ids go only with a measurement; [] clears them', () {
      expect(
        const CheckinDraft(
          mood: 3,
          entryId: _entry,
          photoIds: [_p1, _p2],
        ).toPayload()['photo_ids'],
        [_p1, _p2],
      );
      expect(
        const CheckinDraft(mood: 3, entryId: _entry).toPayload()['photo_ids'],
        isEmpty,
      );
      expect(
        const CheckinDraft(mood: 3).toPayload().containsKey('photo_ids'),
        isFalse,
      );
    });

    test('photos: at most 3, distinct, UUIDs, only with a measurement', () {
      const base = CheckinDraft(mood: 3, entryId: _entry);
      CheckinDraft with_(List<String> ids, {String? entry = _entry}) =>
          CheckinDraft(mood: 3, entryId: entry, photoIds: ids);
      expect(with_([_p1, _p2, _p3]).isValid, isTrue);
      expect(base.isValid, isTrue);
      expect(with_([_p1, _p2, _p3, _p4]).problem, CheckinDraftProblem.photos);
      expect(with_([_p1, _p1]).problem, CheckinDraftProblem.photos);
      expect(with_([_p1], entry: null).problem, CheckinDraftProblem.photos);
      for (final bad in [
        'x',
        '',
        "'; drop table coach_checkins; --",
        '../../etc/passwd',
        '<script>alert(1)</script>',
        'a' * 10000,
        'AAAAAAAA-1111-4111-8111-AAAAAAAAAAAA\n',
      ]) {
        expect(
          with_([bad]).problem,
          CheckinDraftProblem.photos,
          reason: bad.length > 40 ? 'long' : bad,
        );
      }
    });

    test('optionalCount counts what is set, never what it is', () {
      expect(const CheckinDraft(mood: 3).optionalCount, 0);
      expect(
        const CheckinDraft(
          mood: 3,
          energy: 1,
          adherence: 0,
          notes: 'x',
          entryId: _entry,
        ).optionalCount,
        3,
        reason: 'the measurement is not an optional answer',
      );
    });

    test('toString never prints the notes or the numbers', () {
      final text = const CheckinDraft(
        mood: 4,
        energy: 2,
        adherence: 70,
        notes: 'my secret knee',
      ).toString();
      expect(text, isNot(contains('knee')));
      expect(text, isNot(contains('70')));
      expect(text, isNot(contains('mood')));
    });
  });
}
