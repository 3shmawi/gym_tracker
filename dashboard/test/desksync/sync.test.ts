import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { DeskApiError, type PullRequest, type PushRequest, type PushResult, type StatusResult } from '../../src/desksync/api';
import { DeskStore, type TxResult } from '../../src/desksync/store';
import { makeBatches, Syncer, WRITE_DEBOUNCE_MS, WRITE_MAX_WAIT_MS } from '../../src/desksync/sync';
import { customer, id } from './fixtures';
import { nodeSqliteDb } from './nodeDb';

const DESK = '0194a1b2-0000-7000-8000-0000000000d0';

class FakeApi {
  pushes: PushRequest[] = [];
  pulls: PullRequest[] = [];
  statuses = 0;
  onPush: (req: PushRequest) => PushResult | Promise<PushResult> = (req) => ({
    server_time: 1,
    chain_seq: 0,
    results: req.txs.map((t) => ({ tx_id: t.tx_id, status: 'applied' })),
  });
  onPull: (req: PullRequest) => { rows: { table: string; row: Record<string, unknown> }[]; through: number } = () => ({ rows: [], through: 0 });
  onStatus: () => StatusResult = () => ({ desk_state: 'active', license: 'trial', cloud_until: null, needs_full_upload: false, keys: [], server_time: 1, unseen_alerts: 0 });
  push = async (req: PushRequest) => {
    this.pushes.push(req);
    return this.onPush(req);
  };
  pull = (req: PullRequest) => {
    this.pulls.push(req);
    return Promise.resolve(this.onPull(req));
  };
  status = () => {
    this.statuses += 1;
    return Promise.resolve(this.onStatus());
  };
}

async function setup(paired = true) {
  const db = nodeSqliteDb();
  const store = new DeskStore(db);
  if (paired) {
    await store.setMeta('desk_id', DESK);
    await store.setMeta('pulled_through', '0');
  }
  const api = new FakeApi();
  const syncer = new Syncer({ store, api });
  return { db, store, api, syncer };
}

const statusOf = (db: ReturnType<typeof nodeSqliteDb>) => db.query<{ tx_id: string; status: string | null; code: string | null }>('SELECT tx_id, status, code FROM outbox ORDER BY seq');

describe('Syncer.onUnexpected', () => {
  it('is called for an unexpected error, not for a known API status or a server error', async () => {
    const { store, api } = await setup();
    const seen: [unknown, string][] = [];
    const syncer = new Syncer({ store, api, onUnexpected: (error, where) => seen.push([error, where]) });
    api.onPull = () => {
      throw new TypeError('boom');
    };
    await syncer.runOnce();
    expect(seen).toHaveLength(1);
    expect(seen[0]?.[1]).toBe('sync_run');
    for (const status of [0, 401, 402, 403, 409, 413, 429, 500, 503]) {
      api.onPull = () => {
        throw new DeskApiError(status, 'x');
      };
      await syncer.runOnce();
    }
    expect(seen).toHaveLength(1);
  });

  it('keeps syncing when the reporter itself throws', async () => {
    const { store, api } = await setup();
    const syncer = new Syncer({ store, api, onUnexpected: () => { throw new Error('reporter'); } });
    api.onPull = () => {
      throw new TypeError('boom');
    };
    await expect(syncer.runOnce()).resolves.toBeUndefined();
  });
});

