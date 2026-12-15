// Cash shifts (docs/designs/gym_desk.md §6.3 "Cash expected", W3a): open and
// close a shift, the report of a shift, and the stamp (`cash_session_id` +
// `business_date`) every money or check-in row carries. A shift is two
// append-only events (`opened`, `closed`); the open one is derived.
import type { BackupCommands } from './backup';
import { makeLocalCopy } from './backup';
import { requirePermission, type Actor, type DeskCtx } from './ctx';
import { localDate } from './days';
import { DeskError } from './errors';
import { loadSettings, type GymSettings } from './settings';
import type { DeskStore } from './store';
import { cleanInt, cleanText } from './text';

export const MAX_CASH = 1_000_000_000;
/** `desk_meta` key: a cash close happened and the next snapshot is due (cleared after an upload). */
export const CASH_CLOSE_META = 'cash_close_pending';

export interface OpenSession {
  /** The `opened` row's id: the `session_id` of both events and the `cash_session_id` of the rows. */
  id: string;
  openedAt: number;
  /** The shift's business day, in the gym's zone (a shift past midnight keeps it). */
  businessDate: string;
  staffId: string | null;
  float: number;
}

/** The latest `opened` event with no `closed` event for the same session, or null. */
export async function openSession(store: Pick<DeskStore, 'read'>, settings: Pick<GymSettings, 'time_zone'>): Promise<OpenSession | null> {
  const rows = await store.read<{ id: string; created_at: number; staff_id: string | null; float: number | null }>(
    `SELECT o.id, o.created_at, o.staff_id, o."float" AS float FROM cash_session_events o
      WHERE o.kind = 'opened'
        AND NOT EXISTS (SELECT 1 FROM cash_session_events c WHERE c.kind = 'closed' AND c.session_id = o.id)
      ORDER BY o.created_at DESC, o.id DESC LIMIT 1`,
  );
  const row = rows[0];
  if (row === undefined) return null;
  return { id: row.id, openedAt: row.created_at, businessDate: localDate(row.created_at, settings.time_zone), staffId: row.staff_id, float: row.float ?? 0 };
}

export interface Stamp {
  cash_session_id: string | null;
  business_date: string;
}

/**
 * What a money or check-in row is stamped with: the open shift's id and date
 * (so a shift past midnight stays on its day), else no shift and the local
 * date in the gym's zone (cash without a shift is recorded, but in no drawer).
 */
export async function stampOf(ctx: Pick<DeskCtx, 'store' | 'clock'>, settings: Pick<GymSettings, 'time_zone'>): Promise<Stamp> {
  const open = await openSession(ctx.store, settings);
  const now = ctx.clock();
  const today = localDate(now, settings.time_zone);
  if (open === null) return { cash_session_id: null, business_date: today };
  // A shift left open too long (forgotten) keeps its drawer, but not its day:
  // otherwise check-ins and Today would stay on an old date until someone closes it.
  const stale = now - open.openedAt >= STALE_SHIFT_MS;
  return { cash_session_id: open.id, business_date: stale ? today : open.businessDate };
}

/** After this long open, a shift no longer holds rows on its own business day. */
export const STALE_SHIFT_MS = 20 * 60 * 60 * 1000;

/** The business day "now" belongs to (what Today and the check-in "already in" rule use). */
export async function currentDay(ctx: Pick<DeskCtx, 'store' | 'clock'>, settings: Pick<GymSettings, 'time_zone'>): Promise<string> {
  return (await stampOf(ctx, settings)).business_date;
}

export async function openShift(ctx: DeskCtx, actor: Actor, float: unknown): Promise<{ sessionId: string }> {
  requirePermission(actor, 'cash');
  const amount = cleanInt(float, 0, MAX_CASH, 'float');
  const settings = await loadSettings(ctx.store);
  if ((await openSession(ctx.store, settings)) !== null) throw new DeskError('cash_open');
  const sessionId = ctx.newId();
  await ctx.store.write([
    { table: 'cash_session_events', action: 'insert', row: { id: sessionId, staff_id: actor.staff.id, session_id: sessionId, kind: 'opened', float: amount, counted: null, expected: null, note: null } },
  ]);
  return { sessionId };
}

// ---------------------------------------------------------------------------
// The report of a shift

export interface Tally {
  count: number;
  sum: number;
}

export interface ShiftReport {
  sessionId: string;
  staffName: string;
  openedAt: number;
  closedAt: number | null;
  /** The shift's business day in the gym's zone. */
  businessDate: string;
  partOfDay: PartOfDay;
  float: number;
  /** Cash paid at the sale of a subscription. */
  subscriptions: Tally;
  /** Cash collected on a debt later. */
  collections: Tally;
  /** Cash product sales. */
  sales: Tally;
  /** Cash refunds (count, sum). */
  refunds: Tally;
  /** Drawer expenses, their voids taken off. */
  expenses: Tally;
  /** float + cash payments − cash refunds − drawer expenses. */
  expected: number;
  /** Card, wallet and transfer payments (refunds taken off): not in the drawer. */
  nonCash: number;
  /** Payments, check-ins and expenses stamped with the shift. */
  operations: number;
}

