// The pusher and the puller (docs/designs/gym_desk.md §6.5, R7, R9, R10).
// A run is a push followed by a pull. Runs at start, every 20 s, a few seconds after a local write, when the
// network comes back and on "Sync now"; only one run at a time.
import { DeskApiError, type DeskApi, type PushOpWire, type PushRequest } from './api';
import { downloadMissingPhotos, uploadDuePhotos, type PhotoCommands } from './photos';
import { CASH_CLOSE_META } from './cash';
import { localCopyDue, makeLocalCopy, RETRY_AFTER_MS, snapshotDue, syncKeys, uploadSnapshot, type BackupCommands } from './backup';
import { recordRevoked, recordStatus } from './deskState';
import type { Secrets } from './secrets';
import type { DeskStore, PendingTx, TxResult } from './store';

export type SyncState = 'unpaired' | 'idle' | 'syncing' | 'offline' | 'revoked' | 'cloud_expired';

export interface SyncStatus {
  state: SyncState;
  lastPushAt: number | null;
  lastPullAt: number | null;
  /** Ops in the outbox the server has not answered yet. */
  pending: number;
  chainSeq: number;
  /** A short code (never data), or null. */
  lastError: string | null;
  lastSnapshotAt: number | null;
  lastLocalCopyAt: number | null;
  /** `download` / `renumber` / `pull` while a Cloud restore is unfinished, else null. */
  restoreStep: string | null;
  /** Short codes of the last failed snapshot / local copy (null after a success). */
  lastSnapshotError: string | null;
  lastLocalError: string | null;
  /** Photos waiting in the upload queue. */
  photosPending: number;
  /** Photos this run has downloaded since the app started (screens show new ones when it changes). */
  photosFetched: number;
}

type LocalRestore = NonNullable<PushRequest['local_restore']>;

export const MAX_BATCH_OPS = 500;
/** R7 says 1 MB; the server's limit is 1 MiB, this keeps headroom for the envelope. */
export const MAX_BATCH_BYTES = 1_000_000;
const PULL_LIMIT = 1000;
// The server limits only `push` (30 calls a minute per desk, desk_rate_check) and a run
// with nothing to send does not call it, so a run every 20 s costs 3 pulls a minute.
const RUN_EVERY_MS = 20_000;
/** A local write starts a run this long after the last write of a burst... */
export const WRITE_DEBOUNCE_MS = 3_000;
/** ...but never later than this after the first write of the burst. */
export const WRITE_MAX_WAIT_MS = 10_000;
/** Write-triggered runs start at least this far apart (at most 12 runs a minute: under the 30 pushes a minute the server allows). */
const MIN_WRITE_RUN_GAP_MS = 5_000;
const MAX_BACKOFF_S = 300;
/** `status` is asked at most this often by a run (the shell banners depend on it). */
const STATUS_EVERY_MS = 10 * 60_000;

export interface SyncerDeps {
  store: DeskStore;
  api: Pick<DeskApi, 'push' | 'pull' | 'status'> & Partial<Pick<DeskApi, 'snapshotPutUrl' | 'snapshotGetUrl' | 'photoPutUrl' | 'photoGetUrl'>>;
  clock?: () => number;
  appVersion?: string;
  /** Snapshots and local copies; without it the syncer only syncs. */
  backup?: BackupCommands;
  /** Where new backup keys from `status` are kept (needed with `backup`). */
  secrets?: Secrets;
  /** Member photos on this PC; without it the syncer does not move photos. */
  photos?: PhotoCommands;
  /**
   * Runs after every pull (also an empty one): turns pulled check-in requests
   * into check-ins. Returns how many rows it wrote; then the run pushes again so
   * the server can mark the requests recorded. Never throws.
   */
  afterPull?: () => Promise<number>;
  fetch?: typeof fetch;
  /**
   * Called with errors the syncer does not expect (anything but a DeskApiError with a
   * known status), and where they happened. For error reporting; never throws, never
   * changes what the syncer does.
   */
  onUnexpected?: (error: unknown, where: string) => void;
}

