import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/data/supabase_body_consent_remote.dart';
import 'package:gym_tracker/features/body/domain/entities/body_consent.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../helpers.dart';

Map<String, Object?> _reply() => {
  'version': '2026-12-29',
  'body': {'agreed': true, 'at': '2026-12-29T10:00:00.5+00:00'},
  'body_photos': {'agreed': false, 'at': null},
  'on_server': {'entries': 2, 'photos': 0},
};

void main() {
  SupabaseBodyConsentRemote remote(
    Future<Object?> Function(String, Map<String, Object?>?) call,
  ) => SupabaseBodyConsentRemote(
    SupabaseClient('http://localhost', 'key'),
    retries: 0,
    call: call,
  );

  test('the three functions and their parameters', () async {
    final calls = <(String, Map<String, Object?>?)>[];
    final api = remote((name, params) async {
      calls.add((name, params));
      return _reply();
    });
    final state = ok(await api.load());
    expect(state.body.agreed, isTrue);
    expect(state.photos.answered, isFalse);
    expect(state.serverEntries, 2);
    await api.give(
      {BodyConsentKind.body, BodyConsentKind.photos},
      version: '2026-12-29',
      locale: 'ar',
      adultOrGuardian: true,
    );
    await api.withdraw({BodyConsentKind.photos});
    expect(calls.map((c) => c.$1), [
      'my_body_consent',
      'give_body_consent',
      'withdraw_body_consent',
    ]);
    expect(calls[1].$2, {
      'p_kinds': ['body', 'body_photos'],
      'p_version': '2026-12-29',
      'p_locale': 'ar',
      'p_adult_or_guardian': true,
    });
    expect(calls[2].$2, {
      'p_kinds': ['body_photos'],
    });
  });

  test('an unexpected shape is a failure, never a yes', () async {
    final hostile = <Object?>[
      null,
      'yes',
      <Object?>[],
      <String, Object?>{},
      _reply()..remove('version'),
      _reply()..['version'] = "'; drop table x;--",
      _reply()..['body'] = {'agreed': 'true', 'at': null},
      _reply()..['body'] = {'agreed': true, 'at': null},
      _reply()..['body'] = {'agreed': true, 'at': 'soon'},
      _reply()..['body'] = {'agreed': false},
      _reply()..remove('body_photos'),
      _reply()..['on_server'] = {'entries': -1, 'photos': 0},
      _reply()..['on_server'] = {'entries': '1', 'photos': 0},
    ];
    for (final answer in hostile) {
      final result = await remote((_, _) async => answer).load();
      expect(result, isA<Failed<BodyConsent>>(), reason: '$answer');
    }
  });

  test('the server words', () async {
    for (final (word, problem) in [
      ('consent_outdated', BodyConsentProblem.outdated),
      ('consent_not_ready', BodyConsentProblem.notReady),
      ('too_many_consents', BodyConsentProblem.tooMany),
      ('body_required', BodyConsentProblem.required),
      ('age_required', BodyConsentProblem.required),
    ]) {
      final result = await remote(
        (_, _) async => throw PostgrestException(message: word, code: '22023'),
      ).load();
      final failure = (result as Failed<BodyConsent>).failure;
      expect((failure as BodyConsentFailure).problem, problem, reason: word);
    }
    final forbidden = await remote(
      (_, _) async =>
          throw const PostgrestException(message: 'forbidden', code: '42501'),
    ).load();
    expect(
      (forbidden as Failed<BodyConsent>).failure,
      isA<UnauthorizedFailure>(),
    );
  });
}
