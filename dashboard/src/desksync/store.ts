// DeskStore: the desk's local writes. Every business write is ONE database
// transaction holding the rows, the outbox ops (with their hash chain) and
// the new chain tip (docs/designs/gym_desk.md §6.3, §6.5).
import { GENESIS, opHash } from '@desk-shared/hash';
import { TABLES, validateTx } from '@desk-shared/rules';
import type { DeskDb, Param, Stmt } from './db';
import { isReadOnlyMeta, READ_ONLY_META_KEYS } from './deskState';
import { uuidv7 } from './ids';

export type Row = Record<string, unknown>;

export interface WriteOp {
  table: string;
  action: 'insert' | 'update';
  row: Row;
}

export interface PendingOp {
  seq: number;
  tx_id: string;
  table: string;
  action: string;
  row: Row;
  prev_hash: string;
  hash: string;
}

export interface PendingTx {
  tx_id: string;
  ops: PendingOp[];
}

/** One tx's answer from `push`. */
export interface TxResult {
  tx_id: string;
  status: string;
  code?: string | undefined;
}

/** How the desk dealt with a check-in request: a check-in was written, the member was already in that day, or it cannot be recorded. */
export type RequestOutcome = 'recorded' | 'already' | 'skipped';

/** How the desk dealt with an accepted member request: applied, already there, or could not be applied (`applyFail` is the code sent to the server). */
export type MemberRequestOutcome = 'applied' | 'already' | 'failed';

/** The desk's own mark on a pulled request, written in the same transaction as the rows it records. */
export type HandledMark =
  | { table?: 'checkin_requests'; requestId: string; outcome: RequestOutcome }
  | { table: 'member_requests'; requestId: string; outcome: MemberRequestOutcome; applyFail?: string };

export interface PulledRow {
  table: string;
  row: Row;
}

/** A tx the rules refuse; nothing was written. `code` is an Appendix B code. */
export class DeskRuleError extends Error {
  readonly code: string;
  constructor(code: string) {
    super(code);
    this.name = 'DeskRuleError';
    this.code = code;
  }
}

const COMMON = ['id', 'created_at', 'staff_id', 'tx_id'] as const;

/**
 * Tables the SERVER owns (docs/designs/gym_desk.md §6.14): they arrive through
 * `pull` and are kept in local read-only tables. The desk never writes an op for
 * them, so they are not in the shared `TABLES`. The listed columns are the only
 * ones a pulled row may set; `handled_at` and `outcome` of a request are the
 * desk's own marks and are never overwritten by a pull.
 */
export const SERVER_OWNED: Readonly<Record<string, ReadonlySet<string>>> = {
  desk_customer_links: new Set(['id', 'customer_id', 'linked_at', 'unlinked_at']),
  checkin_requests: new Set(['id', 'customer_id', 'at', 'business_date', 'hint', 'status', 'recorded_at']),
  // Member requests (docs/designs/member_requests.md): `handled_at`, `outcome` and `apply_fail` are the desk's own.
  member_requests: new Set([
    'id', 'customer_id', 'kind', 'status', 'created_at', 'updated_at', 'closed_at', 'package_id', 'package_name', 'price', 'method', 'payer', 'reference',
    'subscription_id', 'reason', 'decided_by', 'decided_at', 'decline_reason', 'checking_note', 'fail_code', 'close_note', 'done_at',
  ]),
};

function columnsOf(table: string): ReadonlySet<string> {
  const owned = Object.hasOwn(SERVER_OWNED, table) ? SERVER_OWNED[table] : undefined;
  if (owned !== undefined) return owned;
  const def = Object.hasOwn(TABLES, table) ? TABLES[table] : undefined;
  if (def === undefined) throw new DeskRuleError('bad_shape');
  return new Set<string>([...COMMON, ...Object.keys(def.cols)]);
}

/** Quoted identifier from the allow-list; never interpolates an unchecked name. */
function ident(allowed: ReadonlySet<string>, name: string): string {
  if (!allowed.has(name)) throw new DeskRuleError('bad_shape');
  return `"${name}"`;
}

