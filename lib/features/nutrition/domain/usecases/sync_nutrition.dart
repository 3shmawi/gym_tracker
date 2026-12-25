import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_day.dart';
import 'package:gym_tracker/features/nutrition/domain/entities/nutrition_share.dart';
import 'package:gym_tracker/features/nutrition/domain/repositories/nutrition_repositories.dart';

/// How a run ended.
enum NutritionSyncOutcome {
  /// Everything sent and taken.
  done,

  /// No person on the account (signed out): the data stays on the phone.
  localOnly,

  /// The network failed: try again later (back-off).
  retry,

  /// The account answered something that is not a network problem.
  failed,
}

/// Takes the coach's plans and the shares, syncs own targets, sends the days
/// that may leave the phone and takes the account's days
/// (docs/features/nutrition.md → "On the phone").
class SyncNutrition {
  const new({
    required this._remote,
    required this._queue,
    required this._backupOn,
  });

  final NutritionRemote _remote;
  final NutritionQueue _queue;
  final bool Function() _backupOn;

  static const uploadChunk = 100;
  static const pullPage = 200;

  /// More pages than this in one run means something is wrong; the next run
  /// goes on from the cursor.
  static const maxPages = 200;

  Future<NutritionSyncOutcome> call() async {
    final person = await _remote.personId();
    switch (person) {
      case Failed(:final failure):
        return _outcome(failure);
      case Success(:final value):
        await _queue.startFor(value);
    }
    final plans = await _remote.coachPlans();
    if (plans case Failed(:final failure)) return _outcome(failure);
    final revision = _queue.shareRevision;
    final shared = await _remote.myShares();
    if (shared case Failed(:final failure)) return _outcome(failure);
    final shares = (shared as Success<List<NutritionShare>>).value;
    await _queue.replaceCoachPlans(
      (plans as Success<List<RemoteCoachPlan>>).value,
    );
    await _queue.replaceShares(shares, revision: revision);

    // Own targets the account can't take don't hold the days back.
    final own = await _ownTargets();
    if (own == NutritionSyncOutcome.retry ||
        own == NutritionSyncOutcome.localOnly) {
      return own!;
    }
    return await _upload(shares) ??
        await _pull() ??
        own ??
        NutritionSyncOutcome.done;
  }

  NutritionSyncOutcome _outcome(AppFailure failure) => switch (failure) {
    UnauthorizedFailure() => NutritionSyncOutcome.localOnly,
    _ when failure.isRetryable => NutritionSyncOutcome.retry,
    _ => NutritionSyncOutcome.failed,
  };

  // --- Own targets. They leave the phone only with backup on. ---

  /// Null when in step.
  Future<NutritionSyncOutcome?> _ownTargets() async {
    final local = await _queue.ownTargets();
    final backup = _backupOn();
    if (!backup && local != null) return null;
    if (backup && local != null && local.pending) return await _sendOwn(local);
    switch (await _remote.ownTargets()) {
      case Failed(:final failure):
        return _outcome(failure);
      case Success(value: final account):
        if (account == null) {
          if (local != null && local.version > 0) {
            await _queue.requeueOwnTargets();
          }
        } else if (local == null || account.version != local.version) {
          await _queue.takeOwnTargets(account);
        }
        return null;
    }
  }

  Future<NutritionSyncOutcome?> _sendOwn(LocalOwnTargets local) async {
    var base = local.version;
    for (var attempt = 0; attempt < 2; attempt++) {
      switch (await _remote.saveOwnTargets(base, local.targets)) {
        case Failed(:final failure):
          return _outcome(failure);
        case Success(value: OwnTargetsStored(:final version)):
          await _queue.markOwnSynced(local.editedAt, version);
          return null;
        case Success(value: OwnTargetsChanged()):
          switch (await _remote.ownTargets()) {
            case Failed(:final failure):
              return _outcome(failure);
            case Success(value: final account):
              if (account != null &&
                  !local.editedAt.isAfter(account.updatedAt)) {
                await _queue.takeOwnTargets(account, replacing: local.editedAt);
                return null;
              }
              base = account?.version ?? 0;
          }
      }
    }
    // Changed twice: another phone is writing. Later.
    return NutritionSyncOutcome.retry;
  }

  // --- Days ---

  /// The privacy rule: with backup on every day may leave; with backup off
  /// only a shared coach's days, from the day sharing started. Own days never.
  bool _mayLeave(NutritionDay day, Map<String, String> since) {
    if (_backupOn()) return true;
    final membership = day.membershipId;
    if (membership == null) return false;
    final from = since[membership];
    return from != null && day.day.compareTo(from) >= 0;
  }

  /// Null when all sent.
  Future<NutritionSyncOutcome?> _upload(List<NutritionShare> shares) async {
    final since = {for (final s in shares) s.membershipId: s.since};
    final waiting = await _queue.pending();
    final allowed = [
      for (final day in waiting)
        if (_mayLeave(day, since)) day,
    ];
    var readAgain = false;
    for (var i = 0; i < allowed.length; i += uploadChunk) {
      // Asked again right before sending: backup or a share may have been
      // turned off.
      final now = {
        for (final s in await _queue.shares()) s.membershipId: s.since,
      };
      final batch = [
        for (final day in allowed.skip(i).take(uploadChunk))
          if (_mayLeave(day, since) && _mayLeave(day, now)) day,
      ];
      if (batch.isEmpty) continue;
      switch (await _remote.saveDays(batch)) {
        case Failed(:final failure):
          return _outcome(failure);
        case Success(:final value):
          var progress = 0;
          for (var j = 0; j < batch.length && j < value.length; j++) {
            final day = batch[j];
            switch (value[j].result) {
              case NutritionDayResult.stored:
                await _queue.markSynced(
                  day.membershipId,
                  day.day,
                  day.updatedAt,
                );
              case NutritionDayResult.newer:
                await _queue.markSynced(
                  day.membershipId,
                  day.day,
                  day.updatedAt,
                );
                readAgain = true;
              case NutritionDayResult.refused:
                await _queue.markProblem(
                  day.membershipId,
                  day.day,
                  day.updatedAt,
                  value[j].reason ?? 'refused',
                );
              case null:
                continue;
            }
            progress++;
          }
          // An answer that settles nothing: stop, don't go on asking.
          if (progress == 0) return NutritionSyncOutcome.failed;
      }
    }
    // The account's later answer may be behind the cursor (it was skipped
    // while this one waited): read from the start.
    if (readAgain) await _queue.setPullCursor(null);
    return null;
  }

  /// Null when caught up.
  Future<NutritionSyncOutcome?> _pull() async {
    var cursor = await _queue.pullCursor();
    for (var i = 0; i < maxPages; i++) {
      switch (await _remote.pullDays(cursor)) {
        case Failed(:final failure):
          return _outcome(failure);
        case Success(:final value):
          if (value.rows.isNotEmpty) await _queue.applyRemote(value.rows);
          if (value.lastSeq > cursor) {
            cursor = value.lastSeq;
            await _queue.setPullCursor(cursor);
          }
          if (value.received < pullPage) return null;
      }
    }
    return null;
  }
}
