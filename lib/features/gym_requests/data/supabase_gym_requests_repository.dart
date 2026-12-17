import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/member_request.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/pay_options.dart';
import 'package:gym_tracker/features/gym_requests/domain/entities/request_input.dart';
import 'package:gym_tracker/features/gym_requests/domain/repositories/gym_requests_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Calls an RPC and returns its JSON answer. The default asks Supabase;
/// tests pass answers.
typedef GymRequestsRpc = Future<Object?> Function(
  String function,
  Map<String, Object?> params,
);

/// [GymRequestsRepository] on `my_gym_pay_options`, `member_request_create`,
/// `member_request_cancel` and `my_member_requests` of
/// `0048_member_requests.sql`.
///
/// What the member types (payer, reference, reason) goes out in the RPC's
/// parameters and nowhere else: a refusal becomes a [MemberRequestFailure]
/// with a fixed word, and an answer of an unexpected shape becomes a
/// `FormatException` with a fixed message, so no cause carries a value.
/// Creating and cancelling are not retried (a retry after a lost answer
/// would hit the server's "one open request" rule and confuse the member).
class SupabaseGymRequestsRepository implements GymRequestsRepository {
  const new(this._client, {this.rpc, this.retries = 2});

  final SupabaseClient _client;
  final GymRequestsRpc? rpc;

  /// Reading is tried again this many times after a network or server error.
  final int retries;

  Future<Object?> _call(String function, Map<String, Object?> params) {
    final override = rpc;
    if (override != null) return override(function, params);
    return _client.rpc<Object?>(function, params: params);
  }

  static Map<String, Object?> _map(Object? reply) {
    if (reply is Map<String, Object?>) return reply;
    if (reply is Map) return Map<String, Object?>.from(reply);
    throw const FormatException('unexpected request answer');
  }

  /// `{ok:false, error}` becomes the matching failure; an error word this app
  /// does not know is an unexpected answer.
  static Map<String, Object?> _ok(Object? reply) {
    final map = _map(reply);
    if (map['ok'] == true) return map;
    if (map['ok'] == false) {
      final problem = MemberRequestProblem.fromWire(map['error']);
      if (problem != null) throw MemberRequestFailure(problem);
    }
    throw const FormatException('unexpected request answer');
  }

  static String _id(Map<String, Object?> map) {
    final id = map['id'];
    if (id is! String || id.isEmpty || id.length > 64) {
      throw const FormatException('unexpected request answer');
    }
    return id;
  }

  @override
  Future<Result<PayOptions>> payOptions(String gymId) => guard(() async {
    final map = _ok(await _call('my_gym_pay_options', {'p_gym_id': gymId}));
    final options = PayOptions.tryParse(map);
    if (options == null) {
      throw const FormatException('unexpected request answer');
    }
    return options;
  }, retries: retries);

  @override
  Future<Result<String>> createRenew(String gymId, RenewInput input) => guard(
    () async => _id(
      _ok(
        await _call('member_request_create', {
          'p_gym_id': gymId,
          'p_kind': 'renew',
          'p_payload': {
            'package_id': input.packageId,
            'method': input.method.name,
            'payer': input.payer,
            if (input.reference.isNotEmpty) 'reference': input.reference,
          },
        }),
      ),
    ),
    retries: 0,
  );

  @override
  Future<Result<String>> createFreeze(String gymId, {required String reason}) =>
      guard(
        () async => _id(
          _ok(
            await _call('member_request_create', {
              'p_gym_id': gymId,
              'p_kind': 'freeze',
              'p_payload': {if (reason.isNotEmpty) 'reason': reason},
            }),
          ),
        ),
        retries: 0,
      );

  @override
  Future<Result<void>> cancel(String requestId) => guard(() async {
    _ok(await _call('member_request_cancel', {'p_id': requestId}));
  }, retries: 0);

  @override
  Future<Result<List<MemberRequest>>> list(String gymId) => guard(() async {
    final reply = await _call('my_member_requests', {'p_gym_id': gymId});
    if (reply is! List) {
      throw const FormatException('unexpected request answer');
    }
    return reply
        .map(MemberRequest.tryParse)
        .whereType<MemberRequest>()
        .toList(growable: false);
  }, retries: retries);
}

/// No server (no Supabase values in the env file, widget tests).
class UnconfiguredGymRequestsRepository implements GymRequestsRepository {
  const new();

  @override
  Future<Result<PayOptions>> payOptions(String gymId) async =>
      const Failed(NetworkFailure());

  @override
  Future<Result<String>> createRenew(String gymId, RenewInput input) async =>
      const Failed(NetworkFailure());

  @override
  Future<Result<String>> createFreeze(
    String gymId, {
    required String reason,
  }) async => const Failed(NetworkFailure());

  @override
  Future<Result<void>> cancel(String requestId) async =>
      const Failed(NetworkFailure());

  @override
  Future<Result<List<MemberRequest>>> list(String gymId) async =>
      const Failed(NetworkFailure());
}
