import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/gym/domain/entities/checkin.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_fee.dart';
import 'package:gym_tracker/features/gym/domain/entities/coaching.dart';
import 'package:gym_tracker/features/gym/domain/entities/invite_code.dart';
import 'package:gym_tracker/features/gym/domain/entities/membership.dart';
import 'package:gym_tracker/features/gym/domain/repositories/gym_repository.dart';
import 'package:gym_tracker/features/gym/domain/repositories/install_id_store.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Calls an RPC and returns its JSON answer. The default asks Supabase;
/// tests pass answers.
typedef GymRpc = Future<Object?> Function(
  String function,
  Map<String, Object?> params,
);

/// [GymRepository] on Supabase (docs/features/gym_accounts_backend.md).
///
/// A phone with no session signs in anonymously first (`signInAnonymously`),
/// then calls the `redeem_invite` Edge Function with the code and its install
/// id. Neither the code nor the install id is ever logged.
class SupabaseGymRepository implements GymRepository {
  const new(
    this._client,
    this._installId, {
    this.captchaToken,
    this.membershipRows,
    this.rpc,
    this.checkinRows,
    this.retries = 2,
  });

  final SupabaseClient _client;
  final InstallIdStore _installId;

  /// The seam for Cloudflare Turnstile (required before shipping, decision
  /// §16): returns the token for the anonymous sign-in. Null for now.
  final Future<String?> Function()? captchaToken;

  /// Reads the `memberships` rows; the default asks Supabase. Tests pass rows.
  final Future<List<Map<String, Object?>>> Function()? membershipRows;

  /// Calls the person's RPCs; the default asks Supabase. Tests pass answers.
  final GymRpc? rpc;

  /// Reads the person's own `coach_checkins` rows for a membership (the
  /// newest weeks, at most `limit`); the default asks Supabase. Tests pass
  /// rows.
  final Future<List<Map<String, Object?>>> Function(
    String membershipId,
    int limit,
  )?
  checkinRows;

  /// Network and server errors are tried again this many times.
  final int retries;

  @override
  Future<Result<RedeemOutcome>> redeem(InviteCode code) =>
      guard(() => _redeem(code, retried: false), retries: retries);

  Future<RedeemOutcome> _redeem(
    InviteCode code, {
    required bool retried,
  }) async {
    await _ensureSession();
    final installId = await _installId.get();
    final Object? data;
    final int status;
    try {
      final response = await _client.functions.invoke(
        'redeem_invite',
        body: {'code': code.value, 'install_id': installId},
      );
      data = response.data;
      status = response.status;
    } on FunctionException catch (error) {
      // A stored anonymous session the server no longer knows (the account
      // was deleted): start over once with a fresh one. A permanent (email)
      // session is never replaced silently.
      if (error.status == 401 && !retried && _isAnonymous) {
        await _client.auth.signOut();
        return await _redeem(code, retried: true);
      }
      throw inviteFailureFor(error) ?? error;
    }
    if (data is! Map<String, Object?> || data['ok'] != true) {
      throw const FormatException('unexpected redeem answer');
    }
    // 202: a coach link sent a request. Anything else that is ok is a join.
    if (status == 202 || data['requested'] == true) {
      return CoachRequested(CoachRequest.fromJson(data));
    }
    return Joined(JoinedGym.fromJson(data));
  }

  bool get _isAnonymous => _client.auth.currentUser?.isAnonymous ?? false;

  Future<void> _ensureSession() async {
    if (_client.auth.currentSession != null) return;
    await _client.auth.signInAnonymously(
      captchaToken: await captchaToken?.call(),
    );
  }