describe('Syncer.runOnce', () => {
  it('stays unpaired without a desk id', async () => {
    const { syncer, api } = await setup(false);
    await syncer.runOnce();
    expect(syncer.getStatus().state).toBe('unpaired');
    expect(api.pushes).toHaveLength(0);
  });

  it('pushes whole txs in the right shape and records every answer kind', async () => {
    const { store, api, syncer, db } = await setup();
    const txs = [];
    for (let n = 1; n <= 5; n++) txs.push((await store.write([customer(n)])).tx_id);
    const answers: TxResult[] = [
      { tx_id: txs[0] ?? '', status: 'applied' },
      { tx_id: txs[1] ?? '', status: 'duplicate' },
      { tx_id: txs[2] ?? '', status: 'rejected', code: 'bad_type' },
      { tx_id: txs[3] ?? '', status: 'held' },
      { tx_id: txs[4] ?? '', status: 'conflict' },
    ];
    api.onPush = () => ({ server_time: 1, chain_seq: 5, results: answers });
    await syncer.runOnce();
    expect(api.pushes).toHaveLength(1);
    const body = api.pushes[0];
    expect(body).toMatchObject({ desk_id: DESK, local_restore: null, app_version: '0.1.0' });
    expect(body?.txs[0]).toMatchObject({ resend: false });
    expect(Object.keys(body?.txs[0]?.ops[0] ?? {}).sort()).toEqual(['action', 'hash', 'prev_hash', 'row', 'seq', 'table']);
    expect((await statusOf(db)).map((r) => [r.status, r.code])).toEqual([['applied', null], ['duplicate', null], ['rejected', 'bad_type'], ['held', null], ['conflict', null]]);
    expect(syncer.getStatus()).toMatchObject({ state: 'idle', pending: 0, chainSeq: 5, lastError: null });
    expect(syncer.getStatus().lastPushAt).not.toBeNull();
    // Answered txs are never resent.
    await syncer.runOnce();
    expect(api.pushes).toHaveLength(1);
  });

  it('pulls until a short page and keeps the cursor', async () => {
    const { store, api, syncer } = await setup();
    const page = (from: number) => Array.from({ length: 1000 }, (_, i) => ({ table: 'customers', row: { ...customer(from + i).row, created_at: 1, tx_id: id(1) } }));
    api.onPull = (req) => {
      if (req.after_server_seq === 0) return { rows: page(1), through: 1000 };
      if (req.after_server_seq === 1000) return { rows: page(1001).slice(0, 3), through: 1500 };
      return { rows: [], through: 1500 };
    };
    await syncer.runOnce();
    expect(api.pulls.map((p) => p.after_server_seq)).toEqual([0, 1000]);
    expect(api.pulls[0]).toMatchObject({ desk_id: DESK, include_own: false, limit: 1000 });
    expect(await store.getMeta('pulled_through')).toBe('1500');
    expect((await store.getMeta('last_pull_at')) !== null).toBe(true);
    await syncer.runOnce();
    expect(api.pulls.at(-1)?.after_server_seq).toBe(1500);
  });

  it('401 means revoked and stops for good', async () => {
    const { store, api, syncer } = await setup();
    await store.write([customer(1)]);
    api.onPush = () => Promise.reject(new DeskApiError(401, 'desk_revoked'));
    await syncer.runOnce();
    expect(syncer.getStatus()).toMatchObject({ state: 'revoked', lastError: 'desk_revoked', pending: 1 });
    await syncer.runOnce();
    expect(api.pushes).toHaveLength(1);
  });

  it('402 keeps the outbox, stops pushing, still pulls, and resumes when Cloud is back', async () => {
    const { store, api, syncer } = await setup();
    await store.write([customer(1)]);
    api.onPush = () => Promise.reject(new DeskApiError(402, 'cloud_expired'));
    await syncer.runOnce();
    expect(syncer.getStatus()).toMatchObject({ state: 'cloud_expired', pending: 1 });
    expect(api.pulls).toHaveLength(1);
    // Still expired: status is asked, push is not tried.
    api.onStatus = () => ({ desk_state: 'active', license: 'trial', cloud_until: '2020-01-01T00:00:00Z', needs_full_upload: false, keys: [], server_time: Date.parse('2026-01-01'), unseen_alerts: 0 });
    await syncer.runOnce();
    expect(api.pushes).toHaveLength(1);
    expect(syncer.getStatus().state).toBe('cloud_expired');
    // Renewed.
    api.onStatus = () => ({ desk_state: 'active', license: 'trial', cloud_until: null, needs_full_upload: false, keys: [], server_time: 1, unseen_alerts: 0 });
    api.onPush = (req) => ({ server_time: 1, chain_seq: 1, results: req.txs.map((t) => ({ tx_id: t.tx_id, status: 'applied' })) });
    await syncer.runOnce();
    expect(syncer.getStatus()).toMatchObject({ state: 'idle', pending: 0 });
  });

  it('429 waits for Retry-After and keeps the outbox', async () => {
    const { store, api, syncer } = await setup();
    await store.write([customer(1)]);
    api.onPush = () => Promise.reject(new DeskApiError(429, 'rate_limited', 17));
    await syncer.runOnce();
    expect(syncer.nextDelayMs).toBe(17_000);
    expect(syncer.getStatus()).toMatchObject({ lastError: 'rate_limited', pending: 1 });
  });

  it('backs off 1, 2, 4 ... 300 s on network and 5xx errors and resets on success', async () => {
    const { store, api, syncer } = await setup();
    await store.write([customer(1)]);
    let fail = true;
    api.onPush = (req) =>
      fail ? Promise.reject(new DeskApiError(0, 'network')) : { server_time: 1, chain_seq: 1, results: req.txs.map((t) => ({ tx_id: t.tx_id, status: 'applied' })) };
    const delays: number[] = [];
    for (let i = 0; i < 11; i++) {
      await syncer.runOnce();
      delays.push(syncer.nextDelayMs / 1000);
    }
    expect(delays).toEqual([1, 2, 4, 8, 16, 32, 64, 128, 256, 300, 300]);
    expect(syncer.getStatus()).toMatchObject({ state: 'offline', lastError: 'network' });
    api.onPush = () => Promise.reject(new DeskApiError(503, 'error'));
    await syncer.runOnce();
    expect(syncer.getStatus().state).toBe('offline');
    fail = false;
    api.onPush = (req) => ({ server_time: 1, chain_seq: 1, results: req.txs.map((t) => ({ tx_id: t.tx_id, status: 'applied' })) });
    await syncer.runOnce();
    expect(syncer.nextDelayMs).toBe(20_000);
    expect(syncer.getStatus()).toMatchObject({ state: 'idle', lastError: null, pending: 0 });
  });

  it('413 splits the batch in half; one tx that is still too big is rejected as too_large', async () => {
    const { store, api, syncer, db } = await setup();
    for (let n = 1; n <= 4; n++) await store.write([customer(n)]);
    const big = (await store.write([customer(5)])).tx_id;
    api.onPush = (req) => {
      if (req.txs.length > 2 || req.txs.some((t) => t.tx_id === big)) return Promise.reject(new DeskApiError(413, 'too_large'));
      return { server_time: 1, chain_seq: 0, results: req.txs.map((t) => ({ tx_id: t.tx_id, status: 'applied' })) };
    };
    await syncer.runOnce();
    expect(api.pushes.map((p) => p.txs.length)).toEqual([5, 3, 2, 1, 2, 1, 1]);
    const rows = await statusOf(db);
    expect(rows.map((r) => r.status)).toEqual(['applied', 'applied', 'applied', 'applied', 'rejected']);
    expect(rows[4]?.code).toBe('too_large');
    expect(syncer.getStatus().pending).toBe(0);
  });

  it('does not loop when the server answers nothing', async () => {
    const { store, api, syncer } = await setup();
    await store.write([customer(1)]);
    api.onPush = () => ({ server_time: 1, chain_seq: 0, results: [] });
    await syncer.runOnce();
    expect(api.pushes).toHaveLength(1);
    expect(syncer.getStatus().pending).toBe(1);
  });

  it('a blocked tx that is released later becomes applied', async () => {
    const { store, api, syncer, db } = await setup();
    const first = (await store.write([customer(1)])).tx_id;
    api.onPush = () => ({ server_time: 1, chain_seq: 1, results: [{ tx_id: first, status: 'blocked' }] });
    await syncer.runOnce();
    await store.write([customer(2)]);
    api.onPush = (req) => ({ server_time: 1, chain_seq: 2, results: [...req.txs.map((t) => ({ tx_id: t.tx_id, status: 'applied' })), { tx_id: first, status: 'applied' }] });
    await syncer.runOnce();
    expect((await statusOf(db)).map((r) => r.status)).toEqual(['applied', 'applied']);
  });
});

