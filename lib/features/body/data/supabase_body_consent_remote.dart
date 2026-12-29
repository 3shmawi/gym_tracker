import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/domain/entities/body_consent.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_consent_repositories.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// [BodyConsentRemote] on Supabase (migration 0080): `my_body_consent`,
/// `give_body_consent`, `withdraw_body_consent`.
class SupabaseBodyConsentRemote implements BodyConsentRemote {
  new(this._client, {this.retries = 2, this.call});

  final SupabaseClient _client;
  final int retries;

  /// Tests pass this; the default is an RPC by name.
  final Future<Object?> Function(String name, Map<String, Object?>? params)?
  call;

  static const Map<String, BodyConsentProblem> _words = {
    'consent_outdated': BodyConsentProblem.outdated,
    'consent_not_ready': BodyConsentProblem.notReady,
    'too_many_consents': BodyConsentProblem.tooMany,
    'consent_required': BodyConsentProblem.required,
    'body_required': BodyConsentProblem.required,
    'age_required': BodyConsentProblem.required,
  };

  Future<BodyConsent> _rpc(String name, Map<String, Object?>? params) async {
    try {
      final custom = call;
      return parse(
        await (custom != null
            ? custom(name, params)
            : _client.rpc<Object?>(name, params: params)),
      );
    } on PostgrestException catch (e) {
      if (e.message.contains('not_shared') || e.message == 'forbidden') {
        throw UnauthorizedFailure(e);
      }
      if (_words[e.message] case final problem?) {
        throw BodyConsentFailure(problem, e);
      }
      rethrow;
    }
  }

  static final _version = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  /// The reply of the three functions; anything else than the expected shape
  /// is a [FormatException] (never read as a yes).
  static BodyConsent parse(Object? answer) {
    const bad = FormatException('consent');
    if (answer is! Map || !answer.containsKey('version')) throw bad;
    final version = answer['version'];
    if (version != null &&
        (version is! String || !_version.hasMatch(version))) {
      throw bad;
    }
    BodyConsentChoice choice(Object? raw) {
      if (raw is! Map) throw bad;
      final agreed = raw['agreed'];
      if (agreed is! bool || !raw.containsKey('at')) throw bad;
      final at = raw['at'];
      DateTime? time;
      if (at != null) {
        time = at is String ? DateTime.tryParse(at)?.toUtc() : null;
        if (time == null) throw bad;
      }
      if (agreed && time == null) throw bad;
      return BodyConsentChoice(agreed: agreed, at: time);
    }

    final server = answer['on_server'];
    if (server is! Map) throw bad;
    int count(Object? n) => n is int && n >= 0 ? n : throw bad;

    return BodyConsent(
      version: version as String?,
      body: choice(answer['body']),
      photos: choice(answer['body_photos']),
      serverEntries: count(server['entries']),
      serverPhotos: count(server['photos']),
    );
  }

  @override
  Future<Result<BodyConsent>> load() =>
      guard(() => _rpc('my_body_consent', null), retries: retries);

  @override
  Future<Result<BodyConsent>> give(
    Set<BodyConsentKind> kinds, {
    required String version,
    required String locale,
    required bool adultOrGuardian,
  }) => guard(
    () => _rpc('give_body_consent', {
      'p_kinds': [for (final k in kinds) k.wire],
      'p_version': version,
      'p_locale': locale,
      'p_adult_or_guardian': adultOrGuardian,
    }),
    retries: retries,
  );

  @override
  Future<Result<BodyConsent>> withdraw(Set<BodyConsentKind> kinds) => guard(
    () => _rpc('withdraw_body_consent', {
      'p_kinds': [for (final k in kinds) k.wire],
    }),
    retries: retries,
  );
}

/// No backend: nothing can be agreed to, so nothing is sent.
class UnconfiguredBodyConsentRemote implements BodyConsentRemote {
  const new();

  static const _no = Failed<BodyConsent>(UnauthorizedFailure());

  @override
  Future<Result<BodyConsent>> load() async => _no;

  @override
  Future<Result<BodyConsent>> give(
    Set<BodyConsentKind> kinds, {
    required String version,
    required String locale,
    required bool adultOrGuardian,
  }) async => _no;

  @override
  Future<Result<BodyConsent>> withdraw(Set<BodyConsentKind> kinds) async => _no;
}
