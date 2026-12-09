// The pusher and the puller (docs/designs/gym_desk.md §6.5, R7, R9, R10).
// A run is a push followed by a pull. Runs at start, every 60 s, when the
// network comes back and on "Sync now"; only one run at a time.
import { DeskApiError, type DeskApi, type PushOpWire } from './api';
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
}

export const MAX_BATCH_OPS = 500;
/** R7 says 1 MB; the server's limit is 1 MiB, this keeps headroom for the envelope. */
export const MAX_BATCH_BYTES = 1_000_000;
const PULL_LIMIT = 1000;
const RUN_EVERY_MS = 60_000;
const MAX_BACKOFF_S = 300;

export interface SyncerDeps {
  store: DeskStore;
  api: Pick<DeskApi, 'push' | 'pull' | 'status'>;
  clock?: () => number;
  appVersion?: string;
}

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
  private status: SyncStatus = { state: 'idle', lastPushAt: null, lastPullAt: null, pending: 0, chainSeq: 0, lastError: null };
  private readonly listeners = new Set<(status: SyncStatus) => void>();
  private inFlight: Promise<void> | null = null;
  private timer: ReturnType<typeof setTimeout> | undefined;
  private started = false;
  private cloudExpired = false;
  private backoffSeconds = 0;
  private delayMs = RUN_EVERY_MS;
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
    void this.tick();
  }

  stop(): void {
    this.started = false;
    clearTimeout(this.timer);
    globalThis.removeEventListener('online', this.onOnline);
  }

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
    this.set({
      pending: await store.pendingCount(),
      chainSeq: tip.seq,
      lastPushAt: lastPush === null ? null : Number(lastPush),
      lastPullAt: lastPull === null ? null : Number(lastPull),
    });
  }

  /** One push then one pull. Never throws: the outcome is in the status. */
  async runOnce(): Promise<void> {
    if (this.status.state === 'revoked') return;
    try {
      const deskId = await this.deps.store.getMeta('desk_id');
      if (deskId === null) {
        this.set({ state: 'unpaired' });
        return;
      }
      this.set({ state: 'syncing' });
      if (this.cloudExpired) await this.checkCloud(deskId);
      if (!this.cloudExpired) await this.push(deskId);
      await this.pull(deskId);
      this.backoffSeconds = 0;
      this.delayMs = RUN_EVERY_MS;
      await this.refresh();
      this.set({ state: this.cloudExpired ? 'cloud_expired' : 'idle', lastError: this.cloudExpired ? 'cloud_expired' : null });
    } catch (error: unknown) {
      this.fail(error);
      await this.refresh().catch(() => undefined);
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
    const until = status.cloud_until === null ? null : Date.parse(status.cloud_until);
    this.cloudExpired = until !== null && Number.isFinite(until) && until < status.server_time;
  }

  private async push(deskId: string): Promise<void> {
    const { store } = this.deps;
    for (;;) {
      const txs = await store.pendingTxs(2000);
      if (txs.length === 0) return;
      let answered = 0;
      for (const batch of makeBatches(txs)) {
        try {
          answered += await this.sendBatch(deskId, batch);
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

  /** Returns how many of the batch's txs the server answered. */
  private async sendBatch(deskId: string, batch: PendingTx[]): Promise<number> {
    const { store, api } = this.deps;
    try {
      const response = await api.push({
        desk_id: deskId,
        client_time: this.clock(),
        app_version: this.deps.appVersion ?? '0.1.0',
        local_restore: null,
        txs: batch.map(wire),
      });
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
      return (await this.sendBatch(deskId, batch.slice(0, middle))) + (await this.sendBatch(deskId, batch.slice(middle)));
    }
  }

  private async pull(deskId: string): Promise<void> {
    const { store, api } = this.deps;
    let after = Number((await store.getMeta('pulled_through')) ?? '0');
    for (;;) {
      const page = await api.pull({ desk_id: deskId, after_server_seq: after, include_own: false, limit: PULL_LIMIT });
      await store.applyPulled(page.rows);
      const through = Math.max(after, page.through);
      await store.setMeta('pulled_through', String(through));
      await store.setMeta('last_pull_at', String(this.clock()));
      const moved = through > after;
      after = through;
      if (page.rows.length < PULL_LIMIT || !moved) return;
    }
  }
}
