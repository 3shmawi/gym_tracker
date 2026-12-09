import { describe, expect, it, vi } from 'vitest';
import { DeskApiError } from '../../src/desksync/api';
import { localCopyDue, makeLocalCopy, restoreFromCloud, RestoreError, snapshotDue, syncKeys, uploadSnapshot, type BackupDeps, type RestoreDeps } from '../../src/desksync/backup';
import { DeskStore } from '../../src/desksync/store';
import { Syncer } from '../../src/desksync/sync';
import { fakeBackup } from './fakeBackup';
import { FakeServer } from './fakeServer';
import { customer, id, product, saleOps, verifyChain } from './fixtures';
import { memorySecrets } from './memorySecrets';
import { nodeSqliteDb } from './nodeDb';

const at = (h: number, m = 0, day = 9) => new Date(2026, 11, day, h, m, 0, 0).getTime();

describe('snapshotDue', () => {
  it('is due when there is no snapshot yet', () => {
    expect(snapshotDue(at(10), null)).toBe(true);
  });

  it('is due at the first run after 03:00 when the last one is before today 03:00', () => {
    expect(snapshotDue(at(3, 0), at(2, 59, 8))).toBe(true);
    expect(snapshotDue(at(9), at(14, 0, 8))).toBe(true);
    expect(snapshotDue(at(9), at(2, 0))).toBe(true);
  });

  it('is not due again the same business day', () => {
    expect(snapshotDue(at(9), at(3, 0))).toBe(false);
    expect(snapshotDue(at(23, 59), at(9))).toBe(false);
  });

  it('keeps yesterday as the business day before 03:00 (midnight to 03:00)', () => {
    expect(snapshotDue(at(0, 5), at(10, 0, 8))).toBe(false);
    expect(snapshotDue(at(2, 59), at(3, 0, 8))).toBe(false);
    expect(snapshotDue(at(2, 59), at(2, 0, 8))).toBe(true);
    expect(snapshotDue(at(3, 0), at(2, 59))).toBe(true);
  });

  it('is also due at cash close when the last one is over 20 h old', () => {
    const last = at(10);
    expect(snapshotDue(at(23), last, true)).toBe(false); // 13 h
    expect(snapshotDue(at(6, 1, 10), last, true)).toBe(true); // 20 h 1 min, same business day
    expect(snapshotDue(at(6, 0, 10), last, true)).toBe(false); // exactly 20 h
    expect(snapshotDue(at(6, 1, 10), last, false)).toBe(false);
    expect(snapshotDue(at(23), null, true)).toBe(true);
  });
});

describe('localCopyDue', () => {
  it('is due once per local day', () => {
    expect(localCopyDue(at(10), null)).toBe(true);
    expect(localCopyDue(at(10), at(0, 0))).toBe(false);
    expect(localCopyDue(at(23, 59), at(0, 1))).toBe(false);
    expect(localCopyDue(at(0, 1, 10), at(23, 59))).toBe(true);
    expect(localCopyDue(at(10), at(9, 0, 8))).toBe(true);
  });
});

function backupDeps(over: Partial<BackupDeps> = {}) {
  const db = nodeSqliteDb();
  const store = new DeskStore(db);
  const backup = fakeBackup(db, () => at(10));
  const put = vi.fn((_: { bytes: number }) => Promise.resolve({ url: 'https://abc.supabase.co/storage/v1/object/upload/sign/desk-snapshots/g/d/1.bin?token=t', path: 'g/d/1.bin' }));
  const fetchFn = vi.fn((..._: Parameters<typeof fetch>) => Promise.resolve(new Response(null, { status: 200 })));
  const deps: BackupDeps = { store, backup, api: { snapshotPutUrl: put, snapshotGetUrl: () => Promise.reject(new Error('unused')) }, fetch: fetchFn, clock: () => at(10), ...over };
  return { db, store, backup, put, fetchFn, deps };
}

describe('makeLocalCopy', () => {
  it('records the time of the copy', async () => {
    const { store, deps, backup } = backupDeps();
    const made = await makeLocalCopy(deps);
    expect(made.name).toMatch(/^\d{13}\.azmbak$/);
    expect(await store.getMeta('last_local_copy_at')).toBe(String(at(10)));
    expect(backup.copies.size).toBe(1);
  });
});