function param(value: unknown): Param {
  if (value === null || typeof value === 'string') return value;
  if (typeof value === 'number' && Number.isFinite(value)) return value;
  throw new DeskRuleError('bad_type');
}

const jsonColumns = (table: string): string[] =>
  Object.entries(TABLES[table]?.cols ?? {})
    .filter(([, col]) => col.t === 'json')
    .map(([name]) => name);

export class DeskStore {
  private queue: Promise<unknown> = Promise.resolve();

  constructor(
    private readonly db: DeskDb,
    private readonly clock: () => number = Date.now,
    private readonly newId: () => string = uuidv7,
  ) {}

  /** Runs [job] after every earlier job (one writer at a time in this process). */
  private exclusive<T>(job: () => Promise<T>): Promise<T> {
    const next = this.queue.then(job, job);
    this.queue = next.catch(() => undefined);
    return next;
  }

  async getMeta(key: string): Promise<string | null> {
    const rows = await this.db.query<{ value: string }>('SELECT value FROM desk_meta WHERE key = ?', [key]);
    return rows[0]?.value ?? null;
  }

  /** One read-only query (for the staff list and the shell state). */
  read<T>(sql: string, params: Param[] = []): Promise<T[]> {
    return this.db.query<T>(sql, params);
  }

  /**
   * True when the desk may not write: revoked, or the 14-day trial is over
   * without a license (docs/designs/gym_desk.md §6.10).
   */
  async isReadOnly(now: number = this.clock()): Promise<boolean> {
    const marks = READ_ONLY_META_KEYS.map(() => '?').join(', ');
    const rows = await this.db.query<{ key: string; value: string }>(`SELECT key, value FROM desk_meta WHERE key IN (${marks})`, [...READ_ONLY_META_KEYS]);
    return isReadOnlyMeta(Object.fromEntries(rows.map((r) => [r.key, r.value])), now);
  }

  async setMeta(key: string, value: string): Promise<void> {
    await this.db.tx([this.metaStmt(key, value)]);
  }

  /** Several meta keys in ONE transaction. */
  async setMetaMany(values: Record<string, string>): Promise<void> {
    await this.db.tx(Object.entries(values).map(([key, value]) => this.metaStmt(key, value)));
  }

  async deleteMeta(key: string): Promise<void> {
    await this.db.tx([{ sql: 'DELETE FROM desk_meta WHERE key = ?', params: [key] }]);
  }

  private metaStmt(key: string, value: string): Stmt {
    return {
      sql: 'INSERT INTO desk_meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value',
      params: [key, value],
    };
  }

  /** The last op's seq and hash (0 / GENESIS before the first write). */
  async tip(): Promise<{ seq: number; hash: string }> {
    const rows = await this.db.query<{ key: string; value: string }>(
      "SELECT key, value FROM desk_meta WHERE key IN ('chain_seq', 'chain_hash')",
    );
    const get = (key: string) => rows.find((r) => r.key === key)?.value;
    const seq = Number(get('chain_seq') ?? '0');
    return { seq: Number.isSafeInteger(seq) && seq >= 0 ? seq : 0, hash: get('chain_hash') ?? GENESIS };
  }

