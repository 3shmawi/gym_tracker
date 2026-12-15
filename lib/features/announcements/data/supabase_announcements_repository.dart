import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/announcements/domain/entities/announcement.dart';
import 'package:gym_tracker/features/announcements/domain/repositories/announcements_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Calls an RPC and returns its JSON answer. The default asks Supabase;
/// tests pass answers.
typedef AnnouncementsRpc = Future<Object?> Function(
  String function,
  Map<String, Object?> params,
);

/// [AnnouncementsRepository] on `my_announcements` of
/// `0044_gym_announcements.sql`. Text never reaches logs: a reply of an
/// unexpected shape becomes a `FormatException` with a fixed message.
class SupabaseAnnouncementsRepository implements AnnouncementsRepository {
  const new(this._client, {this.rpc, this.retries = 2});

  final SupabaseClient _client;
  final AnnouncementsRpc? rpc;
  final int retries;

  @override
  Future<Result<List<Announcement>>> fetch(String gymId) => guard(() async {
    final params = {'p_gym_id': gymId};
    final override = rpc;
    final reply = override != null
        ? await override('my_announcements', params)
        : await _client.rpc<Object?>('my_announcements', params: params);
    if (reply is! Map || reply['items'] is! List) {
      throw const FormatException('unexpected announcements answer');
    }
    return (reply['items']! as List)
        .map(Announcement.tryParse)
        .whereType<Announcement>()
        .toList(growable: false);
  }, retries: retries);
}

/// No server (no Supabase values in the env file, widget tests).
class UnconfiguredAnnouncementsRepository implements AnnouncementsRepository {
  const new();

  @override
  Future<Result<List<Announcement>>> fetch(String gymId) async =>
      const Failed(NetworkFailure());
}
