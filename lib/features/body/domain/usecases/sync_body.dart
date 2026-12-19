import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/core/network/result.dart';
import 'package:gym_tracker/features/body/domain/repositories/body_repositories.dart';

/// How a run ended.
enum BodySyncOutcome {
  /// Everything sent and taken.
  done,

  /// No person on the account (signed out): the data stays on the phone.
  localOnly,

  /// The network failed: try again later (back-off).
  retry,

  /// The account answered something that is not a network problem.
  failed,
}

/// Sends the entries that wait, and takes the account's changes
/// (docs/features/body_progress.md → "On the phone").
class SyncBody {
  const new({
    required this._remote,
    required this._repo,
    required this._queue,
    required this._backupOn,
  });

  final BodyRemote _remote;
  final BodyRepository _repo;
  final BodyQueue _queue;
  final bool Function() _backupOn;

  static const uploadChunk = 100;
  static const pullPage = 200;

  /// More pages than this in one run (40,000 rows) means something is wrong;
  /// the next run goes on from the cursor.
  static const maxPages = 200;

  Future<BodySyncOutcome> call() async {
    final shares = await _remote.myShares();
    switch (shares) {
      case Failed(:final failure):
        return _outcome(failure);
      case Success(:final value):
        await _queue.setCachedShares(value);
        if (_backupOn() || value.isNotEmpty) {
          final up = await _upload();
          if (up != null) return up;
        }
    }
    return await _pull() ?? BodySyncOutcome.done;
  }

  BodySyncOutcome _outcome(AppFailure failure) => switch (failure) {
    UnauthorizedFailure() => BodySyncOutcome.localOnly,
    _ when failure.isRetryable => BodySyncOutcome.retry,
    _ => BodySyncOutcome.failed,
  };

  /// Null when all sent.
  Future<BodySyncOutcome?> _upload() async {
    while (true) {
      final batch = await _queue.pending(uploadChunk);
      if (batch.isEmpty) return null;
      final saved = await _remote.saveEntries(batch);
      switch (saved) {
        case Failed(:final failure):
          return _outcome(failure);
        case Success(:final value):
          var progress = 0;
          for (final entry in batch) {
            if (value.stored.contains(entry.id) ||
                value.deleted.contains(entry.id)) {
              await _queue.markSynced(entry.id, entry.updatedAt);
              progress++;
            } else if (value.refused[entry.id] case final reason?) {
              await _queue.markProblem(entry.id, reason);
              progress++;
            }
          }
          // An answer that settles nothing would loop for ever.
          if (progress == 0) return BodySyncOutcome.failed;
      }
    }
  }

  /// Null when caught up.
  Future<BodySyncOutcome?> _pull() async {
    var cursor = await _queue.pullCursor();
    for (var i = 0; i < maxPages; i++) {
      final page = await _remote.pull(cursor);
      switch (page) {
        case Failed(:final failure):
          return _outcome(failure);
        case Success(:final value):
          if (value.rows.isNotEmpty) {
            final applied = await _repo.applyRemote(value.rows);
            if (applied case Failed(:final failure)) return _outcome(failure);
          }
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