  /**
   * One business tx: validates, then writes rows + outbox + chain tip
   * atomically. `meta` entries (for example a counter) go in the same
   * transaction. Throws DeskRuleError (nothing written) for a bad tx.
   */
  write(ops: WriteOp[], extra: { meta?: Record<string, string>; handled?: HandledMark } = {}): Promise<{ tx_id: string; seqs: number[] }> {
    return this.exclusive(async () => {
      const txId = this.newId();
      const now = this.clock();
      // Enforced here, not only in the UI.
      if (await this.isReadOnly(now)) throw new DeskRuleError('read_only');
      const rows: WriteOp[] = ops.map((op) => ({ ...op, row: { created_at: now, ...op.row, tx_id: txId } }));

      const verdict = validateTx({
        tx_id: txId,
        ops: rows.map((op) => ({ table: op.table, action: op.action, row: op.row })),
      });
      if (!verdict.ok) throw new DeskRuleError(verdict.code);

      // An update needs an existing row (the server would say unknown_row).
      for (const op of rows) {
        if (op.action !== 'update') continue;
        columnsOf(op.table); // the table is in the allow-list
        const found = await this.db.query<{ n: number }>(`SELECT count(*) AS n FROM "${op.table}" WHERE id = ?`, [param(op.row.id)]);
        if (found[0]?.n !== 1) throw new DeskRuleError('unknown_row');
      }

      const tip = await this.tip();
      const stmts: Stmt[] = [];
      let prev = tip.hash;
      let seq = tip.seq;
      const seqs: number[] = [];
      for (const op of rows) {
        seq += 1;
        seqs.push(seq);
        stmts.push(rowStmt(op));
        const hash = await opHash(prev, { tx_id: txId, seq, table: op.table, action: op.action, row: op.row });
        stmts.push({
          sql: 'INSERT INTO outbox (seq, tx_id, "table", action, "row", prev_hash, hash, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
          params: [seq, txId, op.table, op.action, JSON.stringify(op.row), prev, hash, now],
        });
        prev = hash;
      }
      stmts.push(this.metaStmt('chain_seq', String(seq)), this.metaStmt('chain_hash', prev));
      for (const [key, value] of Object.entries(extra.meta ?? {})) stmts.push(this.metaStmt(key, value));
      // The request this tx records is marked in the same transaction: either both happen or neither.
      if (extra.handled !== undefined) stmts.push(this.handledStmt(extra.handled, now));
      await this.db.tx(stmts);
      this.notifyWrite();
      return { tx_id: txId, seqs };
    });
  }

  private readonly writeListeners = new Set<() => void>();

  /** Calls [listener] after every committed `write()` (not applyPulled, markResults or meta calls). Returns the unsubscribe. */
  onWrite(listener: () => void): () => void {
    this.writeListeners.add(listener);
    return () => this.writeListeners.delete(listener);
  }

  /** A throwing listener never breaks the write that already committed. */
  private notifyWrite(): void {
    for (const listener of [...this.writeListeners]) {
      try {
        listener();
      } catch {
        // ignored on purpose
      }
    }
  }

  private handledStmt(mark: HandledMark, now: number): Stmt {
    if (mark.table === 'member_requests') {
      return {
        sql: 'UPDATE member_requests SET handled_at = ?, outcome = ?, apply_fail = ? WHERE id = ? AND handled_at IS NULL',
        params: [now, mark.outcome, mark.applyFail ?? null, mark.requestId],
      };
    }
    return { sql: 'UPDATE checkin_requests SET handled_at = ?, outcome = ? WHERE id = ? AND handled_at IS NULL', params: [now, mark.outcome, mark.requestId] };
  }

  /** The desk's own mark on a pulled check-in request (nothing is sent to the server). */
  async markRequestHandled(requestId: string, outcome: RequestOutcome): Promise<void> {
    await this.exclusive(() => this.db.tx([this.handledStmt({ requestId, outcome }, this.clock())]));
  }

  /** The desk's own mark on a pulled member request (nothing is sent to the server). */
  async markMemberRequestHandled(requestId: string, outcome: MemberRequestOutcome, applyFail?: string): Promise<void> {
    await this.exclusive(() => this.db.tx([this.handledStmt(applyFail === undefined ? { table: 'member_requests', requestId, outcome } : { table: 'member_requests', requestId, outcome, applyFail }, this.clock())]));
  }

  /** Deletes the local copies of member requests closed before [cutoff] (UTC ms). Returns how many. */
  async purgeMemberRequests(cutoff: number): Promise<number> {
    return this.exclusive(async () => {
      const [changed] = await this.db.tx([{ sql: 'DELETE FROM member_requests WHERE closed_at IS NOT NULL AND closed_at < ?', params: [cutoff] }]);
      return changed ?? 0;
    });
  }

