// Check-in (board 3, docs/designs/gym_desk.md §6.3 "Check-in"). Nothing here
// shows UI; the page maps the outcome to a screen.
import { allowed, requireActive, requirePermission, type Actor, type DeskCtx } from './ctx';
import { currentDay, stampOf, type Stamp } from './cash';
import { businessDate } from './days';
import { latest, pickForCheckIn, subscriptionView, type SubView } from './derive';
import { DeskError } from './errors';
import { findByBarcode, getCustomer, isLive, type CustomerRow } from './customers';
import { debtOf, emptyData, loadCustomerData, viewsOf } from './queries';
import { loadSettings } from './settings';
import { cleanText } from './text';
import type { DeskStore } from './store';

// A scanner can read the same card twice in a few ms: the "already in today"
// check and its write run one at a time per desk, or both reads would pass.
const queues = new WeakMap<DeskStore, Promise<unknown>>();
function oneAtATime<T>(store: DeskStore, job: () => Promise<T>): Promise<T> {
  const next = (queues.get(store) ?? Promise.resolve()).then(job, job);
  queues.set(store, next.catch(() => undefined));
  return next;
}

export type RefusedResult = 'frozen' | 'expired' | 'no_sessions' | 'none' | 'not_started';

export type CheckInOutcome =
  | { kind: 'unknown'; barcode: string }
  | { kind: 'already'; customer: CustomerRow; at: number }
  | { kind: 'ok'; customer: CustomerRow; checkInId: string; view: SubView; debt: number }
  | { kind: 'refused'; customer: CustomerRow; checkInId: string; result: RefusedResult; view: SubView | null; subscriptionId: string | null; debt: number };

export type OverrideOutcome =
  | { kind: 'already'; customer: CustomerRow; at: number }
  | { kind: 'override'; customer: CustomerRow; checkInId: string; view: SubView | null; debt: number };

/** Nothing is written for an unknown barcode: a check-in needs a customer. */
export async function checkInByBarcode(ctx: DeskCtx, actor: Actor, code: string): Promise<CheckInOutcome> {
  requireActive(actor);
  const customer = await findByBarcode(ctx.store, code);
  if (customer === null) return { kind: 'unknown', barcode: code.slice(0, 64) };
  return checkInCustomer(ctx, actor, customer.id);
}

async function liveCustomer(ctx: DeskCtx, id: string): Promise<CustomerRow> {
  const customer = await getCustomer(ctx.store, id);
  if (customer === null || !isLive(customer)) throw new DeskError('not_found');
  return customer;
}

/** The first non-voided ok/override check-in of the customer today, if any. */
async function inToday(ctx: DeskCtx, customerId: string, today: string): Promise<number | null> {
  const rows = await ctx.store.read<{ at: number }>(
    `SELECT c.at FROM check_ins c
      WHERE c.customer_id = ? AND c.business_date = ? AND c.result IN ('ok', 'override')
        AND NOT EXISTS (SELECT 1 FROM check_in_voids v WHERE v.check_in_id = c.id)
      ORDER BY c.at, c.id LIMIT 1`,
    [customerId, today],
  );
  return rows[0]?.at ?? null;
}

interface CheckInRow {
  result: string;
  subscription_id: string | null;
  override_reason: string | null;
}

async function writeCheckIn(ctx: DeskCtx, actor: Actor, customerId: string, stamp: Stamp, fields: CheckInRow): Promise<string> {
  const id = ctx.newId();
  await ctx.store.write([
    {
      table: 'check_ins',
      action: 'insert',
      row: { id, staff_id: actor.staff.id, customer_id: customerId, at: ctx.clock(), cash_session_id: stamp.cash_session_id, business_date: stamp.business_date, ...fields },
    },
  ]);
  return id;
}

export async function checkInCustomer(ctx: DeskCtx, actor: Actor, customerId: string): Promise<CheckInOutcome> {
  requireActive(actor);
  return oneAtATime(ctx.store, () => checkInNow(ctx, actor, customerId));
}

async function checkInNow(ctx: DeskCtx, actor: Actor, customerId: string): Promise<CheckInOutcome> {
  const customer = await liveCustomer(ctx, customerId);
  const settings = await loadSettings(ctx.store);
  const today = businessDate(ctx, settings);
  // The business day (an open shift's day) decides "already in"; the calendar day decides subscriptions.
  const stamp = await stampOf(ctx, settings);
  const at = await inToday(ctx, customer.id, stamp.business_date);
  if (at !== null) return { kind: 'already', customer, at };

  const data = (await loadCustomerData(ctx.store, [customer.id])).get(customer.id) ?? emptyData();
  const all = viewsOf(data, today);
  const views = all.filter((v) => v.status !== 'voided');
  const picked = pickForCheckIn(views);
  if (picked !== null) {
    const checkInId = await writeCheckIn(ctx, actor, customer.id, stamp, { result: 'ok', subscription_id: picked.id, override_reason: null });
    // The view counts this check-in: sessions left already dropped.
    const sub = data.subscriptions.find((s) => s.id === picked.id);
    const events = data.events.filter((e) => e.subscription_id === picked.id);
    const view = sub === undefined ? picked : subscriptionView(sub, events, (data.used.get(picked.id) ?? 0) + 1, today);
    return { kind: 'ok', customer, checkInId, view, debt: debtOf(data, all).debtShown };
  }

  const last = latest(views);
  // `active` cannot be the latest here: an active one would have been picked.
  const result: RefusedResult = last === null || last.status === 'active' || last.status === 'voided' ? 'none' : last.status;
  const checkInId = await writeCheckIn(ctx, actor, customer.id, stamp, { result, subscription_id: last?.id ?? null, override_reason: null });
  return { kind: 'refused', customer, checkInId, result, view: last, subscriptionId: last?.id ?? null, debt: debtOf(data, all).debtShown };
}

