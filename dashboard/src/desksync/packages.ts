// Packages (what the gym sells): owner-managed. A subscription copies the
// package's name, days, sessions and price when it is sold, so editing a
// package never changes a sold subscription.
import { requireOwner, storedRow, type Actor, type DeskCtx } from './ctx';
import { DeskError } from './errors';
import type { DeskStore } from './store';
import { cleanInt, cleanText, isRecord } from './text';

export interface Package {
  id: string;
  name: string;
  days: number;
  /** null = unlimited. */
  sessions: number | null;
  /** Piastres. */
  list_price: number;
  max_freeze_days: number;
  private: boolean;
  active: boolean;
  updated_at: number;
}

interface RawPackage extends Omit<Package, 'private' | 'active'> {
  private: number;
  active: number;
}

const COLUMNS = 'id, name, days, sessions, list_price, max_freeze_days, "private", active, updated_at';

const parse = (r: RawPackage): Package => ({ ...r, private: r.private === 1, active: r.active === 1 });

export async function listPackages(store: DeskStore, opts: { includeInactive?: boolean } = {}): Promise<Package[]> {
  const where = opts.includeInactive === true ? '' : 'WHERE active = 1';
  const rows = await store.read<RawPackage>(`SELECT ${COLUMNS} FROM packages ${where} ORDER BY active DESC, name, id`);
  return rows.map(parse);
}

export async function getPackage(store: DeskStore, id: string): Promise<Package | null> {
  const rows = await store.read<RawPackage>(`SELECT ${COLUMNS} FROM packages WHERE id = ?`, [id]);
  const row = rows[0];
  return row === undefined ? null : parse(row);
}

/** Fields are `unknown`: they come from a form, and are checked here. */
export interface PackageInput {
  id?: string;
  name?: unknown;
  days?: unknown;
  sessions?: unknown;
  list_price?: unknown;
  max_freeze_days?: unknown;
  private?: unknown;
  active?: unknown;
}

function cleanFlag(input: unknown, field: string, fallback: boolean): boolean {
  if (input === undefined) return fallback;
  if (typeof input !== 'boolean') throw new DeskError('invalid', field);
  return input;
}

/** Creates (no `id`) or updates a package; returns its id. Omitted flags keep their stored value on update. */
export async function savePackage(ctx: DeskCtx, actor: Actor, input: PackageInput): Promise<string> {
  requireOwner(actor);
  if (!isRecord(input)) throw new DeskError('invalid');
  const name = cleanText(input.name, 80, 'name', { required: true });
  const days = cleanInt(input.days, 1, 3650, 'days');
  const sessions = input.sessions === undefined || input.sessions === null ? null : cleanInt(input.sessions, 1, 100_000, 'sessions');
  const listPrice = cleanInt(input.list_price, 0, 50_000_000, 'list_price');
  if (input.id !== undefined && typeof input.id !== 'string') throw new DeskError('invalid', 'id');

  const existing = input.id === undefined ? null : await getPackage(ctx.store, input.id);
  if (input.id !== undefined && existing === null) throw new DeskError('not_found');
  const maxFreeze = input.max_freeze_days === undefined ? (existing?.max_freeze_days ?? 30) : cleanInt(input.max_freeze_days, 0, 3650, 'max_freeze_days');
  const isPrivate = cleanFlag(input.private, 'private', existing?.private ?? false);
  const active = cleanFlag(input.active, 'active', existing?.active ?? true);

  const id = existing?.id ?? ctx.newId();
  const created = existing === null ? null : await storedRow(ctx.store, 'packages', id);
  await ctx.store.write([
    {
      table: 'packages',
      action: existing === null ? 'insert' : 'update',
      row: {
        ...(created === null ? {} : { created_at: created.created_at }),
        id,
        staff_id: actor.staff.id,
        name,
        days,
        sessions,
        list_price: listPrice,
        max_freeze_days: maxFreeze,
        private: isPrivate ? 1 : 0,
        active: active ? 1 : 0,
        updated_at: ctx.clock(),
      },
    },
  ]);
  return id;
}
