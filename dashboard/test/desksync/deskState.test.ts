import { describe, expect, it } from 'vitest';
import type { StatusResult } from '../../src/desksync/api';
import {
  checkIntegrity,
  DAY_MS,
  HOUR_MS,
  isReadOnlyMeta,
  loadShellInput,
  localDay,
  MINUTE_MS,
  recordStatus,
  shellState,
  type Banner,
  type ShellInput,
} from '../../src/desksync/deskState';
import { DeskRuleError, DeskStore } from '../../src/desksync/store';
import { Syncer } from '../../src/desksync/sync';
import { DeskApiError } from '../../src/desksync/api';
import { fakePin } from './fakePin';
import { customer } from './fixtures';
import { nodeSqliteDb } from './nodeDb';

const NOW = new Date(2026, 11, 10, 12, 0, 0, 0).getTime();

/** A healthy, licensed, paired desk that synced a minute ago. */
const healthy = (extra: Partial<ShellInput> = {}): ShellInput => ({
  pairingStep: 'done',
  integrity: 'ok',
  deskState: 'active',
  license: 'perpetual',
  cloudUntil: null,
  serverOffset: 0,
  pairedAt: NOW - 100 * DAY_MS,
  pending: 0,
  online: true,
  lastSyncOkAt: NOW - MINUTE_MS,
  syncFailed: false,
  refused: 0,
  lastSnapshotAt: NOW - HOUR_MS,
  lastLocalCopyAt: NOW - HOUR_MS,
  ...extra,
});

const kinds = (input: ShellInput): string[] => shellState(input, NOW).banners.map((b) => b.kind);
const banner = <K extends Banner['kind']>(input: ShellInput, kind: K) => shellState(input, NOW).banners.find((b): b is Extract<Banner, { kind: K }> => b.kind === kind);

describe('shellState chip', () => {
  it('synced when nothing is pending and the last run was good', () => {
    expect(shellState(healthy(), NOW).chip).toEqual({ kind: 'synced', pending: 0 });
  });
  it('sending while ops wait and the desk is online', () => {
    expect(shellState(healthy({ pending: 3 }), NOW).chip).toEqual({ kind: 'sending', pending: 3 });
  });
  it('offline with the pending count', () => {
    expect(shellState(healthy({ online: false, pending: 4 }), NOW).chip).toEqual({ kind: 'offline', pending: 4 });
  });
  it('error for a non-network failure, or for rejected / blocked txs', () => {
    expect(shellState(healthy({ syncFailed: true }), NOW).chip.kind).toBe('error');
    expect(shellState(healthy({ refused: 1 }), NOW).chip.kind).toBe('error');
    // An error wins over offline and sending.
    expect(shellState(healthy({ refused: 1, online: false, pending: 2 }), NOW).chip).toEqual({ kind: 'error', pending: 2 });
  });
});