/**
 * Lets in a customer who would be refused. Needs `check_in_override` (or the
 * owner PIN, `ownerApproved`) and a reason; uses a session of the chosen
 * subscription. Someone already in today is not let in twice.
 */
export async function overrideCheckIn(ctx: DeskCtx, actor: Actor, customerId: string, subscriptionId: string | null, reason: unknown): Promise<OverrideOutcome> {
  if (!allowed(actor, 'check_in_override')) throw new DeskError('forbidden');
  const text = cleanText(reason, 200, 'reason', { required: true });
  const customer = await liveCustomer(ctx, customerId);
  const settings = await loadSettings(ctx.store);
  const today = businessDate(ctx, settings);
  const data = (await loadCustomerData(ctx.store, [customer.id])).get(customer.id) ?? emptyData();
  const all = viewsOf(data, today);
  let view: SubView | null = null;
  if (subscriptionId !== null) {
    view = all.find((v) => v.id === subscriptionId) ?? null;
    if (view === null || view.status === 'voided') throw new DeskError('not_found');
  }
  return oneAtATime(ctx.store, async () => {
    const stamp = await stampOf(ctx, settings);
    const at = await inToday(ctx, customer.id, stamp.business_date);
    if (at !== null) return { kind: 'already', customer, at };
    const checkInId = await writeCheckIn(ctx, actor, customer.id, stamp, { result: 'override', subscription_id: subscriptionId, override_reason: text });
    return { kind: 'override', customer, checkInId, view, debt: debtOf(data, all).debtShown };
  });
}

export async function voidCheckIn(ctx: DeskCtx, actor: Actor, checkInId: string, reason: unknown): Promise<void> {
  requirePermission(actor, 'void');
  const text = cleanText(reason, 200, 'reason', { required: true });
  const rows = await ctx.store.read<{ voided: number }>(
    'SELECT EXISTS (SELECT 1 FROM check_in_voids v WHERE v.check_in_id = c.id) AS voided FROM check_ins c WHERE c.id = ?',
    [checkInId],
  );
  const row = rows[0];
  if (row === undefined) throw new DeskError('not_found');
  if (row.voided === 1) throw new DeskError('already_voided');
  await ctx.store.write([{ table: 'check_in_voids', action: 'insert', row: { id: ctx.newId(), staff_id: actor.staff.id, check_in_id: checkInId, reason: text } }]);
}

export interface TodayCheckIn {
  id: string;
  customerId: string;
  name: string;
  anonymized: boolean;
  barcode: string;
  at: number;
  result: string;
  voided: boolean;
  overrideReason: string | null;
}

export async function todayCheckIns(ctx: DeskCtx): Promise<{ rows: TodayCheckIn[]; counts: { all: number; override: number; refused: number } }> {
  const today = await currentDay(ctx, await loadSettings(ctx.store));
  const found = await ctx.store.read<{
    id: string;
    customer_id: string;
    name: string;
    anonymized_at: number | null;
    barcode: string;
    at: number;
    result: string;
    voided: number;
    override_reason: string | null;
  }>(
    `SELECT c.id, c.customer_id, u.name, u.anonymized_at, u.barcode, c.at, c.result, c.override_reason,
            EXISTS (SELECT 1 FROM check_in_voids v WHERE v.check_in_id = c.id) AS voided
       FROM check_ins c JOIN customers u ON u.id = c.customer_id
      WHERE c.business_date = ? ORDER BY c.at DESC, c.id DESC`,
    [today],
  );
  const rows = found.map((r) => ({
    id: r.id,
    customerId: r.customer_id,
    name: r.name,
    anonymized: r.anonymized_at !== null,
    barcode: r.barcode,
    at: r.at,
    result: r.result,
    voided: r.voided === 1,
    overrideReason: r.override_reason,
  }));
  const live = rows.filter((r) => !r.voided);
  return {
    rows,
    counts: {
      all: live.filter((r) => r.result === 'ok' || r.result === 'override').length,
      override: live.filter((r) => r.result === 'override').length,
      refused: live.filter((r) => r.result !== 'ok' && r.result !== 'override').length,
    },
  };
}

export interface CustomerCheckIn {
  id: string;
  at: number;
  business_date: string;
  result: string;
  voided: boolean;
  overrideReason: string | null;
}

/** One customer's check-ins, newest first (voided ones included, flagged). */
export async function customerCheckIns(store: DeskStore, customerId: string, limit = 100): Promise<CustomerCheckIn[]> {
  const cap = Number.isInteger(limit) && limit > 0 ? Math.min(limit, 1000) : 100;
  const rows = await store.read<{ id: string; at: number; business_date: string; result: string; override_reason: string | null; voided: number }>(
    `SELECT c.id, c.at, c.business_date, c.result, c.override_reason,
            EXISTS (SELECT 1 FROM check_in_voids v WHERE v.check_in_id = c.id) AS voided
       FROM check_ins c WHERE c.customer_id = ? ORDER BY c.at DESC, c.id DESC LIMIT ?`,
    [customerId, cap],
  );
  return rows.map((r) => ({ id: r.id, at: r.at, business_date: r.business_date, result: r.result, voided: r.voided === 1, overrideReason: r.override_reason }));
}
