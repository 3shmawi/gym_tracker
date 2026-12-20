import 'dart:ui' show TextDirection;

import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_message.dart';
import 'package:gym_tracker/features/gym/presentation/message_format.dart';

Map<String, Object?> item({
  Object? id = 'm1',
  Object? sender = 'coach',
  Object? body = 'Hello',
  Object? deleted = false,
  Object? at = '2026-12-20T10:00:00+00:00',
  Object? mine = false,
  Object? clientId,
}) => {
  'id': id,
  'sender': sender,
  'body': body,
  'deleted': deleted,
  'created_at': at,
  'mine': mine,
  'client_id': ?clientId,
};

Map<String, Object?> page({
  Object? ok = true,
  Object? role = 'client',
  Object? canSend = true,
  Object? muted = false,
  Object? readAt,
  Object? messages,
  Object? more = false,
}) => {
  'ok': ok,
  'role': role,
  'can_send': canSend,
  'muted': muted,
  'other_read_at': readAt,
  'messages': messages ?? [item()],
  'more': more,
};

void main() {
  group('CoachMessage.tryFromJson', () {
    test('a coach message', () {
      final m = CoachMessage.tryFromJson(item())!;
      expect(m.id, 'm1');
      expect(m.fromCoach, isTrue);
      expect(m.mine, isFalse);
      expect(m.body, 'Hello');
      expect(m.deleted, isFalse);
      expect(m.createdAt, DateTime.utc(2026, 12, 20, 10));
      expect(m.createdAt.isUtc, isTrue);
      expect(m.clientId, isNull);
    });

    test('my message carries its client id', () {
      final m = CoachMessage.tryFromJson(
        item(sender: 'client', mine: true, clientId: 'c1'),
      )!;
      expect(m.mine, isTrue);
      expect(m.fromCoach, isFalse);
      expect(m.clientId, 'c1');
    });

    test('a deleted message has no body', () {
      final m = CoachMessage.tryFromJson(item(deleted: true, body: null))!;
      expect(m.deleted, isTrue);
      expect(m.body, isNull);
    });

    test('a bad item is null, never a throw', () {
      for (final bad in <Object?>[
        null,
        'text',
        42,
        <Object?>[],
        item(id: null),
        item(id: ''),
        item(id: 'x' * 65),
        item(sender: 'admin'),
        item(sender: null),
        item(deleted: 'false'),
        item(mine: 'yes'),
        item(at: 'yesterday'),
        item(at: null),
        item(body: null),
        item(body: 12),
        item(body: '   '),
      ]) {
        expect(CoachMessage.tryFromJson(bad), isNull, reason: '$bad');
      }
    });

    test('control and bidi characters are taken out of what is shown', () {
      final m = CoachMessage.tryFromJson(item(body: 'a\u0007b\u202ec\u2066d'))!;
      expect(m.body, 'abcd');
    });

    test('a client id that is not a short string is left out', () {
      expect(
        CoachMessage.tryFromJson(item(clientId: 'x' * 65))!.clientId,
        isNull,
      );
      expect(CoachMessage.tryFromJson(item(clientId: 7))!.clientId, isNull);
    });

    test('toString never prints the text', () {
      final m = CoachMessage.tryFromJson(item(body: 'secret plan'))!;
      expect(m.toString(), isNot(contains('secret')));
    });

    test('my message can be deleted for 24 hours', () {
      final m = CoachMessage.tryFromJson(item(sender: 'client', mine: true))!;
      expect(m.canDeleteAt(DateTime.utc(2026, 12, 21, 9, 59)), isTrue);
      expect(m.canDeleteAt(DateTime.utc(2026, 12, 21, 10)), isFalse);
      expect(
        CoachMessage.tryFromJson(item())!
            .canDeleteAt(DateTime.utc(2026, 12, 20)),
        isFalse,
        reason: "the coach's message is not mine",
      );
    });
  });

  group('ThreadPage.fromJson', () {
    test('reads a page', () {
      final p = ThreadPage.fromJson(
        page(
          readAt: '2026-12-20T11:00:00Z',
          more: true,
          messages: [
            item(),
            item(id: 'm0', at: '2026-12-20T09:00:00Z'),
          ],
        ),
      );
      expect(p.canSend, isTrue);
      expect(p.muted, isFalse);
      expect(p.more, isTrue);
      expect(p.otherReadAt, DateTime.utc(2026, 12, 20, 11));
      expect(p.messages.map((m) => m.id), ['m1', 'm0']);
      expect(p.nextCursor, (at: DateTime.utc(2026, 12, 20, 9), id: 'm0'));
    });

    test('no cursor when there is nothing older or nothing shown', () {
      expect(ThreadPage.fromJson(page()).nextCursor, isNull);
      expect(
        ThreadPage.fromJson(page(more: true, messages: <Object?>[])).nextCursor,
        isNull,
      );
    });

    test('bad items are skipped, the page stays', () {
      final p = ThreadPage.fromJson(
        page(
          messages: [
            item(),
            'junk',
            item(sender: 'x'),
            item(id: 'm2'),
          ],
        ),
      );
      expect(p.messages.map((m) => m.id), ['m1', 'm2']);
    });

    test('a role that is not client is a FormatException', () {
      for (final role in <Object?>['coach', null, 1]) {
        expect(
          () => ThreadPage.fromJson(page(role: role)),
          throwsFormatException,
        );
      }
    });

    test('anything of the wrong shape is a FormatException', () {
      for (final bad in [
        page(ok: false),
        page(canSend: 'yes'),
        page(muted: null),
        page(more: 1),
        page(messages: 'x'),
        page(readAt: 5),
      ]) {
        expect(() => ThreadPage.fromJson(bad), throwsFormatException);
      }
    });
  });

  group('MessageText', () {
    test(r'clean trims and makes line breaks \n', () {
      expect(MessageText.clean('  hi\r\nthere\r  '), 'hi\nthere');
    });

    test('accepts 1 to 2000 characters, emoji and new lines', () {
      expect(MessageText.isValid('a'), isTrue);
      expect(MessageText.isValid('a' * 2000), isTrue);
      expect(MessageText.isValid('line\nline'), isTrue);
      expect(MessageText.isValid('💪🏽 يلا نبدأ'), isTrue);
      // 2000 emoji are 2000 characters, not 4000.
      expect(MessageText.isValid('💪' * 2000), isTrue);
      expect(MessageText.isValid('💪' * 2001), isFalse);
    });

    test('refuses empty, too long, control and bidi characters', () {
      expect(MessageText.isValid(''), isFalse);
      expect(MessageText.isValid('a' * 2001), isFalse);
      for (final c in [
        '\u0000',
        '\u0007',
        '\t',
        '\u007f',
        '\u0085',
        '\u2028',
        '\u200e',
        '\u200f',
        '\u202a',
        '\u202e',
        '\u2066',
        '\u2069',
      ]) {
        expect(
          MessageText.isValid('a${c}b'),
          isFalse,
          reason: c.codeUnits.toString(),
        );
      }
    });

    test('injection-like strings are only text', () {
      for (final s in [
        "'; DROP TABLE coach_messages;--",
        '<script>alert(1)</script>',
        '{"ok":true}',
        r'${jndi:ldap://x}',
        'https://evil.example.com/login',
      ]) {
        expect(MessageText.isValid(s), isTrue, reason: s);
      }
    });

    test('a report note is at most 500', () {
      expect(MessageText.isValidNote('a' * 500), isTrue);
      expect(MessageText.isValidNote('a' * 501), isFalse);
      expect(MessageText.isValidNote('x\u202ey'), isFalse);
    });
  });

  group('ReportReason', () {
    test("the wire names are the server's five", () {
      expect(ReportReason.values.map((r) => r.wire), [
        'spam',
        'abuse',
        'sexual',
        'danger',
        'other',
      ]);
    });
  });

  group('MessageProblem', () {
    test('reads the server words and no others', () {
      expect(MessageProblem.fromWire('muted'), MessageProblem.muted);
      expect(
        MessageProblem.fromWire('rate_limited'),
        MessageProblem.rateLimited,
      );
      expect(MessageProblem.fromWire('too_late'), MessageProblem.tooLate);
      expect(MessageProblem.fromWire('invalid'), MessageProblem.invalid);
      expect(MessageProblem.fromWire('not_found'), MessageProblem.notFound);
      expect(MessageProblem.fromWire('boom'), isNull);
      expect(MessageProblem.fromWire(null), isNull);
      for (final p in MessageProblem.values) {
        expect(MessageProblem.fromWire(p.wire), p);
      }
    });
  });

  group('OutboxMessage', () {
    test('toString never prints the text', () {
      final m = OutboxMessage(
        clientId: 'c',
        membershipId: 'm',
        body: 'private words',
        createdAt: DateTime.utc(2026),
      );
      expect(m.toString(), isNot(contains('private')));
      expect(m.failed, isFalse);
      expect(
        m
            .copyWith(state: OutboxState.failed, problem: MessageProblem.muted)
            .failed,
        isTrue,
      );
      expect(
        m
            .copyWith(state: OutboxState.failed, problem: MessageProblem.muted)
            .copyWith(state: OutboxState.pending)
            .problem,
        isNull,
      );
    });
  });

  group('MessageFormat.directionOf (each text has its own direction)', () {
    test('Arabic first: right to left', () {
      expect(MessageFormat.directionOf('أهلاً يا بطل'), TextDirection.rtl);
    });

    test('English first: left to right', () {
      expect(MessageFormat.directionOf('Great session!'), TextDirection.ltr);
    });

    test('the first letter decides, digits and emoji do not', () {
      expect(MessageFormat.directionOf('3 sets تمرين'), TextDirection.ltr);
      expect(MessageFormat.directionOf('3 مجموعات squat'), TextDirection.rtl);
      expect(MessageFormat.directionOf('💪 squat يوم'), TextDirection.ltr);
      expect(MessageFormat.directionOf('💪 يوم squat'), TextDirection.rtl);
      expect(MessageFormat.directionOf('(( ... )) مرحبا'), TextDirection.rtl);
    });

    test('nothing to decide on: left to right', () {
      expect(MessageFormat.directionOf(''), TextDirection.ltr);
      expect(MessageFormat.directionOf('123 !!!'), TextDirection.ltr);
    });
  });
}
