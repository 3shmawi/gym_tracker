// Desk staff: who is at the counter, what they may do, and the PIN switch
// (docs/designs/gym_desk.md §6.3 "Desk staff permissions" and "PINs").
// Hashing, the lockout ladder and the `staff_pins` table live in Rust
// (`src-tauri/src/pin.rs`); this file only calls them and records the events.
import { uuidv7 } from './ids';
import { normalizePin, type PinApi } from './pin';
import type { DeskStore } from './store';

/**
 * The 10 permissions of §6.3 (the server stores them as free text in a JSON array).
 * `remind` (N2a, docs/designs/renewals_followup.md F6) opens the Follow-up lists and
 * the WhatsApp button; off by default, the owner PIN unlocks it on the spot.
 * `requests` (D1a, docs/designs/member_requests.md R6) opens the member Requests page and lets the
 * person accept, decline or put a request on "checking"; accepting a renewal also needs `subscribe`.
 */
export const PERMISSIONS = ['sell', 'subscribe', 'check_in_override', 'void', 'discount_over_limit', 'expenses', 'cash', 'stock', 'reports', 'remind', 'requests'] as const;
export type Permission = (typeof PERMISSIONS)[number];

/** The reserved PIN id of the owner (`staff_pins.staff_id`); the desk_staff row keeps its own uuid. */
export const OWNER_PIN_ID = 'owner';

export interface StaffRow {
  id: string;
  name: string;
  role: 'owner' | 'staff';
  permissions: string[];
  active: boolean;
}

/** Owner: everything. Staff: the permission is listed and the row is active. */
export function can(staff: StaffRow | null, permission: Permission): boolean {
  if (staff === null) return false;
  if (staff.role === 'owner') return true;
  return staff.active && staff.permissions.includes(permission);
}

export class StaffError extends Error {
  readonly code: string;
  constructor(code: string) {
    super(code);
    this.name = 'StaffError';
    this.code = code;
  }
}

export interface UnlockResult {
  ok: boolean;
  /** UTC ms the lock ends, when locked. */
  lockedUntil: number | null;
  triesLeft: number;
  newlyLocked: boolean;
}

export interface RawStaff {
  id: string;
  name: string;
  role: string;
  permissions: string;
  active: number;
}

export function parseStaff(raw: RawStaff): StaffRow {
  let permissions: string[] = [];
  try {
    const value: unknown = JSON.parse(raw.permissions);
    if (Array.isArray(value)) permissions = value.filter((p): p is string => typeof p === 'string');
  } catch {
    // The column is CHECKed as a JSON array; keep none if it is not.
  }
  return { id: raw.id, name: raw.name, role: raw.role === 'owner' ? 'owner' : 'staff', permissions, active: raw.active === 1 };
}

/** Longest `action` kept in an `owner_pin_used` event. */
const MAX_ACTION = 64;

export class StaffSession {
  private who: StaffRow | null = null;

  constructor(
    private readonly deps: { store: DeskStore; pin: Pick<PinApi, 'verify'>; newId?: () => string },
  ) {}

  get current(): StaffRow | null {
    return this.who;
  }

  /** Active staff for the PIN screen, the owner last. */
  async listStaff(): Promise<StaffRow[]> {
    const rows = await this.deps.store.read<RawStaff>('SELECT id, name, role, permissions, active FROM desk_staff WHERE active = 1');
    return rows
      .map(parseStaff)
      .sort((a, b) => Number(a.role === 'owner') - Number(b.role === 'owner') || a.name.localeCompare(b.name) || a.id.localeCompare(b.id));
  }

  /**
   * Checks the PIN of an active desk staff row. On success they become
   * `current`. A fifth wrong try locks the PIN and records `pin_lockout`.
   * Rust errors (`no_pin`) and `unknown_staff` are thrown as `StaffError`.
   */
  async unlock(staffId: string, pin: string): Promise<UnlockResult> {
    const rows = await this.deps.store.read<RawStaff>('SELECT id, name, role, permissions, active FROM desk_staff WHERE id = ? AND active = 1', [staffId]);
    const raw = rows[0];
    if (raw === undefined) throw new StaffError('unknown_staff');
    const staff = parseStaff(raw);
    const check = await this.verify(staff.role === 'owner' ? OWNER_PIN_ID : staff.id, pin);
    if (check.ok) this.who = staff;
    if (check.newly_locked) await this.record(staff.id, 'pin_lockout', { staff_id: staff.id, locked_until: check.locked_until });
    return { ok: check.ok, lockedUntil: check.locked_until, triesLeft: check.tries_left, newlyLocked: check.newly_locked };
  }

  lock(): void {
    this.who = null;
  }

  /**
   * Unlocks one action with the owner's PIN. True after the PIN is right and
   * `owner_pin_used` is recorded; false for a wrong or locked PIN (a lock the
   * try causes is recorded too).
   */
  async ownerApprove(pin: string, action: string): Promise<boolean> {
    const check = await this.verify(OWNER_PIN_ID, pin);
    if (check.newly_locked) {
      const owner = await this.ownerId();
      await this.record(owner, 'pin_lockout', { staff_id: owner, locked_until: check.locked_until });
    }
    if (!check.ok) return false;
    await this.record(this.who?.id ?? (await this.ownerId()), 'owner_pin_used', { action: action.slice(0, MAX_ACTION) });
    return true;
  }

  private verify(pinId: string, pin: string) {
    return this.deps.pin.verify(pinId, normalizePin(pin));
  }

  private async ownerId(): Promise<string> {
    const id = await this.deps.store.getMeta('owner_staff_id');
    if (id === null) throw new StaffError('no_owner');
    return id;
  }

  /** A synced `staff_events` op. Never blocks a PIN answer on a refused write. */
  private async record(staffId: string, kind: 'pin_lockout' | 'owner_pin_used', details: Record<string, unknown>): Promise<void> {
    try {
      await this.deps.store.write([
        { table: 'staff_events', action: 'insert', row: { id: (this.deps.newId ?? uuidv7)(), staff_id: staffId, kind, details: JSON.stringify(details) } },
      ]);
    } catch (error: unknown) {
      // A read-only desk (trial over, revoked) cannot log; the PIN check stands.
      // A lockout is already stored in Rust: a failed log never hides it.
      if (kind === 'pin_lockout') return;
      if (!(error instanceof Error) || (error as { code?: string }).code !== 'read_only') throw error;
    }
  }
}
