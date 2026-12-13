// The syncer's part of backups and restores: `local_restore`, `include_own`,
// snapshots, local copies and new backup keys.
import { describe, expect, it, vi } from 'vitest';
import { DeskApiError, type PullRequest, type PushRequest, type PushResult, type StatusResult } from '../../src/desksync/api';
import { CASH_CLOSE_META } from '../../src/desksync/cash';
import { DeskStore } from '../../src/desksync/store';
import { Syncer } from '../../src/desksync/sync';
import { fakeBackup } from './fakeBackup';
import { customer } from './fixtures';
import { memorySecrets } from './memorySecrets';
import { nodeSqliteDb } from './nodeDb';

const DESK = '0194a1b2-0000-7000-8000-0000000000d0';
// 10:00 local, Dec 9 2026 (after 03:00).
const NOON = new Date(2026, 11, 9, 10, 0, 0, 0).getTime();

class Api {
  pushes: PushRequest[] = [];
  pulls: PullRequest[] = [];
  puts: { bytes: number }[] = [];
  onPush: (req: PushRequest) => PushResult | Promise<PushResult> = (req) => ({ server_time: 1, chain_seq: 0, results: req.txs.map((t) => ({ tx_id: t.tx_id, status: 'applied' })) });
  onPull: (req: PullRequest) => { rows: { table: string; row: Record<string, unknown> }[]; through: number } = () => ({ rows: [], through: 0 });
  onStatus: () => StatusResult = () => ({ desk_state: 'active', license: 'trial', cloud_until: null, needs_full_upload: false, keys: [], server_time: NOON, unseen_alerts: 0 });
  onPut: () => Promise<{ url: string; path: string }> = () => Promise.resolve({ url: 'https://abc.supabase.co/storage/v1/object/upload/sign/desk-snapshots/x?token=t', path: 'x' });
  push = async (req: PushRequest) => {
    this.pushes.push(req);
    return this.onPush(req);
  };
  pull = (req: PullRequest) => {
    this.pulls.push(req);
    return Promise.resolve(this.onPull(req));
  };
  status = () => Promise.resolve(this.onStatus());
  snapshotPutUrl = (req: { bytes: number }) => {
    this.puts.push(req);
    return this.onPut();
  };
  snapshotGetUrl = () => Promise.reject(new Error('unused'));
}

async function setup(withBackup = false) {
  const db = nodeSqliteDb();
  const store = new DeskStore(db);
  await store.setMeta('desk_id', DESK);
  await store.setMeta('pulled_through', '0');
  const api = new Api();
  const secrets = memorySecrets();
  const backup = fakeBackup(db, () => NOON);
  let now = NOON;
  const fetchFn = vi.fn<typeof fetch>(() => Promise.resolve(new Response(null, { status: 200 })));
  const syncer = new Syncer({ store, api, clock: () => now, ...(withBackup ? { backup, secrets, fetch: fetchFn } : {}) });
  return { db, store, api, syncer, secrets, backup, fetchFn, advance: (ms: number) => (now += ms) };
}

describe('local_restore on the push', () => {
  const marker = JSON.stringify({ at: 1_765_300_000_000, copy_seq: 41 });

  it('is sent once with the next push and cleared only after the server answered', async () => {
    const { store, api, syncer } = await setup();
    await store.write([customer(1)]);
    await store.setMeta('local_restore', marker);
    api.onPush = () => {
      throw new DeskApiError(500, 'error');
    };
    await syncer.runOnce();
    expect(api.pushes[0]?.local_restore).toEqual({ at: 1_765_300_000_000, copy_seq: 41 });
    expect(await store.getMeta('local_restore')).toBe(marker); // the push failed: kept
    api.onPush = (req) => ({ server_time: 1, chain_seq: 0, results: req.txs.map((t) => ({ tx_id: t.tx_id, status: 'applied' })) });
    await syncer.runOnce();
    expect(api.pushes[1]?.local_restore).toEqual({ at: 1_765_300_000_000, copy_seq: 41 });
    expect(await store.getMeta('local_restore')).toBeNull();
    await store.write([customer(2)]);
    await syncer.runOnce();
    expect(api.pushes[2]?.local_restore).toBeNull();
  });

  it('is sent in an empty push when nothing is waiting', async () => {
    const { store, api, syncer } = await setup();
    await store.setMeta('local_restore', marker);
    await syncer.runOnce();
    expect(api.pushes).toHaveLength(1);
    expect(api.pushes[0]).toMatchObject({ txs: [], local_restore: { copy_seq: 41 } });
    expect(await store.getMeta('local_restore')).toBeNull();
    await syncer.runOnce();
    expect(api.pushes).toHaveLength(1);
  });

  it('stays in meta while Cloud is expired (402)', async () => {
    const { store, api, syncer } = await setup();
    await store.setMeta('local_restore', marker);
    api.onPush = () => {
      throw new DeskApiError(402, 'cloud_expired');
    };
    api.onStatus = () => ({ desk_state: 'active', license: 'trial', cloud_until: '2020-01-01T00:00:00Z', needs_full_upload: false, keys: [], server_time: NOON, unseen_alerts: 0 });
    await syncer.runOnce();
    expect(syncer.getStatus().state).toBe('cloud_expired');
    expect(await store.getMeta('local_restore')).toBe(marker);
  });

  it('drops a malformed marker instead of sending it', async () => {
    for (const bad of ['not json', '{"at":-1,"copy_seq":1}', '{"at":1}', '[]', 'null', '{"at":"1","copy_seq":2}']) {
      const { store, api, syncer } = await setup();
      await store.setMeta('local_restore', bad);
      await syncer.runOnce();
      expect(api.pushes.every((p) => p.local_restore === null), bad).toBe(true);
      expect(await store.getMeta('local_restore'), bad).toBeNull();
    }
  });

  it('is sent once even when a batch is split after a 413', async () => {
    const { store, api, syncer } = await setup();
    await store.write([customer(1)]);
    await store.write([customer(2)]);
    await store.setMeta('local_restore', marker);
    let first = true;
    api.onPush = (req) => {
      if (first) {
        first = false;
        throw new DeskApiError(413, 'too_large');
      }
      return { server_time: 1, chain_seq: 0, results: req.txs.map((t) => ({ tx_id: t.tx_id, status: 'applied' })) };
    };
    await syncer.runOnce();
    expect(api.pushes.filter((p) => p.local_restore !== null)).toHaveLength(2); // the refused try, then the first half
    expect(api.pushes.at(-1)?.local_restore).toBeNull();
    expect(await store.getMeta('local_restore')).toBeNull();
  });
});

