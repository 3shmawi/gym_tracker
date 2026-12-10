// Shared set-up for the W2a desk-data tests: a real SQLite desk, a fixed
// clock, the owner row, and a check that every write left a valid chain.
import { validateTx } from '@desk-shared/rules';
import type { Actor, DeskCtx } from '../../src/desksync/ctx';
import { PERMISSIONS, type Permission, type StaffRow } from '../../src/desksync/staff';
import { DeskStore, type Row } from '../../src/desksync/store';
import { savePackage } from '../../src/desksync/packages';
import { createCustomer } from '../../src/desksync/customers';
import { sellSubscription } from '../../src/desksync/subscriptions';
import { id, verifyChain } from './fixtures';
import { nodeSqliteDb } from './nodeDb';

/** 2026-12-09 10:00 UTC = 12:00 in Cairo. */
export const NOW = Date.UTC(2026, 11, 9, 10, 0, 0);
export const TODAY = '2026-12-09';
export const OWNER_ID = id(0xa0);

export const owner: StaffRow = { id: OWNER_ID, name: 'Owner', role: 'owner', permissions: [...PERMISSIONS], active: true };

export function staffWith(...permissions: Permission[]): StaffRow {
  return { id: id(0xa1), name: 'Sara', role: 'staff', permissions, active: true };
}

export const actorOf = (staff: StaffRow, ownerApproved = false): Actor => (ownerApproved ? { staff, ownerApproved } : { staff });

export interface Desk {
  db: ReturnType<typeof nodeSqliteDb>;
  store: DeskStore;
  ctx: DeskCtx;
  clock: { now: number };
  owner: Actor;
}

export async function makeDesk(): Promise<Desk> {
  const db = nodeSqliteDb();
  const clock = { now: NOW };
  let n = 0x1000;
  const newId = () => id(n++);
  const store = new DeskStore(db, () => clock.now, newId);
  const ctx: DeskCtx = { store, clock: () => clock.now, newId };
  await store.write([
    { table: 'desk_staff', action: 'insert', row: { id: OWNER_ID, staff_id: OWNER_ID, name: 'Owner', role: 'owner', permissions: JSON.stringify(PERMISSIONS), active: 1, updated_at: NOW } },
  ]);
  await store.setMeta('owner_staff_id', OWNER_ID);
  return { db, store, ctx, clock, owner: actorOf(owner) };
}

/** Every outbox tx passes the shared rules and the chain verifies. Returns the op count. */
export async function expectValidChain(desk: Desk): Promise<number> {
  const count = await verifyChain(desk.db);
  const rows = await desk.store.read<{ tx_id: string; tbl: string; action: string; body: string }>('SELECT tx_id, "table" AS tbl, action, "row" AS body FROM outbox ORDER BY seq');
  const txs = new Map<string, { table: string; action: string; row: Row }[]>();
  for (const r of rows) txs.set(r.tx_id, [...(txs.get(r.tx_id) ?? []), { table: r.tbl, action: r.action, row: JSON.parse(r.body) as Row }]);
  for (const [tx_id, ops] of txs) {
    const verdict = validateTx({ tx_id, ops });
    if (!verdict.ok) throw new Error(`tx ${tx_id} refused: ${verdict.code}`);
  }
  return count;
}

export async function outboxCount(desk: Desk): Promise<number> {
  return (await desk.store.read<{ n: number }>('SELECT count(*) AS n FROM outbox'))[0]?.n ?? 0;
}

export async function addPackage(desk: Desk, extra: Record<string, unknown> = {}): Promise<string> {
  return savePackage(desk.ctx, desk.owner, { name: 'Monthly', days: 30, list_price: 50_000, ...extra });
}

export async function addCustomer(desk: Desk, name = 'Ahmed Ali'): Promise<{ id: string; barcode: string }> {
  return createCustomer(desk.ctx, desk.owner, { name });
}

/** A customer with one subscription starting today (30 days, 500 EGP). */
export async function customerWithSub(desk: Desk, pkg: Record<string, unknown> = {}, startDate = TODAY): Promise<{ customerId: string; barcode: string; subscriptionId: string; packageId: string }> {
  const packageId = await addPackage(desk, pkg);
  const c = await addCustomer(desk);
  const { subscriptionId } = await sellSubscription(desk.ctx, desk.owner, { customerId: c.id, packageId, startDate, discount: 0 });
  return { customerId: c.id, barcode: c.barcode, subscriptionId, packageId };
}

export async function setReadOnly(desk: Desk): Promise<void> {
  await desk.store.setMetaMany({ desk_id: 'desk-1', desk_state: 'revoked' });
}