export type PaymentKindOf = 'subscription' | 'collection' | 'sale';

/**
 * A payment whose `tx_id` equals its subscription's `tx_id` was paid at the
 * sale of that subscription; any other payment on a subscription is a debt
 * collection. `subsByTx` maps a subscription's `tx_id` to its id. The same
 * holds for product sales (`salesByTx`, W3b): a payment in the sale's own tx
 * is a sale, a later one a collection of a credit sale.
 */
export function paymentKind(
  p: { tx_id: string; subscription_id: string | null; sale_id: string | null },
  subsByTx: ReadonlyMap<string, string>,
  salesByTx?: ReadonlyMap<string, string>,
): PaymentKindOf {
  // A payment on a sale made in another tx than the sale itself is a credit sale paid later.
  if (p.sale_id !== null) return salesByTx === undefined || salesByTx.get(p.tx_id) === p.sale_id ? 'sale' : 'collection';
  if (p.subscription_id !== null && subsByTx.get(p.tx_id) === p.subscription_id) return 'subscription';
  return 'collection';
}

interface ShiftPayment {
  kind: 'payment' | 'refund';
  amount: number;
  method: string;
  tx_id: string;
  subscription_id: string | null;
  sale_id: string | null;
}

const none = (): Tally => ({ count: 0, sum: 0 });

export async function shiftReport(store: Pick<DeskStore, 'read'>, settings: Pick<GymSettings, 'time_zone'>, sessionId: string): Promise<ShiftReport | null> {
  const opened = await store.read<{ created_at: number; float: number | null; name: string | null }>(
    `SELECT o.created_at, o."float" AS float, s.name FROM cash_session_events o LEFT JOIN desk_staff s ON s.id = o.staff_id WHERE o.id = ? AND o.kind = 'opened'`,
    [sessionId],
  );
  const head = opened[0];
  if (head === undefined) return null;
  const closed = await store.read<{ created_at: number }>(`SELECT created_at FROM cash_session_events WHERE kind = 'closed' AND session_id = ?`, [sessionId]);

  const payments = await store.read<ShiftPayment>(`SELECT kind, amount, method, tx_id, subscription_id, sale_id FROM payments WHERE cash_session_id = ?`, [sessionId]);
  const subs = await store.read<{ id: string; tx_id: string }>(`SELECT id, tx_id FROM subscriptions WHERE id IN (SELECT subscription_id FROM payments WHERE cash_session_id = ? AND subscription_id IS NOT NULL)`, [sessionId]);
  const subsByTx = new Map(subs.map((s) => [s.tx_id, s.id]));
  const saleRows = await store.read<{ id: string; tx_id: string }>(`SELECT id, tx_id FROM sales WHERE id IN (SELECT sale_id FROM payments WHERE cash_session_id = ? AND sale_id IS NOT NULL)`, [sessionId]);
  const salesByTx = new Map(saleRows.map((s) => [s.tx_id, s.id]));

  const subscriptions = none();
  const collections = none();
  const sales = none();
  const refunds = none();
  let nonCash = 0;
  for (const p of payments) {
    if (p.method !== 'cash') {
      nonCash += p.kind === 'payment' ? p.amount : -p.amount;
      continue;
    }
    if (p.kind === 'refund') {
      refunds.count += 1;
      refunds.sum += p.amount;
      continue;
    }
    const tally = { subscription: subscriptions, collection: collections, sale: sales }[paymentKind(p, subsByTx, salesByTx)];
    tally.count += 1;
    tally.sum += p.amount;
  }

  const expenseRows = await store.read<{ kind: 'expense' | 'expense_void'; amount: number }>(`SELECT kind, amount FROM expenses WHERE cash_session_id = ? AND paid_from_drawer = 1`, [sessionId]);
  const expenses = none();
  for (const e of expenseRows) {
    const sign = e.kind === 'expense' ? 1 : -1;
    expenses.count += sign;
    expenses.sum += sign * e.amount;
  }
  expenses.count = Math.max(0, expenses.count);

  const count = async (sql: string): Promise<number> => (await store.read<{ n: number }>(sql, [sessionId]))[0]?.n ?? 0;
  const operations =
    payments.length + (await count('SELECT count(*) AS n FROM check_ins WHERE cash_session_id = ?')) + (await count('SELECT count(*) AS n FROM expenses WHERE cash_session_id = ?'));

  const float = head.float ?? 0;
  return {
    sessionId,
    staffName: head.name ?? '',
    openedAt: head.created_at,
    closedAt: closed[0]?.created_at ?? null,
    businessDate: localDate(head.created_at, settings.time_zone),
    partOfDay: partOfDay(head.created_at, settings.time_zone),
    float,
    subscriptions,
    collections,
    sales,
    refunds,
    expenses,
    expected: float + subscriptions.sum + collections.sum + sales.sum - refunds.sum - expenses.sum,
    nonCash,
    operations,
  };
}

