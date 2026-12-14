// Check-in (board 3, docs/designs/gym_desk.md §6.3 "Check-in"). Nothing here
// shows UI; the page maps the outcome to a screen.
import { allowed, requireActive, requirePermission, type Actor, type DeskCtx } from './ctx';
import { currentDay, stampOf } from './cash';
import { businessDate, localDate } from './days';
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

/** Where a check-in comes from: the desk's clock and shift, or a member's request (§6.14). */
interface Via {
  at: number;
  /** The calendar date in the gym's zone: what subscriptions are judged on. */
  today: string;
  cashSessionId: string | null;
  businessDate: string;
  /** The request this check-in records; null for a scan or a manual check-in. */
  requestId: string | null;
}

async function writeCheckIn(ctx: DeskCtx, actor: Actor, customerId: string, via: Via, fields: CheckInRow): Promise<string> {
  const id = ctx.newId();
  await ctx.store.write(
    [
      {
        table: 'check_ins',
        action: 'insert',
        row: {
          id,
          staff_id: actor.staff.id,
          customer_id: customerId,
          at: via.at,
          cash_session_id: via.cashSessionId,
          business_date: via.businessDate,
          source: via.requestId === null ? 'desk' : 'app',
          request_id: via.requestId,
          ...fields,
        },
      },
    ],
    // The request is marked in the same transaction as its check-in.
    via.requestId === null ? {} : { handled: { requestId: via.requestId, outcome: 'recorded' } },
  );
  return id;
}

export async function checkInCustomer(ctx: DeskCtx, actor: Actor, customerId: string): Promise<CheckInOutcome> {
  requireActive(actor);
  return oneAtATime(ctx.store, () => checkInNow(ctx, actor, customerId));
}

async function checkInNow(ctx: DeskCtx, actor: Actor, customerId: string, request?: AppRequest): Promise<CheckInOutcome> {
  const customer = await liveCustomer(ctx, customerId);
  const settings = await loadSettings(ctx.store);
  // The business day (an open shift's day) decides "already in"; the calendar day decides subscriptions.
  const stamp = await stampOf(ctx, settings);
  const via: Via =
    request === undefined
      ? { at: ctx.clock(), today: businessDate(ctx, settings), cashSessionId: stamp.cash_session_id, businessDate: stamp.business_date, requestId: null }
      : {
          // A member's request is recorded as it was: its own time and day. The open shift
          // only takes it when it is the same day (a request that waited for days belongs to no drawer).
          at: request.at,
          today: localDate(request.at, settings.time_zone),
          cashSessionId: stamp.business_date === request.business_date ? stamp.cash_session_id : null,
          businessDate: request.business_date,
          requestId: request.id,
        };
  const at = await inToday(ctx, customer.id, via.businessDate);
  if (at !== null) return { kind: 'already', customer, at };

  const today = via.today;
  const data = (await loadCustomerData(ctx.store, [customer.id])).get(customer.id) ?? emptyData();
  const all = viewsOf(data, today);
  const views = all.filter((v) => v.status !== 'voided');
  const picked = pickForCheckIn(views);
  if (picked !== null) {
    const checkInId = await writeCheckIn(ctx, actor, customer.id, via, { result: 'ok', subscription_id: picked.id, override_reason: null });
    // The view counts this check-in: sessions left already dropped.
    const sub = data.subscriptions.find((s) => s.id === picked.id);
    const events = data.events.filter((e) => e.subscription_id === picked.id);
    const view = sub === undefined ? picked : subscriptionView(sub, events, (data.used.get(picked.id) ?? 0) + 1, today);
    return { kind: 'ok', customer, checkInId, view, debt: debtOf(data, all).debtShown };
  }

  const last = latest(views);
  // `active` cannot be the latest here: an active one would have been picked.
  const result: RefusedResult = last === null || last.status === 'active' || last.status === 'voided' ? 'none' : last.status;
  const checkInId = await writeCheckIn(ctx, actor, customer.id, via, { result, subscription_id: last?.id ?? null, override_reason: null });
  return { kind: 'refused', customer, checkInId, result, view: last, subscriptionId: last?.id ?? null, debt: debtOf(data, all).debtShown };
}

