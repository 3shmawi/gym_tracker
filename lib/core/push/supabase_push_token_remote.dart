import 'package:gym_tracker/core/push/push_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Calls an RPC and returns its JSON answer. The default asks Supabase;
/// tests pass answers.
typedef PushTokenRpc = Future<Object?> Function(
  String function,
  Map<String, Object?> params,
);

/// [PushTokenRemote] on `push_token_save` and `push_token_delete` of
/// `0045_push_tokens.sql`. The registration id is never logged: a failure is
/// `false` (save) or a fixed-text exception (delete).
class SupabasePushTokenRemote implements PushTokenRemote {
  const new(this._client, {this.rpc});

  final SupabaseClient _client;
  final PushTokenRpc? rpc;

  Future<Object?> _call(String function, Map<String, Object?> params) {
    final override = rpc;
    if (override != null) return override(function, params);
    return _client.rpc<Object?>(function, params: params);
  }

  @override
  Future<bool> save({
    required String token,
    required String platform,
    required String lang,
  }) async {
    try {
      final reply = await _call('push_token_save', {
        'p_token': token,
        'p_platform': platform,
        'p_lang': lang,
      });
      return reply is Map && reply['ok'] == true;
    } on Object {
      return false;
    }
  }

  @override
  Future<void> delete(String token) async {
    final reply = await _call('push_token_delete', {'p_token': token});
    if (reply is! Map || reply['ok'] != true) {
      throw const FormatException('push token was not deleted');
    }
  }
}

/// No server (no Supabase values in the env file, widget tests).
class UnconfiguredPushTokenRemote implements PushTokenRemote {
  const new();

  @override
  Future<bool> save({
    required String token,
    required String platform,
    required String lang,
  }) async => false;

  @override
  Future<void> delete(String token) async {
    throw const FormatException('no backend');
  }
}