/**
 * Known statuses: offline (0), the codes the server answers on purpose, and server
 * errors (5xx: already in the server's own logs, and the syncer retries them with
 * backoff, so reporting each retry would only repeat them).
 */
const KNOWN_STATUS: ReadonlySet<number> = new Set([0, 401, 402, 403, 409, 413, 429]);
const isUnexpected = (error: unknown): boolean => !(error instanceof DeskApiError && (KNOWN_STATUS.has(error.status) || error.status >= 500));

const bytesOf = (value: unknown): number => new TextEncoder().encode(JSON.stringify(value)).length;

const wire = (tx: PendingTx) => ({
  tx_id: tx.tx_id,
  resend: false,
  ops: tx.ops.map(
    (o): PushOpWire => ({ seq: o.seq, prev_hash: o.prev_hash, hash: o.hash, table: o.table, action: o.action, row: o.row }),
  ),
});

/** Whole txs only (never split), up to 500 ops / ~1 MB; a bigger single tx goes alone. */
export function makeBatches(txs: PendingTx[]): PendingTx[][] {
  const batches: PendingTx[][] = [];
  let current: PendingTx[] = [];
  let ops = 0;
  let bytes = 0;
  for (const tx of txs) {
    const size = bytesOf(wire(tx));
    if (current.length > 0 && (ops + tx.ops.length > MAX_BATCH_OPS || bytes + size > MAX_BATCH_BYTES)) {
      batches.push(current);
      current = [];
      ops = 0;
      bytes = 0;
    }
    current.push(tx);
    ops += tx.ops.length;
    bytes += size;
  }
  if (current.length > 0) batches.push(current);
  return batches;
}

export class Syncer {
  private status: SyncStatus = {
    state: 'idle',
    lastPushAt: null,
    lastPullAt: null,
    pending: 0,
    chainSeq: 0,
    lastError: null,
    lastSnapshotAt: null,
    lastLocalCopyAt: null,
    restoreStep: null,
    lastSnapshotError: null,
    lastLocalError: null,
    photosPending: 0,
    photosFetched: 0,
  };
  private readonly listeners = new Set<(status: SyncStatus) => void>();
  private inFlight: Promise<void> | null = null;
  private timer: ReturnType<typeof setTimeout> | undefined;
  private writeTimer: ReturnType<typeof setTimeout> | undefined;
  private burstStart = 0;
  private lastRunStart = 0;
  private unsubscribeWrites: (() => void) | undefined;
  private started = false;
  private cloudExpired = false;
  private backoffSeconds = 0;
  private delayMs = RUN_EVERY_MS;
  private snapshotRetryAt = 0;
  private localRetryAt = 0;
  /** Photos the server has no file for: not asked again until the app restarts. */
  private readonly photoNotFound = new Set<string>();
  private readonly clock: () => number;

  constructor(private readonly deps: SyncerDeps) {
    this.clock = deps.clock ?? Date.now;
  }

  getStatus(): SyncStatus {
    return this.status;
  }

  subscribe(listener: (status: SyncStatus) => void): () => void {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  }

  /** When the next automatic run is due (after errors: the backoff or Retry-After). */
  get nextDelayMs(): number {
    return this.delayMs;
  }

  start(): void {
    if (this.started) return;
    this.started = true;
    globalThis.addEventListener('online', this.onOnline);
    this.unsubscribeWrites = this.deps.store.onWrite(this.onWrite);
    void this.tick();
  }

  stop(): void {
    this.started = false;
    clearTimeout(this.timer);
    clearTimeout(this.writeTimer);
    this.writeTimer = undefined;
    this.unsubscribeWrites?.();
    this.unsubscribeWrites = undefined;
    globalThis.removeEventListener('online', this.onOnline);
  }

