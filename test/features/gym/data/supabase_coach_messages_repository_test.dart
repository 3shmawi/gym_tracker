import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/data/repositories/supabase_coach_messages_repository.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_message.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Client extends Mock implements SupabaseClient;

/// The RPCs of migration 0060, with answers set by the test.
void main() {
  notifyTests();
  late List<(String, Map<String, Object?>)> calls;
  late Object? Function(String function) answer;

  SupabaseCoachMessagesRepository repo() => SupabaseCoachMessagesRepository(
    _Client(),
    retries: 0,
    notify: (_) async {},
    rpc: (function, params) async {
      calls.add((function, params));
      final a = answer(function);
      if (a is Exception) throw a;
      return a;
    },
  );

  setUp(() {
    calls = [];
    answer = (_) => {'ok': true};
  });

  T value<T>(Result<T> r) => switch (r) {
    Success(:final value) => value,
    Failed(:final failure) => fail('expected success, got $failure'),
  };

  AppFailure failure<T>(Result<T> r) => switch (r) {
    Failed(:final failure) => failure,
    Success() => fail('expected a failure'),
  };

  group('page', () {
    test('asks the newest 50 of the membership and reads the page', () async {
      answer = (_) => {
        'ok': true,
        'role': 'client',
        'can_send': true,
        'muted': false,
        'other_read_at': null,
        'messages': [
          {
            'id': 'a',
            'sender': 'coach',
            'body': 'hi',
            'deleted': false,
            'created_at': '2026-12-20T10:00:00Z',
            'mine': false,
          },
        ],
        'more': false,
      };
      final page = value(await repo().page('m1'));
      expect(page.messages.single.body, 'hi');
      expect(calls.single.$1, 'coach_messages_page');
      expect(calls.single.$2, {'p_membership': 'm1', 'p_limit': 50});
    });

    test('an older page sends the keyset', () async {
      answer = (_) => {
        'ok': true,
        'role': 'client',
        'can_send': true,
        'muted': false,
        'messages': <Object?>[],
        'more': false,
      };
      await repo().page(
        'm1',
        before: (at: DateTime.utc(2026, 12, 20, 9), id: 'x'),
      );
      expect(calls.single.$2['p_before_at'], '2026-12-20T09:00:00.000Z');
      expect(calls.single.$2['p_before_id'], 'x');
    });

    test('a coach role is a validation failure', () async {
      answer = (_) => {
        'ok': true,
        'role': 'coach',
        'can_send': true,
        'muted': false,
        'messages': <Object?>[],
        'more': false,
      };
      expect(failure(await repo().page('m1')), isA<ValidationFailure>());
    });

    test('not_found is a message failure', () async {
      answer = (_) => {'ok': false, 'error': 'not_found'};
      final f = failure(await repo().page('m1')) as MessageFailure;
      expect(f.problem, MessageProblem.notFound);
    });
  });

  group('send', () {
    test('sends the ids and the text, reads the receipt', () async {
      answer = (_) => {'ok': true, 'id': 'srv1', 'created_at': 'x'};
      final receipt = value(await repo().send('m1', 'c1', 'hello'));
      expect(receipt.id, 'srv1');
      expect(receipt.duplicate, isFalse);
      expect(calls.single.$1, 'send_coach_message');
      expect(calls.single.$2, {
        'p_membership': 'm1',
        'p_client_id': 'c1',
        'p_body': 'hello',
      });
    });

    test('duplicate is a receipt, not a failure', () async {
      answer = (_) => {'ok': true, 'id': 'srv1', 'duplicate': true};
      expect(value(await repo().send('m1', 'c1', 'hello')).duplicate, isTrue);
    });

    test('the server words become problems', () async {
      for (final (word, problem) in [
        ('muted', MessageProblem.muted),
        ('rate_limited', MessageProblem.rateLimited),
        ('invalid', MessageProblem.invalid),
        ('not_found', MessageProblem.notFound),
      ]) {
        answer = (_) => {'ok': false, 'error': word};
        final f = failure(await repo().send('m1', 'c1', 'x')) as MessageFailure;
        expect(f.problem, problem, reason: word);
      }
    });

    test('a text the server would refuse is not sent at all', () async {
      final f = failure(await repo().send('m1', 'c1', 'a\u202eb'));
      expect(f, isA<ValidationFailure>());
      expect(calls, isEmpty);
    });

    test('answers of the wrong shape are failures, not crashes', () async {
      for (final bad in <Object?>[
        null,
        'ok',
        42,
        <Object?>[],
        {'ok': true},
        {'ok': true, 'id': ''},
        {'ok': true, 'id': 5},
        {'ok': false},
        {'ok': false, 'error': 'boom'},
        {'ok': false, 'error': 7},
      ]) {
        answer = (_) => bad;
        final result = await repo().send('m1', 'c1', 'hi');
        expect(result, isA<Failed<MessageReceipt>>(), reason: '$bad');
      }
    });

    test('a network error is a network failure', () async {
      answer = (_) => throw const SocketException('offline');
      expect(
        failure(await repo().send('m1', 'c1', 'hi')),
        isA<NetworkFailure>(),
      );
    });
  });

  group('the rest', () {
    test('markRead', () async {
      value(await repo().markRead('m1'));
      expect(calls.single.$1, 'mark_thread_read');
      expect(calls.single.$2, {'p_membership': 'm1'});
    });

    test('deleteMine, too_late is a problem', () async {
      value(await repo().deleteMine('x1'));
      expect(calls.single.$1, 'delete_my_message');
      expect(calls.single.$2, {'p_message': 'x1'});
      answer = (_) => {'ok': false, 'error': 'too_late'};
      final f = failure(await repo().deleteMine('x1')) as MessageFailure;
      expect(f.problem, MessageProblem.tooLate);
    });

    test('report sends the reason, the note only when there is one', () async {
      value(await repo().report('x1', ReportReason.sexual, null));
      expect(calls.last.$2, {'p_message': 'x1', 'p_reason': 'sexual'});
      value(await repo().report('x1', ReportReason.other, 'why'));
      expect(calls.last.$2['p_note'], 'why');
    });

    test('report duplicate is success', () async {
      answer = (_) => {'ok': true, 'duplicate': true};
      value(await repo().report('x1', ReportReason.spam, null));
    });

    test('unread is a count', () async {
      answer = (_) => {'ok': true, 'unread': 3};
      expect(value(await repo().unread('m1')), 3);
      for (final bad in <Object?>[
        {'ok': true, 'unread': -1},
        {'ok': true, 'unread': '3'},
        {'ok': true},
      ]) {
        answer = (_) => bad;
        expect(failure(await repo().unread('m1')), isA<ValidationFailure>());
      }
    });
  });
}