describe('shellState banners', () => {
  it('has none for a healthy licensed desk', () => {
    expect(kinds(healthy())).toEqual([]);
  });

  it('retired and revoked', () => {
    expect(kinds(healthy({ deskState: 'retired' }))).toEqual(['retired']);
    expect(kinds(healthy({ deskState: 'revoked' }))).toEqual(['revoked']);
  });

  it('clock_wrong beyond 5 minutes either way, with hours and minutes', () => {
    expect(kinds(healthy({ serverOffset: 5 * MINUTE_MS }))).toEqual([]);
    expect(banner(healthy({ serverOffset: 5 * MINUTE_MS + 1 }), 'clock_wrong')).toEqual({ kind: 'clock_wrong', hours: 0, minutes: 5, ahead: false });
    expect(banner(healthy({ serverOffset: -(3 * HOUR_MS + 25 * MINUTE_MS + 40_000) }), 'clock_wrong')).toEqual({ kind: 'clock_wrong', hours: 3, minutes: 25, ahead: true });
    expect(kinds(healthy({ serverOffset: null }))).toEqual([]);
  });

  it('no_backup at 7 days without a snapshot or a local copy, counting days', () => {
    const at = (age: number) => healthy({ lastSnapshotAt: NOW - age, lastLocalCopyAt: null });
    expect(kinds(at(7 * DAY_MS - 1))).toEqual([]);
    expect(banner(at(7 * DAY_MS), 'no_backup')).toEqual({ kind: 'no_backup', days: 7 });
    expect(banner(at(10 * DAY_MS + HOUR_MS), 'no_backup')?.days).toBe(10);
    // Either kind of copy is enough.
    expect(kinds(healthy({ lastSnapshotAt: NOW - 30 * DAY_MS, lastLocalCopyAt: NOW - DAY_MS }))).toEqual([]);
    // Never backed up: counts from pairing.
    expect(banner(healthy({ lastSnapshotAt: null, lastLocalCopyAt: null, pairedAt: NOW - 9 * DAY_MS }), 'no_backup')?.days).toBe(9);
    expect(kinds(healthy({ lastSnapshotAt: null, lastLocalCopyAt: null, pairedAt: NOW - 2 * DAY_MS, license: 'perpetual' }))).toEqual([]);
  });

  it('not_synced at 24 hours, with hours and pending, even when online', () => {
    const at = (age: number, extra: Partial<ShellInput> = {}) => healthy({ lastSyncOkAt: NOW - age, ...extra });
    expect(kinds(at(24 * HOUR_MS - 1))).toEqual([]);
    expect(banner(at(24 * HOUR_MS, { pending: 2 }), 'not_synced')).toEqual({ kind: 'not_synced', hours: 24, pending: 2 });
    expect(banner(at(50 * HOUR_MS + 5 * MINUTE_MS), 'not_synced')?.hours).toBe(50);
    // Never synced: counts from pairing.
    expect(banner(healthy({ lastSyncOkAt: null, pairedAt: NOW - 30 * HOUR_MS }), 'not_synced')?.hours).toBe(30);
  });

  it('cloud_ended once cloud_until is past', () => {
    expect(kinds(healthy({ cloudUntil: NOW + 1 }))).toEqual([]);
    expect(kinds(healthy({ cloudUntil: NOW - 1 }))).toEqual(['cloud_ended']);
  });

  it('offline banner only when no not_synced banner already warns', () => {
    expect(banner(healthy({ online: false, pending: 5 }), 'offline')).toEqual({ kind: 'offline', pending: 5 });
    expect(kinds(healthy({ online: true }))).toEqual([]);
    expect(kinds(healthy({ online: false, lastSyncOkAt: NOW - 30 * HOUR_MS }))).toEqual(['not_synced']);
  });

  it('trial counts down 14 days from pairing; over is read-only', () => {
    const trial = (age: number, license: string | null = null) => healthy({ license, pairedAt: NOW - age });
    expect(banner(trial(0), 'trial')).toEqual({ kind: 'trial', daysLeft: 14 });
    expect(banner(trial(DAY_MS), 'trial')?.daysLeft).toBe(13);
    expect(banner(trial(13 * DAY_MS + HOUR_MS), 'trial')?.daysLeft).toBe(1);
    expect(kinds(trial(14 * DAY_MS - 1))).toContain('trial');
    expect(kinds(trial(14 * DAY_MS))).toEqual(['trial_over']);
    expect(shellState(trial(14 * DAY_MS), NOW).mode).toBe('read_only');
    expect(shellState(trial(13 * DAY_MS), NOW).mode).toBe('normal');
    // `none` and `trial` licenses from the server are the same as no license.
    expect(kinds(trial(0, 'none'))).toContain('trial');
    expect(kinds(trial(20 * DAY_MS, 'trial'))).toContain('trial_over');
    // A perpetual license never expires.
    expect(kinds(trial(400 * DAY_MS, 'perpetual'))).toEqual([]);
  });

  it('orders the banners by importance', () => {
    const all = healthy({
      deskState: 'retired',
      license: null,
      pairedAt: NOW - 20 * DAY_MS,
      serverOffset: HOUR_MS,
      lastSnapshotAt: null,
      lastLocalCopyAt: null,
      lastSyncOkAt: NOW - 30 * HOUR_MS,
      cloudUntil: NOW - 1,
      online: false,
    });
    expect(kinds(all)).toEqual(['retired', 'clock_wrong', 'no_backup', 'not_synced', 'cloud_ended', 'trial_over']);
    expect(kinds({ ...all, deskState: 'revoked', lastSyncOkAt: NOW, license: null, pairedAt: NOW - DAY_MS })).toEqual([
      'revoked',
      'clock_wrong',
      'cloud_ended',
      'offline',
      'trial',
    ]);
  });
});