  /** A local write: show the new pending count now and push soon (debounced). */
  private readonly onWrite = (): void => {
    void this.refresh().catch(() => undefined);
    if (!this.started || this.status.state === 'revoked') return;
    const now = this.clock();
    if (this.writeTimer === undefined) this.burstStart = now;
    clearTimeout(this.writeTimer);
    const wait = Math.max(0, Math.min(WRITE_DEBOUNCE_MS, this.burstStart + WRITE_MAX_WAIT_MS - now));
    this.writeTimer = setTimeout(this.onWriteDue, wait);
  };

  private readonly onWriteDue = (): void => {
    this.writeTimer = undefined;
    if (!this.started || this.status.state === 'revoked') return;
    // Errors and Retry-After keep their own pace: the normal timer decides.
    if (this.backoffSeconds > 0 || this.delayMs !== RUN_EVERY_MS) return;
    const gap = this.lastRunStart + MIN_WRITE_RUN_GAP_MS - this.clock();
    if (gap > 0) {
      this.writeTimer = setTimeout(this.onWriteDue, gap);
      return;
    }
    void this.tick();
  };

  /** "Sync now": joins the run in progress, or starts one. */
  syncNow(): Promise<void> {
    this.inFlight ??= this.runOnce().finally(() => {
      this.inFlight = null;
    });
    return this.inFlight;
  }

  private readonly onOnline = (): void => {
    this.backoffSeconds = 0;
    void this.syncNow();
  };

  private async tick(): Promise<void> {
    clearTimeout(this.timer);
    await this.syncNow();
    if (!this.started || this.status.state === 'revoked') return;
    clearTimeout(this.timer);
    this.timer = setTimeout(() => void this.tick(), this.delayMs);
  }

  /** Re-reads pending count, chain tip and last times (after a local write). */
  async refresh(): Promise<void> {
    const { store } = this.deps;
    const tip = await store.tip();
    const lastPush = await store.getMeta('last_push_at');
    const lastPull = await store.getMeta('last_pull_at');
    const lastSnapshot = await store.getMeta('last_snapshot_at');
    const lastLocal = await store.getMeta('last_local_copy_at');
    this.set({
      pending: await store.pendingCount(),
      chainSeq: tip.seq,
      lastPushAt: lastPush === null ? null : Number(lastPush),
      lastPullAt: lastPull === null ? null : Number(lastPull),
      lastSnapshotAt: lastSnapshot === null ? null : Number(lastSnapshot),
      lastLocalCopyAt: lastLocal === null ? null : Number(lastLocal),
      restoreStep: await store.getMeta('restore_step'),
      photosPending: await store.photoQueueCount(),
    });
  }

  /**
   * The pull of a Cloud restore: the same pager as a sync run (it reads
   * `pull_include_own`), without a push. Throws when it fails, so the restore
   * can resume from its step.
   */
  async pullForRestore(): Promise<void> {
    const deskId = await this.deps.store.getMeta('desk_id');
    if (deskId === null) throw new DeskApiError(401, 'desk_key_invalid');
    await this.pull(deskId);
    await this.refresh();
  }

  /** One push then one pull, then the backups. Never throws: the outcome is in the status. */
  async runOnce(): Promise<void> {
    if (this.status.state === 'revoked') return;
    this.lastRunStart = this.clock();
    let deskId: string | null = null;
    let synced = false;
    try {
      deskId = await this.deps.store.getMeta('desk_id');
      if (deskId === null) {
        this.set({ state: 'unpaired' });
        return;
      }
      const step = await this.deps.store.getMeta('restore_step');
      if (step !== null) {
        // A Cloud restore is unfinished: pushing now would send ops of the old
        // chain. The restore continues from its step (backup.ts).
        this.set({ state: 'idle', restoreStep: step });
        return;
      }
      this.set({ state: 'syncing' });
      await this.refreshStatus(deskId);
      if (this.cloudExpired) await this.checkCloud(deskId);
      if (!this.cloudExpired) await this.push(deskId);
      await this.pull(deskId);
      // Pulled check-in requests become check-ins; send them now so the server can mark them recorded.
      const written = (await this.deps.afterPull?.()) ?? 0;
      if (written > 0 && !this.cloudExpired) await this.push(deskId);
      this.backoffSeconds = 0;
      this.delayMs = RUN_EVERY_MS;
      await this.refresh();
      this.set({ state: this.cloudExpired ? 'cloud_expired' : 'idle', lastError: this.cloudExpired ? 'cloud_expired' : null });
      synced = true;
    } catch (error: unknown) {
      this.report(error, 'sync_run');
      this.fail(error);
      if (isDeadKey(error)) await recordRevoked(this.deps.store).catch(() => undefined);
      await this.refresh().catch(() => undefined);
    }
    if (deskId !== null) await this.runPhotos(synced).catch(() => undefined);
    if (deskId !== null) await this.runBackups(deskId, synced).catch(() => undefined);
  }

