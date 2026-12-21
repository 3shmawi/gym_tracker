import 'package:flutter_test/flutter_test.dart';
import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/guide/data/guide_consent_store.dart';
import 'package:gym_tracker/features/guide/data/supabase_guide_repository.dart';
import 'package:gym_tracker/features/guide/domain/entities/guide_answer.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Client extends Mock implements SupabaseClient;

class _Functions extends Mock implements FunctionsClient;

void main() {
  late _Client client;
  late _Functions functions;

  setUp(() {
    client = _Client();
    functions = _Functions();
    when(() => client.functions).thenReturn(functions);
  });

  Future<Result<GuideReply>> ask() =>
      SupabaseGuideRepository(client)
          .ask(q: 'plan', lang: 'en', screen: 'home', actions: ['changePlan']);

  void answers(Object? data) =>
      when(() => functions.invoke(any(), body: any(named: 'body')))
          .thenAnswer((_) async => FunctionResponse(data: data, status: 200));

  void throwsStatus(int status, [Object? details]) =>
      when(() => functions.invoke(any(), body: any(named: 'body')))
          .thenThrow(FunctionException(status: status, details: details));

  GuideProblem? problemOf(Result<GuideReply> r) => switch (r) {
    Failed(:final failure) when failure is GuideFailure => failure.problem,
    _ => null,
  };

  test('sends the question, language, screen and action ids', () async {
    answers({'answer': 'Open your plan.', 'action': 'changePlan'});
    final r = await ask();
    verify(
      () => functions.invoke(
        'guide',
        body: {
          'q': 'plan',
          'lang': 'en',
          'screen': 'home',
          'actions': ['changePlan'],
        },
      ),
    ).called(1);
    final reply = (r as Success<GuideReply>).value;
    expect(reply.answer, 'Open your plan.');
    expect(reply.action, 'changePlan');
    expect(reply.exerciseId, isNull);
  });

  test('a null action and exercise_id are fine', () async {
    answers({'answer': 'x', 'action': null, 'exercise_id': null});
    expect(await ask(), isA<Success<GuideReply>>());
  });

  test('a body of the wrong shape is a ValidationFailure', () async {
    for (final data in <Object?>[
      null,
      'text',
      <String, Object?>{'answer': 5},
      <String, Object?>{'answer': 'x', 'action': 3},
      <String, Object?>{'answer': 'x', 'exercise_id': <int>[]},
    ]) {
      answers(data);
      final r = await ask();
      expect((r as Failed<GuideReply>).failure, isA<ValidationFailure>());
    }
  });

  test('statuses map to problems', () async {
    throwsStatus(401);
    expect(problemOf(await ask()), GuideProblem.signedOut);
    throwsStatus(429, {'error': 'quota'});
    expect(problemOf(await ask()), GuideProblem.quota);
    throwsStatus(429, {'error': 'busy'});
    expect(problemOf(await ask()), GuideProblem.busy);
    throwsStatus(429);
    expect(problemOf(await ask()), GuideProblem.busy);
    throwsStatus(451, {'error': 'region'});
    expect(problemOf(await ask()), GuideProblem.region);
    throwsStatus(503, {'error': 'not_configured'});
    expect(problemOf(await ask()), GuideProblem.unavailable);
    throwsStatus(502);
    expect(problemOf(await ask()), GuideProblem.failed);
    throwsStatus(504);
    expect(problemOf(await ask()), GuideProblem.failed);
  });

  test('502 and 504 are not retried', () async {
    throwsStatus(504);
    await ask();
    verify(() => functions.invoke(any(), body: any(named: 'body'))).called(1);
  });

  test('another status falls back to the generic mapping', () async {
    throwsStatus(400, {'error': 'invalid_request'});
    final r = await ask();
    expect(problemOf(r), isNull);
    expect((r as Failed<GuideReply>).failure, isA<UnknownFailure>());
  });

  test('without a backend: unavailable', () async {
    final r = await const UnconfiguredGuideRepository().ask(
      q: 'a',
      lang: 'en',
      screen: 'home',
      actions: const [],
    );
    expect(problemOf(r), GuideProblem.unavailable);
  });

  group('consent store', () {
    test('never asked is null; write keeps the answer', () async {
      SharedPreferences.setMockInitialValues({});
      final store = PrefsGuideConsentStore(
        await SharedPreferences.getInstance(),
      );
      expect(store.read(), isNull);
      await store.write(allowed: true);
      expect(store.read(), isTrue);
      await store.write(allowed: false);
      expect(store.read(), isFalse);
    });

    test('the key is guide.ai_consent', () async {
      SharedPreferences.setMockInitialValues({'guide.ai_consent': true});
      final store = PrefsGuideConsentStore(
        await SharedPreferences.getInstance(),
      );
      expect(store.read(), isTrue);
    });

    test('in memory', () async {
      final store = InMemoryGuideConsentStore();
      expect(store.read(), isNull);
      await store.write(allowed: false);
      expect(store.read(), isFalse);
    });
  });
}
