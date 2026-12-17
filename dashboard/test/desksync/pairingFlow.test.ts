import { describe, expect, it, vi } from 'vitest';
import { DeskApiError, type PairResult } from '../../src/desksync/api';
import { completePairing, pairingCode, pairingStep, PairingError, type CompletePairingDeps, type PairingProgress } from '../../src/desksync/pairing';
import { PERMISSIONS } from '../../src/desksync/staff';
import { DeskStore } from '../../src/desksync/store';
import { fakeBackup } from './fakeBackup';
import { fakePin } from './fakePin';
import { id } from './fixtures';
import { memorySecrets } from './memorySecrets';
import { nodeSqliteDb } from './nodeDb';

const paired: PairResult = {
  desk_id: '0194a1b2-0000-7000-8000-0000000000d0',
  keys: [{ key_id: 'k1', key: 'secret-backup-key' }],
  gym: { id: '0194a1b2-0000-7000-8000-0000000000b0', name: 'Iron Gym' },
  has_snapshot: false,
};

/** [snapshotWithOwner]: the Cloud has a snapshot of an older PC that already has an owner row. */
async function rig(options: { snapshotWithOwner?: boolean } = {}) {
  const db = nodeSqliteDb();
  const store = new DeskStore(db, () => 1_765_300_000_000);
  const backup = fakeBackup(db, () => 5);
  const pin = fakePin();
  let snapshot: Uint8Array | null = null;
  if (options.snapshotWithOwner === true) {
    const other = nodeSqliteDb();
    other.raw.exec(
      `INSERT INTO desk_staff (id, created_at, staff_id, tx_id, name, role, permissions, active, updated_at) VALUES ('${id(7)}', 1, '${id(7)}', 'tx', 'Old owner', 'owner', '[]', 1, 1)`,
    );
    const maker = fakeBackup(other, () => 4);
    snapshot = await maker.take((await maker.snapshotMake()).token);
  }
  const pairCall = vi.fn<(code: string, name: string, keyHash: string) => Promise<PairResult>>(() => Promise.resolve(paired));
  const getUrl = vi.fn(() => (snapshot === null ? Promise.reject(new DeskApiError(404, 'none')) : Promise.resolve({ url: 'https://dl.example/s', path: 'p' })));
  const fetchFn = vi.fn<typeof fetch>(() => Promise.resolve(new Response((snapshot ?? new Uint8Array()) as BodyInit)));
  const pull = vi.fn(() => Promise.resolve());
  const secrets = memorySecrets();
  const deps = {
    api: { pair: pairCall, snapshotGetUrl: getUrl, snapshotPutUrl: () => Promise.reject(new Error('unused')) },
    secrets,
    store,
    backup,
    pin,
    pull,
    fetch: fetchFn,
    clock: () => 1_765_300_000_000,
  } as unknown as CompletePairingDeps;
  const steps: PairingProgress[] = [];
  const input = { code: 'ABCD1234', deviceName: 'Front PC', ownerPin: '123456', ownerName: 'Owner', onProgress: (s: PairingProgress) => steps.push(s) };
  return { db, store, pin, deps, input, steps, pairCall, getUrl, fetchFn, pull, backup };
}

