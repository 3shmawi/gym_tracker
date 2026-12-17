import { describe, expect, it } from 'vitest';
import { normalizePin } from '../../src/desksync/pin';
import { can, PERMISSIONS, StaffError, StaffSession, type StaffRow } from '../../src/desksync/staff';
import { DeskStore } from '../../src/desksync/store';
import { fakePin } from './fakePin';
import { id } from './fixtures';
import { nodeSqliteDb } from './nodeDb';

const OWNER = id(1);
const ANA = id(2);
const BOB = id(3);

async function setup() {
  const db = nodeSqliteDb();
  let ticks = 1_765_300_000_000;
  const store = new DeskStore(db, () => (ticks += 1));
  const pin = fakePin();
  const insert = (rowId: string, name: string, role: string, permissions: string[], active = 1) =>
    db.tx([
      {
        sql: 'INSERT INTO desk_staff (id, created_at, staff_id, tx_id, name, role, permissions, active, updated_at) VALUES (?, 1, ?, ?, ?, ?, ?, ?, 1)',
        params: [rowId, rowId, `tx-${rowId}`, name, role, JSON.stringify(permissions), active],
      },
    ]);
  await insert(OWNER, 'Owner', 'owner', [...PERMISSIONS]);
  await insert(ANA, 'Ana', 'staff', ['sell', 'cash']);
  await insert(BOB, 'Bob', 'staff', ['sell'], 0);
  await store.setMeta('owner_staff_id', OWNER);
  await pin.set('owner', '123456');
  await pin.set(ANA, '111111', '123456');
  const session = new StaffSession({ store, pin });
  const events = () => db.query<{ kind: string; details: string; staff_id: string }>('SELECT kind, details, staff_id FROM staff_events ORDER BY created_at');
  return { db, store, pin, session, events };
}

describe('permissions', () => {
  it('has the 10 permissions of the design, no more', () => {
    expect([...PERMISSIONS]).toEqual(['sell', 'subscribe', 'check_in_override', 'void', 'discount_over_limit', 'expenses', 'cash', 'stock', 'reports', 'remind', 'requests']);
  });

  it('can(): the owner has all, staff only what is listed and while active, nobody has none', () => {
    const staff: StaffRow = { id: ANA, name: 'Ana', role: 'staff', permissions: ['sell'], active: true };
    expect(can(staff, 'sell')).toBe(true);
    expect(can(staff, 'void')).toBe(false);
    expect(can({ ...staff, active: false }, 'sell')).toBe(false);
    expect(can({ ...staff, role: 'owner', permissions: [] }, 'reports')).toBe(true);
    expect(can(null, 'sell')).toBe(false);
    for (const p of PERMISSIONS) expect(can({ ...staff, role: 'owner' }, p)).toBe(true);
  });
});

