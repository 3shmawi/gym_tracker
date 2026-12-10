// Owner-only staff management: who exists, what they may do, their PINs.
// The owner row is reserved: only its name may change.
import { requireOwner, storedRow, type Actor, type DeskCtx } from './ctx';
import { DeskError } from './errors';
import { normalizePin, type PinApi } from './pin';
import { OWNER_PIN_ID, parseStaff, PERMISSIONS, StaffError, type RawStaff, type StaffRow } from './staff';
import type { DeskStore } from './store';
import { cleanText, isRecord } from './text';

/** Every staff row including inactive ones: the owner first, then by name. */
export async function listAllStaff(store: DeskStore): Promise<StaffRow[]> {
  const rows = await store.read<RawStaff>('SELECT id, name, role, permissions, active FROM desk_staff');
  return rows
    .map(parseStaff)
    .sort((a, b) => Number(b.role === 'owner') - Number(a.role === 'owner') || a.name.localeCompare(b.name) || a.id.localeCompare(b.id));
}

export interface StaffInput {
  id?: string;
  name?: unknown;
  permissions?: unknown;
  active?: unknown;
}

function cleanPermissions(input: unknown): string[] {
  if (!Array.isArray(input)) throw new DeskError('invalid', 'permissions');
  const wanted = new Set<unknown>(input);
  return PERMISSIONS.filter((p) => wanted.has(p));
}

/**
 * Creates (no `id`) or updates a staff row; returns its id. Creating staff is
 * this + `setStaffPin` (the UI does both): if the PIN step fails the row
 * stays, and "Change PIN" fixes it.
 */
export async function saveStaff(ctx: DeskCtx, actor: Actor, input: StaffInput): Promise<string> {
  requireOwner(actor);
  if (!isRecord(input)) throw new DeskError('invalid');
  const name = cleanText(input.name, 80, 'name', { required: true });
  if (input.id !== undefined && typeof input.id !== 'string') throw new DeskError('invalid', 'id');
  if (input.active !== undefined && typeof input.active !== 'boolean') throw new DeskError('invalid', 'active');

  const existing = input.id === undefined ? null : (await listAllStaff(ctx.store)).find((s) => s.id === input.id) ?? null;
  if (input.id !== undefined && existing === null) throw new DeskError('not_found');

  let row: Record<string, string | number>;
  if (existing?.role === 'owner') {
    if (input.active === false) throw new DeskError('owner_row');
    row = { role: 'owner', permissions: JSON.stringify(existing.permissions), active: 1 };
  } else {
    const permissions = input.permissions === undefined && existing !== null ? existing.permissions : cleanPermissions(input.permissions);
    const active = input.active ?? existing?.active ?? true;
    row = { role: 'staff', permissions: JSON.stringify(permissions), active: active ? 1 : 0 };
  }

  const id = existing?.id ?? ctx.newId();
  const stored = existing === null ? null : await storedRow(ctx.store, 'desk_staff', id);
  await ctx.store.write([
    {
      table: 'desk_staff',
      action: existing === null ? 'insert' : 'update',
      row: { ...(stored === null ? {} : { created_at: stored.created_at }), id, staff_id: actor.staff.id, name, ...row, updated_at: ctx.clock() },
    },
  ]);
  return id;
}

/**
 * Sets a PIN through the Rust command. Non-owner PINs need the owner's PIN
 * (`ownerPin`); for the owner row it is the current owner PIN. Rust's short
 * codes (`bad_pin`, `owner_first`, `owner_pin_wrong`, ...) come back as `StaffError`.
 */
export async function setStaffPin(store: DeskStore, pin: PinApi, staffId: string, newPin: string, ownerPin: string): Promise<void> {
  const staff = (await listAllStaff(store)).find((s) => s.id === staffId);
  if (staff === undefined) throw new StaffError('unknown_staff');
  const pinId = staff.role === 'owner' ? OWNER_PIN_ID : staff.id;
  try {
    await pin.set(pinId, normalizePin(newPin), normalizePin(ownerPin));
  } catch (error: unknown) {
    throw new StaffError(errorCode(error));
  }
}

function errorCode(error: unknown): string {
  if (typeof error === 'string') return error;
  if (error instanceof Error) return error.message;
  return 'pin_error';
}