describe('makeBatches', () => {
  const tx = (n: number, ops: number, pad = 0) => ({
    tx_id: id(n),
    ops: Array.from({ length: ops }, (_, i) => ({ seq: n * 10_000 + i, tx_id: id(n), table: 'customers', action: 'insert', row: { pad: 'x'.repeat(pad) }, prev_hash: '0'.repeat(64), hash: '0'.repeat(64) })),
  });

  it('never splits a tx and keeps each batch within 500 ops', () => {
    const batches = makeBatches([tx(1, 300), tx(2, 300), tx(3, 200), tx(4, 300)]);
    expect(batches.map((b) => b.map((t) => t.ops.length))).toEqual([[300], [300, 200], [300]]);
  });

  it('sends a tx bigger than the limit alone', () => {
    const batches = makeBatches([tx(1, 1), tx(2, 600), tx(3, 1)]);
    expect(batches.map((b) => b.map((t) => t.tx_id))).toEqual([[id(1)], [id(2)], [id(3)]]);
  });

  it('keeps batches near 1 MB', () => {
    const batches = makeBatches([tx(1, 1, 400_000), tx(2, 1, 400_000), tx(3, 1, 400_000)]);
    expect(batches.map((b) => b.length)).toEqual([2, 1]);
  });
});

describe('Syncer.start', () => {
  beforeEach(() => vi.useFakeTimers());
  afterEach(() => vi.useRealTimers());

  it('runs at start, every 20 s, and on the online event; stop ends it', async () => {
    const { api, syncer } = await setup();
    syncer.start();
    await vi.advanceTimersByTimeAsync(1);
    expect(api.pulls).toHaveLength(1);
    await vi.advanceTimersByTimeAsync(20_000);
    expect(api.pulls).toHaveLength(2);
    globalThis.dispatchEvent(new Event('online'));
    await vi.advanceTimersByTimeAsync(1);
    expect(api.pulls).toHaveLength(3);
    syncer.stop();
    await vi.advanceTimersByTimeAsync(120_000);
    expect(api.pulls).toHaveLength(3);
  });

  it('runs one at a time: syncNow joins the run in progress', async () => {
    const { api, syncer } = await setup();
    let release: () => void = () => undefined;
    api.onPull = () => ({ rows: [], through: 0 });
    const gate = new Promise<void>((resolve) => (release = resolve));
    const original = api.pull;
    api.pull = async (req) => {
      await gate;
      return original(req);
    };
    const a = syncer.syncNow();
    const b = syncer.syncNow();
    release();
    await Promise.all([a, b]);
    expect(api.pulls).toHaveLength(1);
  });
});