describe('StaffSession', () => {
  it('lists active staff with the owner last', async () => {
    const { session } = await setup();
    const list = await session.listStaff();
    expect(list.map((s) => s.name)).toEqual(['Ana', 'Owner']);
    expect(list[0]).toMatchObject({ role: 'staff', permissions: ['sell', 'cash'], active: true });
  });

  it('unlock: right PIN makes them current, lock() clears; the owner row uses the reserved PIN id', async () => {
    const { session, pin } = await setup();
    expect(await session.unlock(ANA, '111111')).toMatchObject({ ok: true, triesLeft: 5, newlyLocked: false });
    expect(session.current?.name).toBe('Ana');
    session.lock();
    expect(session.current).toBeNull();
    expect((await session.unlock(OWNER, '123456')).ok).toBe(true);
    expect(session.current?.role).toBe('owner');
    expect(pin.pins.has(OWNER)).toBe(false);
  });

  it('unlock: wrong PIN keeps the previous staff and counts down', async () => {
    const { session } = await setup();
    await session.unlock(ANA, '111111');
    expect(await session.unlock(OWNER, '000000')).toMatchObject({ ok: false, triesLeft: 4 });
    expect(session.current?.name).toBe('Ana');
  });

  it('unlock: unknown, inactive and PIN-less staff are errors', async () => {
    const { session, db } = await setup();
    await expect(session.unlock(BOB, '111111')).rejects.toMatchObject({ code: 'unknown_staff' });
    await expect(session.unlock(id(99), '111111')).rejects.toBeInstanceOf(StaffError);
    await db.tx([
      {
        sql: "INSERT INTO desk_staff (id, created_at, staff_id, tx_id, name, role, permissions, active, updated_at) VALUES (?, 1, ?, 'tx', 'Cy', 'staff', '[]', 1, 1)",
        params: [id(4), id(4)],
      },
    ]);
    await expect(session.unlock(id(4), '111111')).rejects.toBe('no_pin');
  });

  it('the 5th wrong PIN records one synced pin_lockout event', async () => {
    const { session, events, db, store } = await setup();
    for (let i = 0; i < 4; i++) expect((await session.unlock(ANA, '000000')).newlyLocked).toBe(false);
    expect(await events()).toHaveLength(0);
    const locked = await session.unlock(ANA, '000000');
    expect(locked).toMatchObject({ ok: false, newlyLocked: true, triesLeft: 0 });
    expect(locked.lockedUntil).toBe(1_000_000 + 60_000);
    // Locked tries do not record again.
    expect((await session.unlock(ANA, '000000')).newlyLocked).toBe(false);
    const rows = await events();
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({ kind: 'pin_lockout', staff_id: ANA });
    expect(JSON.parse(rows[0]?.details ?? '')).toEqual({ staff_id: ANA, locked_until: 1_060_000 });
    expect(await store.pendingCount()).toBe(1);
    const op = (await store.pendingTxs(10))[0]?.ops[0];
    expect(op?.table).toBe('staff_events');
    expect(op?.action).toBe('insert');
    expect(JSON.stringify(await db.query('SELECT * FROM outbox'))).not.toContain('111111');
  });

  it('a failed pin_lockout log still answers locked', async () => {
    const { session, store } = await setup();
    const write = store.write.bind(store);
    store.write = () => Promise.reject(new Error('disk full'));
    for (let i = 0; i < 4; i++) await session.unlock(ANA, '000000');
    const locked = await session.unlock(ANA, '000000');
    expect(locked).toMatchObject({ ok: false, newlyLocked: true });
    store.write = write;
  });

  it('a lockout of the owner PIN is recorded under the owner row', async () => {
    const { session, events } = await setup();
    for (let i = 0; i < 5; i++) await session.ownerApprove('000000', 'void');
    const rows = await events();
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({ kind: 'pin_lockout', staff_id: OWNER });
  });

  it('ownerApprove: right PIN returns true and records owner_pin_used with the action', async () => {
    const { session, events } = await setup();
    await session.unlock(ANA, '111111');
    expect(await session.ownerApprove('123456', 'void_sale')).toBe(true);
    const rows = await events();
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({ kind: 'owner_pin_used', staff_id: ANA });
    expect(JSON.parse(rows[0]?.details ?? '')).toEqual({ action: 'void_sale' });
    // The approval does not change who is at the counter.
    expect(session.current?.name).toBe('Ana');
  });

  it('ownerApprove: wrong PIN returns false and records nothing; a hostile action is cut short', async () => {
    const { session, events } = await setup();
    expect(await session.ownerApprove('999999', 'void')).toBe(false);
    expect(await events()).toHaveLength(0);
    expect(await session.ownerApprove('123456', 'x'.repeat(500))).toBe(true);
    expect((JSON.parse((await events())[0]?.details ?? '') as { action: string }).action).toHaveLength(64);
  });

  it('accepts Arabic digits and refuses nothing it cannot map', async () => {
    const { session } = await setup();
    expect(normalizePin('١٢٣٤٥٦')).toBe('123456');
    expect(normalizePin('۱۲۳۴۵۶')).toBe('123456');
    expect(normalizePin('12a45٦')).toBe('12a456');
    expect((await session.unlock(OWNER, '١٢٣٤٥٦')).ok).toBe(true);
    expect(await session.ownerApprove('١٢٣٤٥٦', 'x')).toBe(true);
  });

  it('keeps working when the desk is read-only (the event is skipped, not thrown)', async () => {
    const { session, store, events } = await setup();
    await store.setMetaMany({ desk_id: 'D', desk_state: 'revoked' });
    expect(await session.ownerApprove('123456', 'void')).toBe(true);
    expect(await events()).toHaveLength(0);
  });
});