describe('include_own on the pull', () => {
  it('is on while pull_include_own is 1 and cleared after the short page', async () => {
    const { store, api, syncer } = await setup();
    await store.setMeta('pull_include_own', '1');
    await syncer.runOnce();
    expect(api.pulls[0]?.include_own).toBe(true);
    expect(await store.getMeta('pull_include_own')).toBeNull();
    await syncer.runOnce();
    expect(api.pulls[1]?.include_own).toBe(false);
  });

  it('stays on across full pages and a failure, and is cleared on the last page', async () => {
    const { store, api, syncer } = await setup();
    await store.setMeta('pull_include_own', '1');
    const rows = Array.from({ length: 1000 }, () => ({ table: 'unknown_table', row: { id: 'x' } }));
    let calls = 0;
    api.onPull = (req) => {
      calls += 1;
      if (calls === 1) return { rows, through: 1000 };
      if (calls === 2) throw new DeskApiError(500, 'error');
      return { rows: [], through: req.after_server_seq };
    };
    await syncer.runOnce();
    expect(await store.getMeta('pull_include_own')).toBe('1');
    expect(await store.getMeta('pulled_through')).toBe('1000');
    await syncer.runOnce();
    expect(api.pulls.map((p) => [p.after_server_seq, p.include_own])).toEqual([[0, true], [1000, true], [1000, true]]);
    expect(await store.getMeta('pull_include_own')).toBeNull();
  });

  it('pullForRestore pages with include_own and never pushes', async () => {
    const { store, api, syncer } = await setup();
    await store.write([customer(1)]);
    await store.setMeta('pull_include_own', '1');
    await syncer.pullForRestore();
    expect(api.pushes).toHaveLength(0);
    expect(api.pulls[0]?.include_own).toBe(true);
    expect(await store.getMeta('pull_include_own')).toBeNull();
  });
});

describe('a Cloud restore in progress', () => {
  it('pauses push, pull and backups until it finishes', async () => {
    const { store, api, syncer, backup } = await setup(true);
    await store.write([customer(1)]);
    await store.setMeta('restore_step', 'pull');
    await syncer.runOnce();
    expect(api.pushes).toHaveLength(0);
    expect(api.pulls).toHaveLength(0);
    expect(backup.copies.size).toBe(0);
    expect(syncer.getStatus().restoreStep).toBe('pull');
    await store.deleteMeta('restore_step');
    await syncer.runOnce();
    expect(api.pushes).toHaveLength(1);
    expect(syncer.getStatus().restoreStep).toBeNull();
  });
});