export interface CloseResult {
  expected: number;
  counted: number;
  difference: number;
  /** The local copy after the close was made (a failure never undoes the close). */
  copied: boolean;
}

/**
 * Closes the open shift. `expected` is recomputed here, never taken from the
 * screen. Afterwards a local copy is made now and the next snapshot is marked
 * due (the syncer reads `CASH_CLOSE_META` and asks `snapshotDue(…, true)`).
 */
export async function closeShift(ctx: DeskCtx, actor: Actor, sessionId: string, counted: unknown, note: unknown, backup?: BackupCommands): Promise<CloseResult> {
  requirePermission(actor, 'cash');
  const amount = cleanInt(counted, 0, MAX_CASH, 'counted');
  const settings = await loadSettings(ctx.store);
  const open = await openSession(ctx.store, settings);
  if (open === null || open.id !== sessionId) throw new DeskError('not_found');
  const report = await shiftReport(ctx.store, settings, sessionId);
  if (report === null) throw new DeskError('not_found');
  const expected = report.expected;
  const differs = amount !== expected;
  const text = note === undefined || note === null ? null : cleanText(note, 500, 'note', { required: differs });
  if (text === null && differs) throw new DeskError('required', 'note');
  await ctx.store.write(
    [{ table: 'cash_session_events', action: 'insert', row: { id: ctx.newId(), staff_id: actor.staff.id, session_id: sessionId, kind: 'closed', float: null, counted: amount, expected, note: text } }],
    { meta: { [CASH_CLOSE_META]: '1' } },
  );
  let copied = false;
  if (backup !== undefined) {
    try {
      await makeLocalCopy({ store: ctx.store, backup });
      copied = true;
    } catch {
      copied = false;
    }
  }
  return { expected, counted: amount, difference: amount - expected, copied };
}

// ---------------------------------------------------------------------------
// Past shifts

export type PartOfDay = 'morning' | 'afternoon' | 'night';

export interface PastShift {
  sessionId: string;
  staffName: string;
  openedAt: number;
  closedAt: number;
  businessDate: string;
  partOfDay: PartOfDay;
  expected: number;
  counted: number;
  difference: number;
  /** |difference| is over the gym's cash-difference alert. */
  flagged: boolean;
  note: string | null;
}

/** Morning before 12:00, afternoon until 18:00, night after (the gym's clock). */
export function partOfDay(ms: number, timeZone: string): PartOfDay {
  const hour = Number(new Intl.DateTimeFormat('en-GB', { timeZone, hour: '2-digit', hourCycle: 'h23' }).format(ms));
  if (hour < 12) return 'morning';
  return hour < 18 ? 'afternoon' : 'night';
}

/** Closed shifts, newest first. */
export async function pastShifts(store: Pick<DeskStore, 'read'>, settings: Pick<GymSettings, 'time_zone' | 'cash_diff_alert'>, limit = 30): Promise<PastShift[]> {
  const cap = Number.isInteger(limit) && limit > 0 ? Math.min(limit, 500) : 30;
  const rows = await store.read<{ session_id: string; closed_at: number; counted: number | null; expected: number | null; note: string | null; opened_at: number; name: string | null }>(
    `SELECT c.session_id, c.created_at AS closed_at, c.counted, c.expected, c.note, o.created_at AS opened_at, s.name
       FROM cash_session_events c
       JOIN cash_session_events o ON o.id = c.session_id AND o.kind = 'opened'
       LEFT JOIN desk_staff s ON s.id = o.staff_id
      WHERE c.kind = 'closed' ORDER BY c.created_at DESC, c.id DESC LIMIT ?`,
    [cap],
  );
  return rows.map((r) => ({
    sessionId: r.session_id,
    staffName: r.name ?? '',
    openedAt: r.opened_at,
    closedAt: r.closed_at,
    businessDate: localDate(r.opened_at, settings.time_zone),
    partOfDay: partOfDay(r.opened_at, settings.time_zone),
    ...shiftDifference(r.expected, r.counted, settings.cash_diff_alert),
    note: r.note,
  }));
}

/**
 * The money of a closed shift: a null `expected` or `counted` counts as 0, the
 * difference is counted - expected, and it is flagged when its size is over the
 * gym's current alert. Shared by `pastShifts` and the money report (`reports.ts`).
 */
export function shiftDifference(expected: number | null, counted: number | null, alert: number): { expected: number; counted: number; difference: number; flagged: boolean } {
  const e = expected ?? 0;
  const c = counted ?? 0;
  const difference = c - e;
  return { expected: e, counted: c, difference, flagged: Math.abs(difference) > alert };
}

/** What the last closed shift counted (the default float of the next one), or null. */
export async function lastCounted(store: Pick<DeskStore, 'read'>): Promise<number | null> {
  const rows = await store.read<{ counted: number | null }>(`SELECT counted FROM cash_session_events WHERE kind = 'closed' ORDER BY created_at DESC, id DESC LIMIT 1`);
  return rows[0]?.counted ?? null;
}