describe('uploadSnapshot', () => {
  it('makes the snapshot, asks for a signed URL with its size and PUTs the bytes', async () => {
    const { store, deps, put, fetchFn } = backupDeps();
    expect(await uploadSnapshot(deps)).toBe('uploaded');
    const body = fetchFn.mock.calls[0]?.[1]?.body as Uint8Array;
    expect(put).toHaveBeenCalledWith({ bytes: body.length });
    const [url, init] = fetchFn.mock.calls[0] ?? [];
    expect(url).toContain('/object/upload/sign/desk-snapshots/');
    expect(init?.method).toBe('PUT');
    expect(init?.headers).toEqual({ 'x-upsert': 'false', 'cache-control': 'max-age=3600', 'content-type': 'application/octet-stream' });
    expect(await store.getMeta('last_snapshot_at')).toBe(String(at(10)));
  });

  it('skips quietly on 402 (Cloud expired) and records nothing', async () => {
    const { store, deps, fetchFn } = backupDeps();
    deps.api.snapshotPutUrl = () => Promise.reject(new DeskApiError(402, 'cloud_expired'));
    expect(await uploadSnapshot(deps)).toBe('cloud_expired');
    expect(fetchFn).not.toHaveBeenCalled();
    expect(await store.getMeta('last_snapshot_at')).toBeNull();
  });

  it('fails with a code when the PUT is refused or the network is down', async () => {
    const { store, deps } = backupDeps({ fetch: () => Promise.resolve(new Response(null, { status: 403 })) });
    await expect(uploadSnapshot(deps)).rejects.toMatchObject({ status: 403, code: 'upload_failed' });
    const down = backupDeps({ fetch: () => Promise.reject(new TypeError('boom')) });
    await expect(uploadSnapshot(down.deps)).rejects.toMatchObject({ status: 0, code: 'network' });
    expect(await store.getMeta('last_snapshot_at')).toBeNull();
  });
});

describe('syncKeys', () => {
  it('stores keys the desk lacks (a rotation) and leaves matching ones alone', async () => {
    const secrets = memorySecrets();
    const server = new FakeServer();
    const old = { key_id: 'a', key: 'QQ==' };
    await secrets.set('backup_keys', JSON.stringify([old]));
    server.keys = [old, { key_id: 'b', key: 'Qg==' }];
    await syncKeys(server, secrets, 'desk');
    expect(JSON.parse((await secrets.get('backup_keys')) ?? '[]')).toEqual(server.keys);
    const set = vi.spyOn(secrets, 'set');
    await syncKeys(server, secrets, 'desk');
    expect(set).not.toHaveBeenCalled();
    server.keys = [];
    await syncKeys(server, secrets, 'desk');
    expect(set).not.toHaveBeenCalled();
  });
});

// ---- the Cloud restore -------------------------------------------------------

function restoreRig() {
  const db = nodeSqliteDb();
  const store = new DeskStore(db);
  const backup = fakeBackup(db, () => at(10));
  const pull = vi.fn(() => Promise.resolve());
  const getUrl = vi.fn(() => Promise.resolve({ url: 'https://dl.example/s', path: 'g/d/1.bin' }));
  const downloaded = new Uint8Array([1, 2, 3]);
  const fetchFn = vi.fn(() => Promise.resolve(new Response(downloaded)));
  const deps: RestoreDeps = { store, backup, api: { snapshotPutUrl: () => Promise.reject(new Error('unused')), snapshotGetUrl: getUrl }, fetch: fetchFn, pull };
  return { db, store, backup, pull, getUrl, fetchFn, deps };
}