  /// The failure for an `redeem_invite` answer, or null when the status says
  /// nothing about the code (401, 5xx, no connection): those stay generic.
  static AppFailure? inviteFailureFor(FunctionException error) {
    final details = error.details;
    final reason = details is Map ? details['error'] : null;
    return switch (error.status) {
      400 || 404 => InviteFailure(InviteProblem.invalid, error),
      410 => InviteFailure(InviteProblem.expired, error),
      409 when reason == 'requests_full' => CoachRequestFailure(
        CoachRequestProblem.requestsFull,
        error,
      ),
      409 => InviteFailure(
        reason == 'conflict' ? InviteProblem.conflict : InviteProblem.used,
        error,
      ),
      429 when reason == 'too_many_requests' => CoachRequestFailure(
        CoachRequestProblem.tooManyRequests,
        error,
      ),
      429 => InviteFailure(InviteProblem.throttled, error),
      _ => null,
    };
  }

  /// Own rows only: row level security decides what comes back. `*` is
  /// avoided so a new column never reaches the phone by accident.
  @override
  Future<Result<List<Membership>>> loadMemberships() => guard(() async {
    if (_client.auth.currentSession == null) return const <Membership>[];
    final rows = await (membershipRows ?? _fetchRows)();
    return [for (final row in rows) Membership.fromJson(row)];
  }, retries: retries);

  Future<List<Map<String, Object?>>> _fetchRows() async {
    final rows = await _client
        .from('memberships')
        .select(
          'id, role, status, display_name, ended_at, can_edit_targets, '
          'can_edit_plan, can_build_own_plan, '
          'gyms(id, name, kind, history_after_end, brand_color, logo_path, '
          'logo_updated_at)',
        )
        .order('joined_at');
    return [for (final row in rows) Map<String, Object?>.from(row)];
  }

  Future<Object?> _call(String function, Map<String, Object?> params) {
    final override = rpc;
    if (override != null) return override(function, params);
    return _client.rpc<Object?>(function, params: params);
  }

  /// The RPC's answer as a map; `{ok:false, error}` becomes a failure: an
  /// unknown or missing request or membership is a `NotFoundFailure`, a bad
  /// name a `ValidationFailure`. [tolerate] lists error words that are fine
  /// (an answer already given).
  Map<String, Object?> _answer(
    Object? reply, {
    Set<String> tolerate = const {},
  }) {
    final map = reply is Map ? Map<String, Object?>.from(reply) : null;
    if (map == null) throw const FormatException('unexpected coaching answer');
    if (map['ok'] == true) return map;
    final error = map['error'];
    if (map['ok'] == false && error is String) {
      if (tolerate.contains(error)) return map;
      throw switch (error) {
        'not_found' || 'not_coach' => const NotFoundFailure(),
        'bad_name' || 'invalid' => const ValidationFailure(),
        _ => const FormatException('unexpected coaching answer'),
      };
    }
    throw const FormatException('unexpected coaching answer');
  }

  @override
  Future<Result<void>> setCoachRequestName(String requestId, String name) =>
      guard(() async {
        _answer(
          await _call('set_coach_request_name', {
            'p_request': requestId,
            'p_name': name,
          }),
          tolerate: const {'already_decided'},
        );
      }, retries: retries);

  @override
  Future<Result<List<CoachJoinRequest>>> loadCoachRequests() => guard(() async {
    if (_client.auth.currentSession == null) return const <CoachJoinRequest>[];
    final reply = await _call('my_coach_join_requests', const {});
    if (reply is! List) throw const FormatException('unexpected requests');
    return [
      for (final row in reply)
        if (row is Map)
          CoachJoinRequest.fromJson(Map<String, Object?>.from(row)),
    ];
  }, retries: retries);

  @override
  Future<Result<void>> cancelCoachRequest(String requestId) => guard(() async {
    _answer(
      await _call('cancel_coach_join_request', {'p_request': requestId}),
      tolerate: const {'already_decided'},
    );
  }, retries: retries);

  @override
  Future<Result<CoachingInfo>> loadCoaching(String membershipId) =>
      guard(() async {
        final map = _answer(
          await _call('my_coaching', {'p_membership': membershipId}),
        );
        return CoachingInfo.fromJson(map);
      }, retries: retries);

  @override
  Future<Result<void>> setCoachSharing(
    String membershipId, {
    required bool on,
  }) => guard(() async {
    _answer(
      await _call('set_coach_sharing', {
        'p_membership': membershipId,
        'p_on': on,
      }),
    );
  }, retries: retries);