  /** Unsent ops (status null), whole txs only, in seq order. [limit] is a soft bound on ops scanned. */
  async pendingTxs(limit: number): Promise<PendingTx[]> {
    const select = 'SELECT seq, tx_id, "table" AS tbl, action, "row" AS body, prev_hash, hash FROM outbox';
    let raw = await this.db.query<RawOp>(`${select} WHERE status IS NULL ORDER BY seq LIMIT ?`, [limit]);
    const last = raw.at(-1);
    if (raw.length === limit && last !== undefined) {
      // The cut may be inside the last tx: fetch the rest of it.
      const rest = await this.db.query<RawOp>(`${select} WHERE status IS NULL AND tx_id = ? AND seq > ? ORDER BY seq`, [last.tx_id, last.seq]);
      raw = [...raw, ...rest];
    }
    const txs: PendingTx[] = [];
    for (const r of raw) {
      const op: PendingOp = {
        seq: r.seq,
        tx_id: r.tx_id,
        table: r.tbl,
        action: r.action,
        row: JSON.parse(r.body) as Row,
        prev_hash: r.prev_hash,
        hash: r.hash,
      };
      const tail = txs.at(-1);
      if (tail?.tx_id === r.tx_id) tail.ops.push(op);
      else txs.push({ tx_id: r.tx_id, ops: [op] });
    }
    return txs;
  }

  /**
   * Starts a new chain for a restored snapshot (§6.7 step 4), in ONE
   * transaction: ops the old desk already sent are dropped, the unsent ones are
   * renumbered from seq 1 and re-hashed from GENESIS, keeping their `tx_id`s,
   * rows and times, and the chain tip follows. Sets `restore_step` = `pull`.
   * Running it twice gives the same result.
   */
  renumberUnsent(): Promise<{ kept: number }> {
    return this.exclusive(async () => {
      const rows = await this.db.query<RawOp & { created_at: number }>(
        'SELECT seq, tx_id, "table" AS tbl, action, "row" AS body, prev_hash, hash, created_at FROM outbox WHERE sent_at IS NULL ORDER BY seq',
      );
      const stmts: Stmt[] = [{ sql: 'DELETE FROM outbox', params: [] }];
      let prev = GENESIS;
      let seq = 0;
      for (const r of rows) {
        seq += 1;
        const hash = await opHash(prev, { tx_id: r.tx_id, seq, table: r.tbl, action: r.action, row: JSON.parse(r.body) as Row });
        stmts.push({
          sql: 'INSERT INTO outbox (seq, tx_id, "table", action, "row", prev_hash, hash, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
          params: [seq, r.tx_id, r.tbl, r.action, r.body, prev, hash, r.created_at],
        });
        prev = hash;
      }
      stmts.push(this.metaStmt('chain_seq', String(seq)), this.metaStmt('chain_hash', prev), this.metaStmt('restore_step', 'pull'));
      await this.db.tx(stmts);
      return { kept: seq };
    });
  }

  // The photo upload queue: local only (`photo_queue`), never in the outbox and never synced.

  /** Puts a photo in the upload queue (once). */
  async queuePhoto(photoId: string): Promise<void> {
    await this.db.tx([{ sql: 'INSERT OR IGNORE INTO photo_queue (photo_id, tries, next_at, created_at) VALUES (?, 0, 0, ?)', params: [photoId, this.clock()] }]);
  }

  async unqueuePhoto(photoId: string): Promise<void> {
    await this.db.tx([{ sql: 'DELETE FROM photo_queue WHERE photo_id = ?', params: [photoId] }]);
  }

  /** Queued photos whose time has come, oldest first. */
  duePhotos(now: number, limit: number): Promise<{ photo_id: string; tries: number }[]> {
    return this.db.query('SELECT photo_id, tries FROM photo_queue WHERE next_at <= ? ORDER BY created_at, photo_id LIMIT ?', [now, limit]);
  }