describe('restoreFromCloud', () => {
  it('runs download, renumber, pull in order and clears restore_step', async () => {
    const { store, backup, pull, deps } = restoreRig();
    // The "downloaded" snapshot comes from another PC.
    const other = nodeSqliteDb();
    const otherStore = new DeskStore(other);
    await otherStore.write([customer(1)]);
    await otherStore.setMeta('pulled_through', '7');
    const snapshot = await fakeBackup(other, () => at(9)).snapshotMake();
    const bytes = await fakeBackup(other).take(snapshot.token).catch(() => null);
    expect(bytes).toBeNull(); // each fake holds its own tokens; use the same instance below
    const maker = fakeBackup(other, () => at(9));
    const made = await maker.snapshotMake();
    deps.fetch = () => maker.take(made.token).then((b) => new Response(b as BodyInit));
    const steps: string[] = [];
    await store.setMetaMany({ desk_id: 'D2', gym_id: 'g', pulled_through: '0' });
    await restoreFromCloud(deps, (s) => steps.push(s));
    expect(steps).toEqual(['download', 'renumber', 'pull', 'done']);
    expect(backup.restoredSnapshots).toBe(1);
    expect(pull).toHaveBeenCalledTimes(1);
    expect(await store.getMeta('restore_step')).toBeNull();
    expect(await store.getMeta('desk_id')).toBe('D2'); // identity kept
    expect(await store.getMeta('pulled_through')).toBe('7');
    expect(await store.getMeta('pull_include_own')).toBe('1');
    expect(await store.pendingCount()).toBe(1);
    expect((await store.tip()).seq).toBe(1);
  });

  it('with no snapshot (404 none) pulls everything from 0 with include_own', async () => {
    const { store, backup, pull, getUrl, deps } = restoreRig();
    getUrl.mockRejectedValue(new DeskApiError(404, 'none'));
    await store.setMeta('desk_id', 'D2');
    await store.setMeta('pulled_through', '55');
    await restoreFromCloud(deps);
    expect(backup.restoredSnapshots).toBe(0);
    expect(pull).toHaveBeenCalledTimes(1);
    expect(await store.getMeta('pulled_through')).toBe('0');
    expect(await store.getMeta('pull_include_own')).toBe('1');
    expect(await store.getMeta('restore_step')).toBeNull();
  });

  it('refuses a PC that already has data, but not a resume', async () => {
    const { store, deps } = restoreRig();
    await store.write([customer(1)]);
    await expect(restoreFromCloud(deps)).rejects.toBeInstanceOf(RestoreError);
    await expect(restoreFromCloud(deps)).rejects.toMatchObject({ code: 'not_empty' });
    expect(await store.getMeta('restore_step')).toBeNull();
  });

  it('resumes at download after a failed download', async () => {
    const { store, backup, pull, fetchFn, deps } = restoreRig();
    fetchFn.mockRejectedValueOnce(new TypeError('offline'));
    await expect(restoreFromCloud(deps)).rejects.toMatchObject({ code: 'network' });
    expect(await store.getMeta('restore_step')).toBe('download');
    backup.copies.clear();
    await restoreFromCloud(deps);
    expect(backup.restoredSnapshots).toBe(1);
    expect(pull).toHaveBeenCalledTimes(1);
  });

  it('resumes at renumber without downloading again', async () => {
    const { store, backup, getUrl, pull, deps } = restoreRig();
    const spy = vi.spyOn(store, 'renumberUnsent').mockRejectedValueOnce(new Error('disk'));
    await expect(restoreFromCloud(deps)).rejects.toThrow('disk');
    expect(await store.getMeta('restore_step')).toBe('renumber');
    expect(pull).not.toHaveBeenCalled();
    await restoreFromCloud(deps);
    expect(getUrl).toHaveBeenCalledTimes(1);
    expect(backup.restoredSnapshots).toBe(1);
    expect(spy).toHaveBeenCalledTimes(2);
    expect(pull).toHaveBeenCalledTimes(1);
  });

  it('resumes at pull without restoring or renumbering again', async () => {
    const { store, backup, getUrl, pull, deps } = restoreRig();
    pull.mockRejectedValueOnce(new DeskApiError(0, 'network'));
    await expect(restoreFromCloud(deps)).rejects.toMatchObject({ code: 'network' });
    expect(await store.getMeta('restore_step')).toBe('pull');
    const renumber = vi.spyOn(store, 'renumberUnsent');
    const steps: string[] = [];
    await restoreFromCloud(deps, (s) => steps.push(s));
    expect(steps).toEqual(['pull', 'done']);
    expect(getUrl).toHaveBeenCalledTimes(1);
    expect(backup.restoredSnapshots).toBe(1);
    expect(renumber).not.toHaveBeenCalled();
    expect(pull).toHaveBeenCalledTimes(2);
    expect(await store.getMeta('restore_step')).toBeNull();
  });

  it('picks up rotated keys once when the snapshot key is unknown', async () => {
    const { backup, deps } = restoreRig();
    backup.failNextRestoreWith = 'unknown_key';
    const refreshKeys = vi.fn(() => Promise.resolve());
    await restoreFromCloud({ ...deps, refreshKeys });
    expect(refreshKeys).toHaveBeenCalledTimes(1);
    expect(backup.restoredSnapshots).toBe(1);
    // Without a way to refresh, or on any other code, the error comes out.
    const again = restoreRig();
    again.backup.failNextRestoreWith = 'unknown_key';
    await expect(restoreFromCloud(again.deps)).rejects.toBe('unknown_key');
    expect(await again.store.getMeta('restore_step')).toBe('download');
  });

  it('fails when the download answers an error status', async () => {
    const { deps, fetchFn } = restoreRig();
    fetchFn.mockResolvedValueOnce(new Response(null, { status: 404 }));
    await expect(restoreFromCloud(deps)).rejects.toMatchObject({ code: 'download_failed' });
  });
});