  @override
  Future<Result<void>> leave(String membershipId) => guard(() async {
    await _call('leave_gym', {'p_membership_id': membershipId});
  }, retries: retries);

  /// The columns of a check-in the phone reads, by name: a new column never
  /// reaches the phone by accident, and the numbers copied from a measurement
  /// (`body`) never do at all.
  static const _checkinColumns =
      'id, week_start, submitted_at, mood, energy, sleep, hunger, adherence, '
      'notes, entry_id, photo_ids, coach_reply, replied_at, nutrition';

  @override
  Future<Result<CheckinState>> loadCheckinState(String membershipId) =>
      guard(() async {
        final map = _checkinAnswer(
          await _call('my_checkin_state', {'p_membership': membershipId}),
        );
        return CheckinState.fromJson(map);
      }, retries: retries);

  @override
  Future<Result<CoachFeeStatus?>> loadCoachFee(String membershipId) =>
      guard(() async {
        final map = _checkinAnswer(
          await _call('my_coach_fee', {'p_membership': membershipId}),
        );
        return CoachFeeStatus.fromJson(map);
      }, retries: retries);

  @override
  Future<Result<List<Checkin>>> loadCheckins(
    String membershipId, {
    int limit = 12,
  }) => guard(() async {
    final cap = limit.clamp(1, 52);
    final rows = await (checkinRows ?? _fetchCheckins)(membershipId, cap);
    // A row that doesn't read right is left out, never shown half.
    return [for (final row in rows) ?Checkin.tryFromJson(row)];
  }, retries: retries);

  Future<List<Map<String, Object?>>> _fetchCheckins(
    String membershipId,
    int limit,
  ) async {
    final rows = await _client
        .from('coach_checkins')
        .select(_checkinColumns)
        .eq('membership_id', membershipId)
        .order('week_start', ascending: false)
        .limit(limit);
    return [for (final row in rows) Map<String, Object?>.from(row)];
  }

  @override
  Future<Result<CheckinReceipt>> submitCheckin(
    String membershipId,
    CheckinDraft draft,
  ) => guard(() async {
    if (!draft.isValid) throw const ValidationFailure();
    final map = _checkinAnswer(
      await _call('submit_checkin', {
        'p_membership': membershipId,
        'p_payload': draft.toPayload(),
      }),
    );
    final id = map['id'];
    if (id is! String || id.isEmpty) {
      throw const FormatException('check-in answer without id');
    }
    return CheckinReceipt(id: id);
  }, retries: retries);

  @override
  Future<Result<void>> removeCheckinNutrition(String checkinId) =>
      guard(() async {
        _checkinAnswer(
          await _call('stop_sharing_checkin', {
            'p_checkin': checkinId,
            'p_what': 'nutrition',
          }),
        );
      }, retries: retries);

  @override
  Future<Result<void>> stopSharingCheckin(
    String checkinId, {
    required bool withPhotos,
  }) => guard(() async {
    _checkinAnswer(
      await _call('stop_sharing_checkin', {
        'p_checkin': checkinId,
        'p_what': withPhotos ? 'all' : 'body',
      }),
    );
  }, retries: retries);

  /// Like [_answer], with the check-in words: `closed`, `too_many` and
  /// `invalid_entry` are failures the screen explains; `invalid` (and
  /// `invalid_photos`) a validation failure; `not_found` a missing one.
  Map<String, Object?> _checkinAnswer(Object? reply) {
    final map = reply is Map ? Map<String, Object?>.from(reply) : null;
    if (map == null) throw const FormatException('unexpected check-in answer');
    if (map['ok'] == true) return map;
    final error = map['error'];
    if (map['ok'] == false && error is String) {
      final problem = CheckinProblem.fromWire(error);
      if (problem != null) throw CheckinFailure(problem);
      throw switch (error) {
        'not_found' => const NotFoundFailure(),
        'invalid' || 'invalid_photos' => const ValidationFailure(),
        _ => const FormatException('unexpected check-in answer'),
      };
    }
    throw const FormatException('unexpected check-in answer');
  }
}