/// The push after a send (`notify_members`): never fails the send.
void notifyTests() {
  group('send → notify_members', () {
    late List<String> notified;
    late Future<void> Function(String id) onNotify;
    late Object? Function() answer;

    SupabaseCoachMessagesRepository repo() => SupabaseCoachMessagesRepository(
      _Client(),
      retries: 0,
      notify: (id) {
        notified.add(id);
        return onNotify(id);
      },
      rpc: (function, params) async {
        final a = answer();
        if (a is Exception) throw a;
        return a;
      },
    );

    setUp(() {
      notified = [];
      onNotify = (_) async {};
      answer = () => {'ok': true, 'id': 'm9'};
    });

    test('a sent message is notified once with its id', () async {
      final r = await repo().send('m1', 'c1', 'hello');
      expect(r, isA<Success<MessageReceipt>>());
      expect(notified, ['m9']);
    });

    test('a duplicate is notified too', () async {
      answer = () => {'ok': true, 'id': 'm9', 'duplicate': true};
      final r = await repo().send('m1', 'c1', 'hello');
      expect(r, isA<Success<MessageReceipt>>());
      expect(notified, ['m9']);
    });

    test('a failure answer is not notified', () async {
      answer = () => {'ok': false, 'error': 'muted'};
      final r = await repo().send('m1', 'c1', 'hello');
      expect(r, isA<Failed<MessageReceipt>>());
      expect(notified, isEmpty);
    });

    test('invalid text is not notified', () async {
      final r = await repo().send('m1', 'c1', '');
      expect(r, isA<Failed<MessageReceipt>>());
      expect(notified, isEmpty);
    });

    test('a notify that throws or fails never fails the send', () async {
      onNotify = (_) => throw Exception('boom');
      expect(
        await repo().send('m1', 'c1', 'hello'),
        isA<Success<MessageReceipt>>(),
      );
      onNotify = (_) => Future<void>.error(Exception('boom'));
      expect(
        await repo().send('m1', 'c1', 'hello'),
        isA<Success<MessageReceipt>>(),
      );
      await Future<void>.delayed(Duration.zero);
      expect(notified, ['m9', 'm9']);
    });
  });
}