describe('shellState mode', () => {
  it('normal for a healthy desk', () => {
    expect(shellState(healthy(), NOW).mode).toBe('normal');
  });
  it('unpaired at the code step, pairing for the later steps', () => {
    expect(shellState(healthy({ pairingStep: 'code' }), NOW).mode).toBe('unpaired');
    expect(shellState(healthy({ pairingStep: 'owner_pin' }), NOW).mode).toBe('pairing');
    expect(shellState(healthy({ pairingStep: 'restore' }), NOW).mode).toBe('pairing');
  });
  it('repair when the integrity check failed, before read_only', () => {
    expect(shellState(healthy({ integrity: 'corrupt' }), NOW).mode).toBe('repair');
    expect(shellState(healthy({ integrity: 'corrupt', deskState: 'revoked' }), NOW).mode).toBe('repair');
  });
  it('read_only when revoked', () => {
    expect(shellState(healthy({ deskState: 'revoked' }), NOW).mode).toBe('read_only');
    expect(shellState(healthy({ deskState: 'retired' }), NOW).mode).toBe('normal');
  });
  it('an unpaired desk shows no trial banner', () => {
    const state = shellState(healthy({ pairingStep: 'code', license: null, pairedAt: null, lastSnapshotAt: null, lastLocalCopyAt: null, lastSyncOkAt: null }), NOW);
    expect(state.banners).toEqual([]);
  });
});

describe('isReadOnlyMeta', () => {
  it('is false unpaired, true when revoked or when the trial is over', () => {
    expect(isReadOnlyMeta({}, NOW)).toBe(false);
    expect(isReadOnlyMeta({ desk_id: 'd', desk_state: 'revoked', license: 'perpetual' }, NOW)).toBe(true);
    expect(isReadOnlyMeta({ desk_id: 'd', paired_at: String(NOW - 15 * DAY_MS) }, NOW)).toBe(true);
    expect(isReadOnlyMeta({ desk_id: 'd', paired_at: String(NOW - 15 * DAY_MS), license: 'perpetual' }, NOW)).toBe(false);
    expect(isReadOnlyMeta({ desk_id: 'd', paired_at: String(NOW - DAY_MS) }, NOW)).toBe(false);
    expect(isReadOnlyMeta({ desk_id: 'd' }, NOW)).toBe(false);
  });
});

describe('DeskStore.write enforces read_only', () => {
  const setup = async (meta: Record<string, string>) => {
    const db = nodeSqliteDb();
    const store = new DeskStore(db, () => NOW);
    await store.setMetaMany(meta);
    return { db, store };
  };

  it('throws read_only and writes nothing when the trial is over', async () => {
    const { db, store } = await setup({ desk_id: 'd', paired_at: String(NOW - 15 * DAY_MS), license: 'none' });
    await expect(store.write([customer(1)])).rejects.toBeInstanceOf(DeskRuleError);
    await expect(store.write([customer(1)])).rejects.toMatchObject({ code: 'read_only' });
    expect(await db.query('SELECT 1 FROM customers')).toHaveLength(0);
    expect(await db.query('SELECT 1 FROM outbox')).toHaveLength(0);
    expect(await store.isReadOnly()).toBe(true);
  });

  it('throws read_only when revoked, even with a license', async () => {
    const { store } = await setup({ desk_id: 'd', desk_state: 'revoked', license: 'perpetual' });
    await expect(store.write([customer(1)])).rejects.toMatchObject({ code: 'read_only' });
  });

  it('writes in the trial, with a license, and on an unpaired desk', async () => {
    for (const meta of [{ desk_id: 'd', paired_at: String(NOW - DAY_MS) }, { desk_id: 'd', paired_at: String(NOW - 99 * DAY_MS), license: 'perpetual' }, {}]) {
      const { store } = await setup(meta);
      await expect(store.write([customer(1)])).resolves.toMatchObject({ seqs: [1] });
    }
  });

  it('still reads and still writes meta while read-only', async () => {
    const { store } = await setup({ desk_id: 'd', desk_state: 'revoked' });
    await store.setMeta('x', 'y');
    expect(await store.getMeta('x')).toBe('y');
  });
});

