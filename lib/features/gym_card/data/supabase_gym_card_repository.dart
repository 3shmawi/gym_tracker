import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/checkin_code.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/checkin_result.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/gym_card.dart';
import 'package:gym_tracker/features/gym_card/domain/entities/link_code.dart';
import 'package:gym_tracker/features/gym_card/domain/repositories/gym_card_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Calls an RPC and returns its JSON answer. The default asks Supabase;
/// tests pass answers.
typedef GymCardRpc = Future<Object?> Function(
  String function,
  Map<String, Object?> params,
);

/// [GymCardRepository] on the RPCs of `0039_gym_card_links.sql`
/// (docs/designs/gym_desk.md §6.14).
///
/// Codes, names and barcodes are never logged: a refusal becomes a
/// [GymCardFailure] with a fixed word, and an answer of an unexpected shape
/// becomes a `FormatException` with a fixed message (no cause carries the
/// reply). Link and check-in are not retried: every attempt counts toward
/// the server's throttle.
class SupabaseGymCardRepository implements GymCardRepository {
  const new(this._client, {this.rpc, this.retries = 2});

  final SupabaseClient _client;
  final GymCardRpc? rpc;

  /// Reading the card and unlinking are tried again this many times after a
  /// network or server error.
  final int retries;

  Future<Object?> _call(String function, Map<String, Object?> params) {
    final override = rpc;
    if (override != null) return override(function, params);
    return _client.rpc<Object?>(function, params: params);
  }

  /// The reply as a map, or a `FormatException`.
  static Map<String, Object?> _map(Object? reply) {
    if (reply is Map<String, Object?>) return reply;
    if (reply is Map) return Map<String, Object?>.from(reply);
    throw const FormatException('unexpected gym card answer');
  }

  /// `{ok:false, error}` becomes the matching failure; an error word this app
  /// does not know is an unexpected answer.
  static Map<String, Object?> _ok(Object? reply) {
    final map = _map(reply);
    if (map['ok'] == true) return map;
    if (map['ok'] == false) {
      final problem = GymCardProblem.fromWire(map['error']);
      if (problem != null) throw GymCardFailure(problem);
    }
    throw const FormatException('unexpected gym card answer');
  }

  @override
  Future<Result<LinkedGym>> link(LinkCode code) => guard(() async {
    final map = _ok(await _call('link_gym_card', {'p_code': code.value}));
    final id = map['gym_id'];
    final name = map['gym_name'];
    if (id is! String || id.isEmpty || id.length > 64) {
      throw const FormatException('unexpected gym card answer');
    }
    return LinkedGym(
      gymId: id,
      gymName: GymCard.clean(name, maxRunes: 80) ?? '',
    );
  }, retries: 0);

  @override
  Future<Result<bool>> unlink(String gymId) => guard(() async {
    final reply = await _call('unlink_gym_card', {'p_gym_id': gymId});
    if (reply is! bool) {
      throw const FormatException('unexpected gym card answer');
    }
    return reply;
  }, retries: retries);

  @override
  Future<Result<GymCard?>> fetch(String gymId) => guard(() async {
    final map = _map(await _call('my_gym_card', {'p_gym_id': gymId}));
    if (map['linked'] != true) return null;
    return GymCard.fromJson(map);
  }, retries: retries);

  @override
  Future<Result<CheckinResult>> checkIn(CheckinCode code) => guard(
    () async => CheckinResult.fromJson(
      _ok(await _call('checkin_request', {'p_code': code.value})),
    ),
    retries: 0,
  );
}