describe('backups after a sync', () => {
  it('makes a local copy and uploads a snapshot once per day', async () => {
    const { store, api, syncer, backup, fetchFn } = await setup(true);
    await store.write([customer(1)]);
    await syncer.runOnce();
    expect(backup.copies.size).toBe(1);
    expect(api.puts).toHaveLength(1);
    expect(fetchFn).toHaveBeenCalledTimes(1);
    expect(syncer.getStatus()).toMatchObject({ lastSnapshotAt: NOON, lastLocalCopyAt: NOON, lastSnapshotError: null, lastLocalError: null });
    await syncer.runOnce();
    expect(backup.copies.size).toBe(1);
    expect(api.puts).toHaveLength(1);
  });

  it('a cash close makes a snapshot due when the last one is over 20 h old (once)', async () => {
    const { store, api, syncer, advance } = await setup(true);
    // 02:00 the next day, the last snapshot at 05:00 the day before (21 h): not due by the daily rule.
    advance(16 * 3_600_000);
    await store.setMeta('last_snapshot_at', String(NOON - 5 * 3_600_000));
    await store.write([customer(1)]);
    await syncer.runOnce();
    expect(api.puts).toHaveLength(0);
    await store.setMeta(CASH_CLOSE_META, '1');
    await syncer.runOnce();
    expect(api.puts).toHaveLength(1);
    expect(await store.getMeta(CASH_CLOSE_META)).toBeNull();
    await syncer.runOnce();
    expect(api.puts).toHaveLength(1);
  });

  it('a cash close with a fresh snapshot just clears the mark', async () => {
    const { store, api, syncer } = await setup(true);
    await store.setMeta('last_snapshot_at', String(NOON - 3_600_000));
    await store.setMeta(CASH_CLOSE_META, '1');
    await syncer.runOnce();
    expect(api.puts).toHaveLength(0);
    expect(await store.getMeta(CASH_CLOSE_META)).toBeNull();
  });

  it('runs a local copy offline but no snapshot', async () => {
    const { store, api, syncer, backup } = await setup(true);
    api.onPush = () => {
      throw new DeskApiError(0, 'network');
    };
    await store.write([customer(1)]);
    await syncer.runOnce();
    expect(syncer.getStatus().state).toBe('offline');
    expect(backup.copies.size).toBe(1);
    expect(api.puts).toHaveLength(0);
  });

  it('runs a local copy when Cloud has expired and skips the snapshot', async () => {
    const { store, api, syncer, backup } = await setup(true);
    api.onPush = () => {
      throw new DeskApiError(402, 'cloud_expired');
    };
    api.onStatus = () => ({ desk_state: 'active', license: 'trial', cloud_until: '2020-01-01T00:00:00Z', needs_full_upload: false, keys: [], server_time: NOON, unseen_alerts: 0 });
    await store.write([customer(1)]);
    await syncer.runOnce();
    expect(syncer.getStatus().state).toBe('cloud_expired');
    expect(backup.copies.size).toBe(1);
    expect(api.puts).toHaveLength(0);
  });

  it('skips the snapshot quietly when the URL request says 402', async () => {
    const { api, syncer, backup, fetchFn } = await setup(true);
    api.onPut = () => Promise.reject(new DeskApiError(402, 'cloud_expired'));
    await syncer.runOnce();
    expect(fetchFn).not.toHaveBeenCalled();
    expect(backup.copies.size).toBe(1); // local copies continue
    expect(syncer.getStatus()).toMatchObject({ state: 'cloud_expired', lastSnapshotError: null });
  });

  it('records a failed upload as a code, never throws, and retries after a pause', async () => {
    const { api, syncer, fetchFn, advance } = await setup(true);
    fetchFn.mockResolvedValueOnce(new Response(null, { status: 500 }));
    await syncer.runOnce();
    expect(syncer.getStatus()).toMatchObject({ lastSnapshotError: 'upload_failed', lastSnapshotAt: null });
    advance(60_000);
    await syncer.runOnce();
    expect(api.puts).toHaveLength(1); // paused: no second try after one minute
    advance(10 * 60_000);
    await syncer.runOnce();
    expect(api.puts).toHaveLength(2);
    expect(syncer.getStatus()).toMatchObject({ lastSnapshotError: null });
    expect(syncer.getStatus().lastSnapshotAt).not.toBeNull();
  });

  it('records a failed local copy as a short code', async () => {
    const { syncer, backup } = await setup(true);
    // Tauri rejects with the Rust error code, a plain string.
    // eslint-disable-next-line @typescript-eslint/prefer-promise-reject-errors
    backup.localMake = () => Promise.reject('no_keys');
    await syncer.runOnce();
    expect(syncer.getStatus().lastLocalError).toBe('no_keys');
    expect(syncer.getStatus().state).toBe('idle');
  });

  it('keeps new backup keys from status (a rotation) before the snapshot', async () => {
    const { api, syncer, secrets } = await setup(true);
    const keys = [{ key_id: 'a', key: 'QQ==' }, { key_id: 'b', key: 'Qg==' }];
    api.onStatus = () => ({ desk_state: 'active', license: 'trial', cloud_until: null, needs_full_upload: false, keys, server_time: NOON, unseen_alerts: 0 });
    await syncer.runOnce();
    expect(JSON.parse((await secrets.get('backup_keys')) ?? '[]')).toEqual(keys);
  });

  it('does nothing without a backup dependency', async () => {
    const { api, syncer } = await setup(false);
    await syncer.runOnce();
    expect(api.puts).toHaveLength(0);
    expect(syncer.getStatus().lastSnapshotAt).toBeNull();
  });
});