describe('what status leaves in meta', () => {
  const status = (extra: Partial<StatusResult> = {}): StatusResult => ({
    desk_state: 'active',
    license: 'perpetual',
    cloud_until: '2027-01-01T00:00:00Z',
    needs_full_upload: false,
    keys: [],
    server_time: NOW + 7 * MINUTE_MS,
    unseen_alerts: 0,
    ...extra,
  });

  it('recordStatus keeps state, license, cloud_until, offset and checked_at', async () => {
    const store = new DeskStore(nodeSqliteDb());
    await recordStatus(store, status(), NOW);
    expect(await store.getMeta('desk_state')).toBe('active');
    expect(await store.getMeta('license')).toBe('perpetual');
    expect(await store.getMeta('cloud_until')).toBe('2027-01-01T00:00:00Z');
    expect(await store.getMeta('server_offset')).toBe(String(7 * MINUTE_MS));
    expect(await store.getMeta('checked_at')).toBe(String(NOW));
    await recordStatus(store, status({ license: null, cloud_until: null, server_time: NOW - 1000 }), NOW);
    expect(await store.getMeta('license')).toBe('');
    expect(await store.getMeta('cloud_until')).toBe('');
    expect(await store.getMeta('server_offset')).toBe('-1000');
  });

  it('a sync run records it (once per 10 minutes) and a revoked push marks the desk revoked', async () => {
    const store = new DeskStore(nodeSqliteDb());
    await store.setMetaMany({ desk_id: 'd', pulled_through: '0' });
    let asked = 0;
    const api = {
      push: () => Promise.reject(new DeskApiError(401, 'desk_revoked')),
      pull: () => Promise.resolve({ rows: [], through: 0 }),
      status: () => {
        asked += 1;
        return Promise.resolve(status());
      },
    };
    const syncer = new Syncer({ store, api, clock: () => NOW });
    await store.write([customer(1)]);
    // Push fails with a dead key: revoked.
    await syncer.runOnce();
    expect(asked).toBe(1);
    expect(await store.getMeta('license')).toBe('perpetual');
    expect(await store.getMeta('desk_state')).toBe('revoked');
    expect(syncer.getStatus().state).toBe('revoked');
  });

  it('a 401 from status itself is a dead key too', async () => {
    const store = new DeskStore(nodeSqliteDb());
    await store.setMetaMany({ desk_id: 'd', pulled_through: '0' });
    const api = {
      push: () => Promise.resolve({ server_time: 1, chain_seq: 0, results: [] }),
      pull: () => Promise.resolve({ rows: [], through: 0 }),
      status: () => Promise.reject(new DeskApiError(401, 'desk_key_invalid')),
    };
    const syncer = new Syncer({ store, api, clock: () => NOW });
    await syncer.runOnce();
    expect(await store.getMeta('desk_state')).toBe('revoked');
  });

  it('a failing status call does not fail the run', async () => {
    const store = new DeskStore(nodeSqliteDb());
    await store.setMetaMany({ desk_id: 'd', pulled_through: '0' });
    const api = {
      push: () => Promise.resolve({ server_time: 1, chain_seq: 0, results: [] }),
      pull: () => Promise.resolve({ rows: [], through: 0 }),
      status: () => Promise.reject(new DeskApiError(0, 'network')),
    };
    const syncer = new Syncer({ store, api, clock: () => NOW });
    await syncer.runOnce();
    expect(syncer.getStatus()).toMatchObject({ state: 'idle', lastError: null });
  });
});