  /**
   * Member photos, after a good push and pull (so the customer row with the new
   * `photo_id` is on the server before its file): uploads first, then downloads
   * of photos this PC lacks. Never throws: a photo problem never fails a sync.
   */
  private async runPhotos(synced: boolean): Promise<void> {
    const { photos, api, store } = this.deps;
    if (!synced || photos === undefined || (await store.getMeta('restore_step')) !== null) return;
    const options = this.deps.fetch === undefined ? {} : { fetch: this.deps.fetch };
    // Called as methods of `api` (a class instance keeps its state in `this`).
    if (!this.cloudExpired && api.photoPutUrl !== undefined) {
      const result = await uploadDuePhotos({ store, photos, api: { photoPutUrl: api.photoPutUrl.bind(api) }, clock: this.clock, ...options });
      if (result === 'cloud_expired') {
        this.cloudExpired = true;
        this.set({ state: 'cloud_expired', lastError: 'cloud_expired' });
      }
    }
    if (!this.cloudExpired && api.photoGetUrl !== undefined) {
      const saved = await downloadMissingPhotos({ store, photos, api: { photoGetUrl: api.photoGetUrl.bind(api) }, notFound: this.photoNotFound, ...options });
      if (saved > 0) this.set({ photosFetched: this.status.photosFetched + saved });
    }
    this.set({ photosPending: await store.photoQueueCount() });
  }

  /**
   * Local copies run even offline and when Cloud has expired; the snapshot
   * only after a good sync, while Cloud is active. A failure is a short code in
   * the status and a pause of 10 minutes; it never reaches the loop.
   */
  private async runBackups(deskId: string, synced: boolean): Promise<void> {
    const { backup, store } = this.deps;
    if (backup === undefined || (await store.getMeta('restore_step')) !== null) return;
    const now = this.clock();
    const number = async (key: string) => {
      const value = await store.getMeta(key);
      return value === null ? null : Number(value);
    };

    if (now >= this.localRetryAt && localCopyDue(now, await number('last_local_copy_at'))) {
      try {
        await makeLocalCopy({ store, backup });
        this.set({ lastLocalError: null });
      } catch (error: unknown) {
        this.report(error, 'sync_local_copy');
        this.localRetryAt = now + RETRY_AFTER_MS;
        this.set({ lastLocalError: errorCode(error) });
      }
    }

    const { api, secrets } = this.deps;
    if (!synced || this.cloudExpired || now < this.snapshotRetryAt || api.snapshotPutUrl === undefined || api.snapshotGetUrl === undefined) return;
    // A cash close (cash.ts) marks the next snapshot as due "at cash close": a snapshot older than 20 h goes up now.
    const atCashClose = (await store.getMeta(CASH_CLOSE_META)) !== null;
    if (!snapshotDue(now, await number('last_snapshot_at'), atCashClose)) {
      if (atCashClose) await store.deleteMeta(CASH_CLOSE_META);
      return;
    }
    try {
      if (secrets !== undefined) {
        const status = await syncKeys(api, secrets, deskId);
        await recordStatus(store, status, now).catch(() => undefined);
        const until = status.cloud_until === null ? null : Date.parse(status.cloud_until);
        if (until !== null && Number.isFinite(until) && until < status.server_time) {
          this.cloudExpired = true;
          this.set({ state: 'cloud_expired', lastError: 'cloud_expired' });
          return;
        }
      }
      const result = await uploadSnapshot({
        store,
        backup,
        api: { snapshotPutUrl: api.snapshotPutUrl, snapshotGetUrl: api.snapshotGetUrl },
        clock: this.clock,
        ...(this.deps.fetch === undefined ? {} : { fetch: this.deps.fetch }),
      });
      if (atCashClose) await store.deleteMeta(CASH_CLOSE_META);
      if (result === 'cloud_expired') {
        this.cloudExpired = true;
        this.set({ state: 'cloud_expired', lastError: 'cloud_expired' });
      } else {
        this.set({ lastSnapshotError: null });
      }
    } catch (error: unknown) {
      this.report(error, 'sync_snapshot');
      this.snapshotRetryAt = now + RETRY_AFTER_MS;
      this.set({ lastSnapshotError: errorCode(error) });
    }
    await this.refresh().catch(() => undefined);
  }