// ---- snapshot + pull = the original --------------------------------------------

const BUSINESS = ['customers', 'products', 'sales', 'sale_lines', 'stock_moves', 'payments'];

function rowsOf(db: ReturnType<typeof nodeSqliteDb>, table: string) {
  return db.raw.prepare(`SELECT * FROM "${table}" ORDER BY id`).all();
}

describe('snapshot + pull = the original', () => {
  it('restores rows created offline before the snapshot, later pushes and updates', async () => {
    const server = new FakeServer();
    const clock = () => at(10);

    // PC 1 works and syncs.
    const db1 = nodeSqliteDb();
    const store1 = new DeskStore(db1);
    await store1.setMetaMany({ desk_id: 'D1', gym_id: 'g', pulled_through: '0' });
    const backup1 = fakeBackup(db1, clock);
    const syncer1 = new Syncer({ store: store1, api: server, clock });
    await store1.write([customer(1)]);
    await store1.write([customer(2)]);
    await store1.write([product(3)]);
    await store1.write(saleOps(10, id(1), id(3)));
    await syncer1.runOnce();
    // A row made offline before the snapshot: it sits in the outbox.
    await store1.write([customer(20)]);
    const made = await backup1.snapshotMake();
    const sealed = await backup1.take(made.token);
    expect(made.snapshot_pulled_through).toBeGreaterThan(0);

    // After the snapshot: the offline row is pushed, a row is updated, a new row appears.
    await syncer1.runOnce();
    await store1.write([{ table: 'customers', action: 'update', row: { id: id(1), staff_id: id(99), name: 'Renamed', updated_at: 1_765_300_000_999 } }]);
    await store1.write([customer(21)]);
    await syncer1.runOnce();
    expect(await store1.pendingCount()).toBe(0);

    // PC 2 is paired fresh and restores.
    const db2 = nodeSqliteDb();
    const store2 = new DeskStore(db2);
    await store2.setMetaMany({ desk_id: 'D2', gym_id: 'g', pulled_through: '0' });
    const backup2 = fakeBackup(db2, clock);
    const syncer2 = new Syncer({ store: store2, api: server, clock });
    await restoreFromCloud({
      store: store2,
      backup: backup2,
      api: { snapshotPutUrl: () => Promise.reject(new Error('unused')), snapshotGetUrl: () => Promise.resolve({ url: 'https://dl.example/s', path: 'p' }) },
      fetch: () => Promise.resolve(new Response(sealed as BodyInit)),
      pull: () => syncer2.pullForRestore(),
    });

    for (const table of BUSINESS) expect(rowsOf(db2, table), table).toEqual(rowsOf(db1, table));
    expect(rowsOf(db2, 'customers')).toHaveLength(5);
    // Only the snapshot's unsent tx is left, on a new chain that verifies.
    expect(await verifyChain(db2)).toBe(1);
    expect(await store2.pendingCount()).toBe(1);
    expect(await store2.getMeta('pull_include_own')).toBeNull();
    expect(await store2.getMeta('restore_step')).toBeNull();

    // Both PCs send the same tx: the server calls it a duplicate and nothing changes.
    await syncer2.runOnce();
    const answers = await db2.query<{ status: string }>('SELECT status FROM outbox');
    expect(answers).toEqual([{ status: 'duplicate' }]);
    for (const table of BUSINESS) expect(rowsOf(db2, table), table).toEqual(rowsOf(db1, table));
    expect(server.pullRequests.some((r) => r.include_own)).toBe(true);
  });

  it('a local-copy restore catches up through include_own', async () => {
    const server = new FakeServer();
    const clock = () => at(10);
    const db = nodeSqliteDb();
    const store = new DeskStore(db);
    await store.setMetaMany({ desk_id: 'D1', gym_id: 'g', pulled_through: '0' });
    const backup = fakeBackup(db, clock);
    const syncer = new Syncer({ store, api: server, clock });
    await store.write([customer(1)]);
    await syncer.runOnce();
    const copy = await backup.localMake();
    // Work after the copy reaches the server, then the file is lost to the copy.
    await store.write([customer(2)]);
    await store.write([customer(3)]);
    await syncer.runOnce();
    const before = rowsOf(db, 'customers');
    await backup.localRestore(copy.name);
    expect(rowsOf(db, 'customers')).toHaveLength(1);
    await syncer.runOnce();
    expect(rowsOf(db, 'customers')).toEqual(before);
    expect(await store.getMeta('local_restore')).toBeNull();
    expect(await store.getMeta('pull_include_own')).toBeNull();
    expect(server.pullRequests.at(-1)?.include_own).toBe(true);
  });
});