describe('checkIntegrity', () => {
  it('runs on the first start of each local day and remembers the day and the result', async () => {
    const store = new DeskStore(nodeSqliteDb());
    const pin = fakePin();
    let runs = 0;
    pin.integrity = () => (runs += 1, Promise.resolve(pin.integrityResult));
    expect(await checkIntegrity({ store, pin }, NOW)).toBe('ok');
    expect(await store.getMeta('integrity_day')).toBe(localDay(NOW));
    expect(await checkIntegrity({ store, pin }, NOW + HOUR_MS)).toBe('ok');
    expect(runs).toBe(1);
    expect(await checkIntegrity({ store, pin }, NOW + DAY_MS)).toBe('ok');
    expect(runs).toBe(2);
  });

  it('a corrupt answer sticks for the day (repair mode survives a restart) until forced again', async () => {
    const store = new DeskStore(nodeSqliteDb());
    const pin = fakePin();
    pin.integrityResult = 'corrupt';
    expect(await checkIntegrity({ store, pin }, NOW)).toBe('corrupt');
    pin.integrityResult = 'ok';
    expect(await checkIntegrity({ store, pin }, NOW + MINUTE_MS)).toBe('corrupt');
    expect(await checkIntegrity({ store, pin }, NOW + 2 * MINUTE_MS, true)).toBe('ok');
    expect(await store.getMeta('integrity_result')).toBe('ok');
  });

  it('localDay is the local calendar day', () => {
    expect(localDay(new Date(2026, 0, 5, 23, 59).getTime())).toBe('2026-01-05');
    expect(localDay(new Date(2026, 0, 6, 0, 1).getTime())).toBe('2026-01-06');
  });
});

describe('loadShellInput', () => {
  it('reads meta and the outbox into the pure input', async () => {
    const db = nodeSqliteDb();
    const store = new DeskStore(db, () => NOW);
    await store.setMetaMany({
      desk_state: 'retired',
      license: 'perpetual',
      cloud_until: '2026-01-01T00:00:00Z',
      server_offset: '120000',
      paired_at: String(NOW - DAY_MS),
      last_push_at: String(NOW - 5 * HOUR_MS),
      last_pull_at: String(NOW - 2 * HOUR_MS),
      last_snapshot_at: '11',
      integrity_result: 'corrupt',
    });
    const { tx_id } = await store.write([customer(1)]);
    await store.markResults([{ tx_id, status: 'rejected', code: 'bad_type' }]);
    await store.write([customer(2)]);
    const sync = { state: 'idle', pending: 1, lastError: null } as unknown as Parameters<typeof loadShellInput>[0]['sync'];
    const input = await loadShellInput({ store, sync, step: 'done', online: true });
    expect(input).toMatchObject({
      pairingStep: 'done',
      integrity: 'corrupt',
      deskState: 'retired',
      license: 'perpetual',
      cloudUntil: Date.parse('2026-01-01T00:00:00Z'),
      serverOffset: 120000,
      pending: 1,
      online: true,
      lastSyncOkAt: NOW - 2 * HOUR_MS,
      syncFailed: false,
      refused: 1,
      lastSnapshotAt: 11,
      lastLocalCopyAt: null,
    });
  });

  it('maps the sync status: a network failure is offline, not an error; other codes are errors', async () => {
    const store = new DeskStore(nodeSqliteDb());
    const load = (sync: object, online = true) => loadShellInput({ store, sync: { pending: 0, ...sync } as never, step: 'done', online });
    expect(await load({ state: 'offline', lastError: 'network' })).toMatchObject({ online: false, syncFailed: false });
    expect(await load({ state: 'idle', lastError: 'cloud_expired' })).toMatchObject({ syncFailed: false });
    expect(await load({ state: 'idle', lastError: 'throttled' })).toMatchObject({ syncFailed: false });
    expect(await load({ state: 'idle', lastError: 'local_error' })).toMatchObject({ syncFailed: true });
    expect(await load({ state: 'idle', lastError: null }, false)).toMatchObject({ online: false });
    expect(await load({ state: 'idle', lastError: null })).toMatchObject({ license: null, deskState: null, serverOffset: null, integrity: 'ok' });
  });
});