describe('completePairing', () => {
  it('pairs, sets the owner PIN, restores, creates the owner row as a synced op and ends at done', async () => {
    const { db, store, pin, deps, input, steps, pairCall } = await rig();
    expect(await pairingStep({ store, pin })).toBe('code');
    await completePairing(deps, input);
    expect(pairCall).toHaveBeenCalledWith('ABCD1234', 'Front PC', expect.stringMatching(/^[0-9a-f]{64}$/));
    expect(pin.pins.get('owner')?.pin).toBe('123456');
    expect(steps).toEqual(['pair', 'owner_pin', 'download', 'pull', 'owner_row', 'done']);
    const rows = await db.query<{ id: string; name: string; role: string; permissions: string; active: number }>('SELECT * FROM desk_staff');
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({ name: 'Owner', role: 'owner', active: 1 });
    expect(JSON.parse(rows[0]?.permissions ?? '[]')).toEqual([...PERMISSIONS]);
    expect(await store.getMeta('owner_staff_id')).toBe(rows[0]?.id);
    expect(await store.pendingCount()).toBe(1);
    expect(await store.getMeta('restore_step')).toBeNull();
    expect(await pairingStep({ store, pin })).toBe('done');
  });

  it('keeps the owner row the restore brought and creates no second one', async () => {
    const { db, store, deps, input, steps, backup } = await rig({ snapshotWithOwner: true });
    await completePairing(deps, input);
    expect(backup.restoredSnapshots).toBe(1);
    expect(steps).toEqual(['pair', 'owner_pin', 'download', 'renumber', 'pull', 'owner_row', 'done']);
    expect(await db.query('SELECT id FROM desk_staff')).toHaveLength(1);
    expect(await store.getMeta('owner_staff_id')).toBe(id(7));
    expect(await store.pendingCount()).toBe(0);
  });

  it('refuses a bad PIN before spending the one-time code', async () => {
    const { deps, input, pairCall, store, pin } = await rig();
    for (const ownerPin of ['', '12345', '1234567', '12a456']) {
      await expect(completePairing(deps, { ...input, ownerPin })).rejects.toMatchObject({ code: 'bad_pin' });
    }
    expect(pairCall).not.toHaveBeenCalled();
    expect(await pairingStep({ store, pin })).toBe('code');
  });

  it('turns Arabic digits into ASCII before it sets the PIN', async () => {
    const { deps, input, pin } = await rig();
    await completePairing(deps, { ...input, ownerPin: '١٢٣٤٥٦' });
    expect(pin.pins.get('owner')?.pin).toBe('123456');
  });

  it('resumes after the restore was interrupted, without the code and without pairing again', async () => {
    const { store, pin, deps, input, steps, pairCall, fetchFn, backup } = await rig({ snapshotWithOwner: true });
    fetchFn.mockRejectedValueOnce(new TypeError('offline'));
    await expect(completePairing(deps, input)).rejects.toMatchObject({ code: 'offline' });
    expect(await pairingStep({ store, pin })).toBe('restore');
    expect(await store.getMeta('restore_step')).toBe('download');
    steps.length = 0;
    await completePairing(deps, { ...input, code: '', ownerPin: '' });
    expect(pairCall).toHaveBeenCalledTimes(1);
    expect(backup.restoredSnapshots).toBe(1);
    expect(steps).toEqual(['download', 'renumber', 'pull', 'owner_row', 'done']);
    expect(await pairingStep({ store, pin })).toBe('done');
  });

  it('resumes when only the owner PIN is missing, and when only the owner row is missing', async () => {
    const a = await rig();
    await a.store.setMetaMany({ desk_id: paired.desk_id, gym_id: 'g', pulled_through: '0' });
    expect(await pairingStep({ store: a.store, pin: a.pin })).toBe('owner_pin');
    await completePairing(a.deps, { ...a.input, code: '' });
    expect(a.pin.pins.has('owner')).toBe(true);
    expect(await pairingStep({ store: a.store, pin: a.pin })).toBe('done');
    // A second call after done changes nothing.
    const before = await a.store.pendingCount();
    await completePairing(a.deps, { ...a.input, code: '' });
    expect(await a.store.pendingCount()).toBe(before);
    expect(a.pairCall).not.toHaveBeenCalled();

    const b = await rig();
    await b.store.setMetaMany({ desk_id: paired.desk_id, gym_id: 'g', pulled_through: '0', restore_done: '1' });
    await b.pin.set('owner', '123456');
    expect(await pairingStep({ store: b.store, pin: b.pin })).toBe('restore');
    await completePairing(b.deps, { ...b.input, code: '', ownerPin: '' });
    expect(b.getUrl).not.toHaveBeenCalled();
    expect(await b.store.pendingCount()).toBe(1);
  });

  it('maps every failure to a stable code and never keeps a half-paired secret on a refused code', async () => {
    const cases: [number, string, string][] = [
      [404, 'code_unknown', 'code_unknown'],
      [410, 'code_expired', 'code_expired'],
      [410, 'code_used', 'code_used'],
      [429, 'throttled', 'throttled'],
      [0, 'network', 'offline'],
      [500, 'boom', 'error'],
      [400, 'something_new', 'error'],
    ];
    for (const [status, code, expected] of cases) {
      const { deps, input, pairCall, store, pin } = await rig();
      pairCall.mockRejectedValueOnce(new DeskApiError(status, code));
      const failure = await completePairing(deps, input).catch((e: unknown) => e);
      expect(failure).toBeInstanceOf(PairingError);
      expect(failure).toMatchObject({ code: expected });
      expect(await pairingStep({ store, pin })).toBe('code');
    }
  });

  it('pairingCode maps unknown errors to error', () => {
    expect(pairingCode(new Error('x'))).toBe('error');
    expect(pairingCode('boom')).toBe('error');
    expect(pairingCode(new PairingError('code_used'))).toBe('code_used');
    expect(pairingCode(new PairingError('already_paired'))).toBe('error');
  });
});
