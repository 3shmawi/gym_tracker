import 'package:gym_tracker/core/network/app_failure.dart';
import 'package:gym_tracker/features/gym/domain/entities/coach_message.dart';
import 'package:gym_tracker/features/gym/domain/repositories/coach_messages_repository.dart';
import 'package:sqflite/sqflite.dart';

/// [CoachMessageStore] on the phone's database (`coach_message_cache` and
/// `coach_message_outbox`, schema version 4). These rows hold message text:
/// the file is the app's private one (not in a backup folder), the rows go on
/// sign-out and on account deletion ([clearAll]), and no error says what is in
/// them.
class SqliteCoachMessageStore implements CoachMessageStore {
  const new(this._db);

  final Database _db;

  static const cacheSize = 50;
  static const cacheTable = 'coach_message_cache';
  static const outboxTable = 'coach_message_outbox';

  /// Creates both tables; safe to run again (the schema step and a new file).
  static Future<void> createTables(DatabaseExecutor db) async {
    await db.execute('''
CREATE TABLE IF NOT EXISTS $cacheTable(
  membership_id TEXT NOT NULL,
  id TEXT NOT NULL,
  from_coach INTEGER NOT NULL,
  mine INTEGER NOT NULL,
  body TEXT,
  deleted INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (membership_id, id)
)''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS coach_message_cache_by_time '
      'ON $cacheTable(membership_id, created_at)',
    );
    await db.execute('''
CREATE TABLE IF NOT EXISTS $outboxTable(
  client_id TEXT PRIMARY KEY,
  membership_id TEXT NOT NULL,
  body TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  state TEXT NOT NULL,
  problem TEXT
)''');
  }

  @override
  Future<List<CoachMessage>> cached(String membershipId) async {
    final rows = await _db.query(
      cacheTable,
      where: 'membership_id = ?',
      whereArgs: [membershipId],
      orderBy: 'created_at DESC, id DESC',
      limit: cacheSize,
    );
    return [
      for (final row in rows)
        CoachMessage(
          id: row['id']! as String,
          mine: row['mine'] == 1,
          fromCoach: row['from_coach'] == 1,
          body: row['body'] as String?,
          deleted: row['deleted'] == 1,
          createdAt: DateTime.fromMicrosecondsSinceEpoch(
            row['created_at']! as int,
            isUtc: true,
          ),
        ),
    ];
  }

  @override
  Future<void> replaceCache(
    String membershipId,
    List<CoachMessage> newestFirst,
  ) => _db.transaction((txn) async {
    await txn.delete(
      cacheTable,
      where: 'membership_id = ?',
      whereArgs: [membershipId],
    );
    for (final m in newestFirst.take(cacheSize)) {
      await txn.insert(cacheTable, {
        'membership_id': membershipId,
        'id': m.id,
        'from_coach': m.fromCoach ? 1 : 0,
        'mine': m.mine ? 1 : 0,
        'body': m.body,
        'deleted': m.deleted ? 1 : 0,
        'created_at': m.createdAt.toUtc().microsecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  });

  @override
  Future<List<OutboxMessage>> outbox({String? membershipId}) async {
    final rows = await _db.query(
      outboxTable,
      where: membershipId == null ? null : 'membership_id = ?',
      whereArgs: membershipId == null ? null : [membershipId],
      orderBy: 'created_at, client_id',
    );
    return [
      for (final row in rows)
        OutboxMessage(
          clientId: row['client_id']! as String,
          membershipId: row['membership_id']! as String,
          body: row['body']! as String,
          createdAt: DateTime.fromMicrosecondsSinceEpoch(
            row['created_at']! as int,
            isUtc: true,
          ),
          state: row['state'] == 'failed'
              ? OutboxState.failed
              : OutboxState.pending,
          problem: MessageProblem.fromWire(row['problem']),
        ),
    ];
  }

  @override
  Future<void> enqueue(OutboxMessage message) async {
    await _db.insert(outboxTable, {
      'client_id': message.clientId,
      'membership_id': message.membershipId,
      'body': message.body,
      'created_at': message.createdAt.toUtc().microsecondsSinceEpoch,
      'state': message.failed ? 'failed' : 'pending',
      'problem': message.problem?.wire,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> remove(String clientId) async {
    await _db.delete(
      outboxTable,
      where: 'client_id = ?',
      whereArgs: [clientId],
    );
  }

  @override
  Future<void> markFailed(String clientId, MessageProblem problem) async {
    await _db.update(
      outboxTable,
      {'state': 'failed', 'problem': problem.wire},
      where: 'client_id = ?',
      whereArgs: [clientId],
    );
  }

  @override
  Future<void> markPending(String clientId) async {
    await _db.update(
      outboxTable,
      {'state': 'pending', 'problem': null},
      where: 'client_id = ?',
      whereArgs: [clientId],
    );
  }

  @override
  Future<void> clearAll() async {
    await _db.transaction((txn) async {
      await txn.delete(cacheTable);
      await txn.delete(outboxTable);
    });
  }
}