  private report(error: unknown, where: string): void {
    if (!isUnexpected(error)) return;
    try {
      this.deps.onUnexpected?.(error, where);
    } catch {
      // Reporting must never change what the syncer does.
    }
  }

  private fail(error: unknown): void {
    if (!(error instanceof DeskApiError)) {
      this.backoff();
      this.set({ state: 'idle', lastError: 'local_error' });
      return;
    }
    if (error.status === 401) {
      this.set({ state: 'revoked', lastError: error.code });
    } else if (error.status === 429) {
      this.delayMs = (error.retryAfter ?? 60) * 1000;
      this.set({ state: 'idle', lastError: error.code });
    } else if (error.status === 0 || error.status >= 500) {
      this.backoff();
      this.set({ state: 'offline', lastError: error.code });
    } else {
      this.backoff();
      this.set({ state: this.cloudExpired ? 'cloud_expired' : 'idle', lastError: error.code });
    }
  }

  private backoff(): void {
    this.backoffSeconds = Math.min(MAX_BACKOFF_S, this.backoffSeconds === 0 ? 1 : this.backoffSeconds * 2);
    this.delayMs = this.backoffSeconds * 1000;
  }

  private set(patch: Partial<SyncStatus>): void {
    this.status = { ...this.status, ...patch };
    for (const listener of this.listeners) listener(this.status);
  }

  /** After a 402 the outbox is kept; ask `status` whether Cloud is back. */
  private async checkCloud(deskId: string): Promise<void> {
    const status = await this.deps.api.status(deskId);
    await recordStatus(this.deps.store, status, this.clock()).catch(() => undefined);
    const until = status.cloud_until === null ? null : Date.parse(status.cloud_until);
    this.cloudExpired = until !== null && Number.isFinite(until) && until < status.server_time;
  }

  /**
   * Keeps the desk state, license and Cloud end in meta (for the shell,
   * offline too). Asks `status` when the last answer is older than 10 minutes;
   * a failure is ignored here, except a dead key, which the run reports.
   */
  private async refreshStatus(deskId: string): Promise<void> {
    const { store, api } = this.deps;
    const now = this.clock();
    const checked = Number((await store.getMeta('checked_at')) ?? '0');
    if (Number.isFinite(checked) && now - checked < STATUS_EVERY_MS && now >= checked) return;
    try {
      await recordStatus(store, await api.status(deskId), now);
    } catch (error: unknown) {
      if (isDeadKey(error)) throw error;
    }
  }

  private async push(deskId: string): Promise<void> {
    const { store } = this.deps;
    const restore: { value: LocalRestore | null } = { value: await this.readLocalRestore() };
    for (;;) {
      const txs = await store.pendingTxs(2000);
      if (txs.length === 0) {
        // Nothing to send, but the server must still hear of a local restore.
        if (restore.value !== null) await this.sendBatch(deskId, [], restore).catch(this.on402);
        return;
      }
      let answered = 0;
      for (const batch of makeBatches(txs)) {
        try {
          answered += await this.sendBatch(deskId, batch, restore);
        } catch (error: unknown) {
          if (error instanceof DeskApiError && error.status === 402) {
            this.cloudExpired = true;
            return;
          }
          throw error;
        }
      }
      if (answered === 0) return; // no progress: the server answered none of them
      await store.setMeta('last_push_at', String(this.clock()));
    }
  }