// ---------------------------------------------------------------------------
// Check-in requests from the Azm app (docs/designs/gym_desk.md §6.14)

/** A pulled request, as the desk stores it. `at` is UTC ms. */
export interface AppRequest {
  id: string;
  customer_id: string;
  at: number;
  business_date: string;
  hint: string;
}

/** What the hint (the server's view of the subscription) is called for a result of the desk. */
export const hintOfResult = (result: string): string => (result === 'ok' || result === 'override' ? 'active' : result);

/**
 * Turns a member's request into the official check-in: the same decision as a
 * scan, with the request's own time and day (docs/designs/gym_desk.md §6.14).
 * Written once per request (a local unique index on `request_id`); a member
 * who is already in that day gets no second row. Returns `skipped` when the
 * customer cannot be checked in (archived or deleted), and marks the request.
 */
export async function checkInFromRequest(ctx: DeskCtx, actor: Actor, request: AppRequest): Promise<CheckInOutcome | { kind: 'skipped' }> {
  requireActive(actor);
  return oneAtATime(ctx.store, async () => {
    const done = await ctx.store.read<{ at: number }>('SELECT at FROM check_ins WHERE request_id = ?', [request.id]);
    const first = done[0];
    if (first !== undefined) {
      await ctx.store.markRequestHandled(request.id, 'recorded');
      const customer = await getCustomer(ctx.store, request.customer_id);
      return customer === null ? { kind: 'skipped' } : { kind: 'already', customer, at: first.at };
    }
    const customer = await getCustomer(ctx.store, request.customer_id);
    if (customer === null) throw new DeskError('not_found'); // not here yet: tried again after the next pull
    if (!isLive(customer)) {
      await ctx.store.markRequestHandled(request.id, 'skipped');
      return { kind: 'skipped' };
    }
    const outcome = await checkInNow(ctx, actor, request.customer_id, request);
    if (outcome.kind === 'already') await ctx.store.markRequestHandled(request.id, 'already');
    return outcome;
  });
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
    const checkInId = await writeCheckIn(ctx, actor, customer.id, { at: ctx.clock(), today, cashSessionId: stamp.cash_session_id, businessDate: stamp.business_date, requestId: null }, { result: 'override', subscription_id: subscriptionId, override_reason: text });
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
  /** `app`: made from a member's request (§6.14). */
  source: 'desk' | 'app';
  /** The customer's photo (null: none, or a deleted member). */
  photoId: string | null;
  /** True for an app check-in whose result differs from what the app told the member. */
  hintDiffers: boolean;
  /** What the app told the member (`active`, `expired`...), for an app check-in. */
  hint: string | null;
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
    source: string;
    photo_id: string | null;
    hint: string | null;
  }>(
    `SELECT c.id, c.customer_id, u.name, u.anonymized_at, u.barcode, c.at, c.result, c.override_reason, c.source,
            u.photo_id, r.hint,
            EXISTS (SELECT 1 FROM check_in_voids v WHERE v.check_in_id = c.id) AS voided
       FROM check_ins c JOIN customers u ON u.id = c.customer_id
       LEFT JOIN checkin_requests r ON r.id = c.request_id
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
    source: r.source === 'app' ? ('app' as const) : ('desk' as const),
    photoId: r.anonymized_at === null ? r.photo_id : null,
    hint: r.source === 'app' ? r.hint : null,
    // `override` is the desk's own decision on a refused member: not a mismatch to flag.
    hintDiffers: r.source === 'app' && r.hint !== null && r.result !== 'override' && r.hint !== hintOfResult(r.result),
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