  async photoQueueCount(): Promise<number> {
    const rows = await this.db.query<{ n: number }>('SELECT count(*) AS n FROM photo_queue');
    return rows[0]?.n ?? 0;
  }

  async queuedPhotoIds(): Promise<Set<string>> {
    const rows = await this.db.query<{ photo_id: string }>('SELECT photo_id FROM photo_queue');
    return new Set(rows.map((r) => r.photo_id));
  }

  /** A failed upload: one more try, not before [nextAt]. */
  async bumpPhoto(photoId: string, nextAt: number): Promise<void> {
    await this.db.tx([{ sql: 'UPDATE photo_queue SET tries = tries + 1, next_at = ? WHERE photo_id = ?', params: [nextAt, photoId] }]);
  }

  async pendingCount(): Promise<number> {
    const rows = await this.db.query<{ n: number }>('SELECT count(*) AS n FROM outbox WHERE status IS NULL');
    return rows[0]?.n ?? 0;
  }

  /** Records the server's answers. Every answered tx gets `sent_at`: it is never resent by itself. */
  async markResults(results: TxResult[]): Promise<void> {
    if (results.length === 0) return;
    const now = this.clock();
    await this.db.tx(
      results.map((r) => ({
        sql: 'UPDATE outbox SET sent_at = ?, status = ?, code = ? WHERE tx_id = ? AND (status IS NULL OR status = \'blocked\')',
        params: [now, r.status, r.code ?? null, r.tx_id],
      })),
    );
  }

  /**
   * Upserts rows pulled from the server by primary key: known tables and
   * columns only; `server_seq`, `gym_id`... are ignored. Never writes the outbox.
   */
  async applyPulled(rows: PulledRow[]): Promise<number> {
    return this.exclusive(async () => {
      const stmts: Stmt[] = [];
      for (const { table, row } of rows) {
        if ((!Object.hasOwn(TABLES, table) && !Object.hasOwn(SERVER_OWNED, table)) || typeof row.id !== 'string') continue;
        const allowed = columnsOf(table);
        const jsons = jsonColumns(table);
        const names = Object.keys(row).filter((k) => allowed.has(k));
        const values = names.map((k) => {
          const v = row[k];
          // jsonb columns come back as JSON values; locally they are TEXT.
          return param(jsons.includes(k) && v !== null && typeof v !== 'string' ? JSON.stringify(v) : v);
        });
        const quoted = names.map((n) => ident(allowed, n));
        const update = quoted.filter((q) => q !== '"id"').map((q) => `${q} = excluded.${q}`);
        const sql = `INSERT INTO "${table}" (${quoted.join(', ')}) VALUES (${names.map(() => '?').join(', ')})`;
        stmts.push({
          sql: update.length === 0 ? `${sql} ON CONFLICT("id") DO NOTHING` : `${sql} ON CONFLICT("id") DO UPDATE SET ${update.join(', ')}`,
          params: values,
        });
      }
      if (stmts.length === 0) return 0;
      await this.db.tx(stmts);
      return stmts.length;
    });
  }
}

interface RawOp {
  seq: number;
  tx_id: string;
  tbl: string;
  action: string;
  body: string;
  prev_hash: string;
  hash: string;
}

function rowStmt(op: { table: string; action: string; row: Row }): Stmt {
  const allowed = columnsOf(op.table);
  const table = `"${op.table}"`;
  const names = Object.keys(op.row);
  const params = names.map((n) => param(op.row[n]));
  if (op.action === 'insert') {
    const cols = names.map((n) => ident(allowed, n)).join(', ');
    return { sql: `INSERT INTO ${table} (${cols}) VALUES (${names.map(() => '?').join(', ')})`, params };
  }
  const sets = names.filter((n) => n !== 'id');
  return {
    sql: `UPDATE ${table} SET ${sets.map((n) => `${ident(allowed, n)} = ?`).join(', ')} WHERE "id" = ?`,
    params: [...sets.map((n) => param(op.row[n])), param(op.row.id)],
  };
}