  private readonly on402 = (error: unknown): void => {
    if (error instanceof DeskApiError && error.status === 402) {
      this.cloudExpired = true;
      return;
    }
    throw error;
  };

  /** `meta.local_restore` (`{at, copy_seq}`); a malformed value is dropped. */
  private async readLocalRestore(): Promise<LocalRestore | null> {
    const { store } = this.deps;
    const text = await store.getMeta('local_restore');
    if (text === null) return null;
    try {
      const value: unknown = JSON.parse(text);
      if (typeof value === 'object' && value !== null) {
        const { at, copy_seq: copySeq } = value as Record<string, unknown>;
        if (typeof at === 'number' && Number.isSafeInteger(at) && at >= 0 && typeof copySeq === 'number' && Number.isSafeInteger(copySeq) && copySeq >= 0) {
          return { at, copy_seq: copySeq };
        }
      }
    } catch {
      // fall through: not JSON
    }
    await store.deleteMeta('local_restore');
    return null;
  }

  /** Returns how many of the batch's txs the server answered. `local_restore` rides on the first push and is cleared once the server answered it. */
  private async sendBatch(deskId: string, batch: PendingTx[], restore: { value: LocalRestore | null }): Promise<number> {
    const { store, api } = this.deps;
    try {
      const response = await api.push({
        desk_id: deskId,
        client_time: this.clock(),
        app_version: this.deps.appVersion ?? '0.1.0',
        local_restore: restore.value,
        txs: batch.map(wire),
      });
      if (restore.value !== null) {
        await store.deleteMeta('local_restore');
        restore.value = null;
      }
      const ids = new Set(batch.map((t) => t.tx_id));
      // Answers for earlier blocked txs that this push released come too.
      const results: TxResult[] = response.results.map((r) => ({ tx_id: r.tx_id, status: r.status, code: r.code }));
      await store.markResults(results);
      return results.filter((r) => ids.has(r.tx_id)).length;
    } catch (error: unknown) {
      if (!(error instanceof DeskApiError) || error.status !== 413) throw error;
      const only = batch[0];
      if (batch.length === 1 && only !== undefined) {
        await store.markResults([{ tx_id: only.tx_id, status: 'rejected', code: 'too_large' }]);
        return 1;
      }
      const middle = Math.ceil(batch.length / 2);
      return (await this.sendBatch(deskId, batch.slice(0, middle), restore)) + (await this.sendBatch(deskId, batch.slice(middle), restore));
    }
  }

  private async pull(deskId: string): Promise<void> {
    const { store, api } = this.deps;
    let after = Number((await store.getMeta('pulled_through')) ?? '0');
    // After a restore the server's rows written by this desk come back too.
    const includeOwn = (await store.getMeta('pull_include_own')) === '1';
    for (;;) {
      const page = await api.pull({ desk_id: deskId, after_server_seq: after, include_own: includeOwn, limit: PULL_LIMIT });
      await store.applyPulled(page.rows);
      const through = Math.max(after, page.through);
      await store.setMeta('pulled_through', String(through));
      await store.setMeta('last_pull_at', String(this.clock()));
      const moved = through > after;
      after = through;
      if (page.rows.length < PULL_LIMIT) {
        if (includeOwn) await store.deleteMeta('pull_include_own');
        return;
      }
      if (!moved) return;
    }
  }
}

/** 401 `desk_revoked` / `desk_key_invalid`: this PC may not sync any more. */
const isDeadKey = (error: unknown): boolean => error instanceof DeskApiError && error.status === 401 && (error.code === 'desk_revoked' || error.code === 'desk_key_invalid');

const errorCode = (error: unknown): string => {
  if (error instanceof DeskApiError) return error.code;
  return typeof error === 'string' && /^[a-z_]{1,40}$/.test(error) ? error : 'local_error';
};