describe('Syncer after a local write', () => {
  beforeEach(() => vi.useFakeTimers());
  afterEach(() => vi.useRealTimers());

  const run = async (ms: number) => vi.advanceTimersByTimeAsync(ms);

  it('pushes once, 3 s after the last write of a burst', async () => {
    const { store, api, syncer } = await setup();
    syncer.start();
    await run(6_000); // past the minimum gap after the first run
    expect(api.pushes).toHaveLength(0);
    await store.write([customer(1)]);
    await run(2_000);
    await store.write([customer(2)]);
    await run(WRITE_DEBOUNCE_MS - 1);
    expect(api.pushes).toHaveLength(0);
    await run(2);
    expect(api.pushes).toHaveLength(1);
    expect(api.pushes[0]?.txs).toHaveLength(2);
    syncer.stop();
  });

  it('runs at most 10 s after the first write of a burst', async () => {
    const { store, api, syncer } = await setup();
    syncer.start();
    await run(6_000);
    await store.write([customer(1)]);
    for (let n = 2; n <= 4; n++) {
      await run(2_500);
      await store.write([customer(n)]);
    }
    expect(api.pushes).toHaveLength(0); // 7.5 s in: still debouncing
    await run(WRITE_MAX_WAIT_MS - 7_500 + 100);
    expect(api.pushes).toHaveLength(1); // the 10 s cap, although writes kept coming
    expect(api.pushes[0]?.txs).toHaveLength(4);
    syncer.stop();
  });

  it('does not run sooner while in backoff', async () => {
    const { store, api, syncer } = await setup();
    api.onPull = () => {
      throw new DeskApiError(500, 'server');
    };
    syncer.start();
    await run(7_100); // runs at 0, 1, 3 and 7 s; the next backoff is 8 s
    const before = api.pulls.length;
    expect(before).toBe(4);
    await store.write([customer(1)]);
    await run(WRITE_DEBOUNCE_MS + 200); // 10.3 s: the write waited for the backoff timer
    expect(api.pulls).toHaveLength(before);
    await run(5_000); // 15.3 s: the backoff timer ran
    expect(api.pulls).toHaveLength(before + 1);
    syncer.stop();
  });

  it('is unsubscribed after stop', async () => {
    const { store, api, syncer } = await setup();
    syncer.start();
    await run(1);
    await store.write([customer(1)]);
    syncer.stop();
    await run(30_000);
    expect(api.pushes).toHaveLength(0);
    await store.write([customer(2)]);
    await run(30_000);
    expect(api.pushes).toHaveLength(0);
  });

  it('does not run on a write when revoked', async () => {
    const { store, api, syncer } = await setup();
    syncer.start();
    await run(6_000);
    api.onPull = () => ({ rows: [], through: 0 });
    await store.write([customer(1)]);
    api.onPull = () => {
      throw new DeskApiError(401, 'desk_revoked');
    };
    await syncer.syncNow(); // revoked before the debounce fires
    expect(syncer.getStatus().state).toBe('revoked');
    const before = api.pulls.length;
    await run(6_000);
    expect(api.pulls).toHaveLength(before);
    syncer.stop();
  });
});
