import { DeskError } from './errors';
import { can, type Permission, type StaffRow } from './staff';
import type { DeskStore, Row } from './store';

export interface DeskCtx {
  store: DeskStore;
  clock: () => number;
  newId: () => string;
}

/**
 * Who acts. `ownerApproved` is set by the UI only after
 * `StaffSession.ownerApprove()` returned true for this one action; that call
 * already logged `owner_pin_used`. Nothing here checks a PIN.
 */
export interface Actor {
  staff: StaffRow;
  ownerApproved?: boolean;
}

export function allowed(actor: Actor, p: Permission): boolean {
  return can(actor.staff, p) || actor.ownerApproved === true;
}

export function requirePermission(actor: Actor, p: Permission): void {
  if (!allowed(actor, p)) throw new DeskError('forbidden');
}

export function requireOwner(actor: Actor): void {
  if (actor.staff.role !== 'owner' && actor.ownerApproved !== true) throw new DeskError('owner_needed');
}

/** For actions that need no permission: the person at the counter must still be active. */
export function requireActive(actor: Actor): void {
  if (!actor.staff.active) throw new DeskError('forbidden');
}

export async function ownerStaffId(store: DeskStore): Promise<string> {
  const id = await store.getMeta('owner_staff_id');
  if (id === null || id === '') throw new DeskError('owner_row');
  return id;
}

/** The stored row of a mutable table (an update carries the whole row, `created_at` kept). */
export async function storedRow(store: DeskStore, table: 'customers' | 'packages' | 'desk_staff' | 'settings' | 'products', id: string): Promise<Row | null> {
  const rows = await store.read<Row>(`SELECT * FROM "${table}" WHERE id = ?`, [id]);
  return rows[0] ?? null;
}
