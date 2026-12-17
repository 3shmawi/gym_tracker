// Selling and managing subscriptions (docs/designs/gym_desk.md §6.3
// "Packages and subscription actions"). Subscriptions are append-only: what
// happens afterwards is an event row, and status/end date are derived.
import { stampOf } from './cash';
import { allowed, ownerStaffId, requireOwner, requirePermission, type Actor, type DeskCtx } from './ctx';
import { addDays, businessDate, isDate } from './days';
import { subscriptionView, type SubView } from './derive';
import { DeskError } from './errors';
import { getCustomer, isLive } from './customers';
import { getPackage, type Package } from './packages';
import { loadCustomerData, emptyData, viewsOf } from './queries';
import { loadSettings, type GymSettings } from './settings';
import { can } from './staff';
import type { HandledMark } from './store';
import { cleanInt, cleanText, isRecord } from './text';

export interface Quote {
  list_price: number;
  discount: number;
  agreed_price: number;
  endDate: string;
  /** The discount is above the gym's limit: needs `discount_over_limit` or the owner PIN. */
  overLimit: boolean;
}

export function quote(pkg: Pick<Package, 'list_price' | 'days'>, settings: Pick<GymSettings, 'discount_limit_pct'>, discount: unknown, startDate: string): Quote {
  if (!isDate(startDate)) throw new DeskError('invalid', 'startDate');
  const amount = cleanInt(discount, 0, pkg.list_price, 'discount');
  return {
    list_price: pkg.list_price,
    discount: amount,
    agreed_price: pkg.list_price - amount,
    endDate: addDays(startDate, pkg.days - 1),
    overLimit: amount * 100 > pkg.list_price * settings.discount_limit_pct,
  };
}

/** A renewal starts the day after the current subscription ends; otherwise today. */
export function defaultStartDate(views: SubView[], today: string): string {
  const ends = views.filter((v) => (v.status === 'active' || v.status === 'not_started') && v.endDate !== null && v.endDate >= today).map((v) => v.endDate ?? '');
  const last = ends.sort().at(-1);
  return last === undefined ? today : addDays(last, 1);
}

const METHODS = ['cash', 'card', 'wallet', 'transfer'] as const;
type Method = (typeof METHODS)[number];

export interface SellInput {
  customerId: string;
  packageId: string;
  startDate: unknown;
  discount: unknown;
  coachName?: unknown;
  payment?: { amount: unknown; method: unknown };
}

const START_BEFORE = 31;
const START_AFTER = 366;

export async function sellSubscription(ctx: DeskCtx, actor: Actor, input: SellInput): Promise<{ subscriptionId: string; paymentId: string | null }> {
  requirePermission(actor, 'subscribe');
  const { store } = ctx;
  const customer = await getCustomer(store, input.customerId);
  if (customer === null || !isLive(customer)) throw new DeskError('not_found');
  const pkg = await getPackage(store, input.packageId);
  if (pkg === null) throw new DeskError('not_found');
  if (!pkg.active) throw new DeskError('package_inactive');

  const settings = await loadSettings(store);
  const today = businessDate(ctx, settings);
  const stamp = await stampOf(ctx, settings);
  if (!isDate(input.startDate)) throw new DeskError('invalid', 'startDate');
  if (input.startDate < addDays(today, -START_BEFORE) || input.startDate > addDays(today, START_AFTER)) throw new DeskError('out_of_range', 'startDate');
  const q = quote(pkg, settings, input.discount, input.startDate);
  const coachName = input.coachName === undefined || input.coachName === null ? null : cleanText(input.coachName, 80, 'coachName');

  let approvedBy: string | null = null;
  if (q.overLimit) {
    if (!allowed(actor, 'discount_over_limit')) throw new DeskError('discount_limit');
    approvedBy = can(actor.staff, 'discount_over_limit') ? actor.staff.id : await ownerStaffId(store);
  }

  let pay: { amount: number; method: Method } | null = null;
  if (input.payment !== undefined) {
    if (!isRecord(input.payment)) throw new DeskError('invalid', 'payment');
    const { amount, method } = input.payment;
    if (typeof amount !== 'number' || !Number.isInteger(amount)) throw new DeskError('invalid', 'amount');
    if (amount > q.agreed_price) throw new DeskError('overpaid', 'amount');
    if (amount < 1) throw new DeskError('out_of_range', 'amount');
    if (typeof method !== 'string' || !METHODS.includes(method as Method)) throw new DeskError('invalid', 'method');
    pay = { amount, method: method as Method };
  }

  return writeSale(ctx, actor, {
    customerId: customer.id,
    pkg,
    startDate: input.startDate,
    quote: q,
    approvedBy,
    coachName,
    pay,
    stamp,
    source: 'desk',
    sourceId: null,
  });
}

interface SaleParts {
  customerId: string;
  pkg: Package;
  startDate: string;
  quote: Quote;
  approvedBy: string | null;
  coachName: string | null;
  pay: { amount: number; method: Method } | null;
  stamp: { cash_session_id: string | null; business_date: string };
  /** `desk` for a counter sale; `app` for a member request (then `sourceId` is the request id). */
  source: 'desk' | 'app';
  sourceId: string | null;
  handled?: HandledMark;
}

/** The one place a subscription sale (and its payment) is written: a counter sale and a member request build the same rows. */
async function writeSale(ctx: DeskCtx, actor: Actor, p: SaleParts): Promise<{ subscriptionId: string; paymentId: string | null }> {
  const subscriptionId = ctx.newId();
  const paymentId = p.pay === null ? null : ctx.newId();
  await ctx.store.write(
    [
      {
        table: 'subscriptions',
        action: 'insert',
        row: {
          id: subscriptionId,
          staff_id: actor.staff.id,
          customer_id: p.customerId,
          package_id: p.pkg.id,
          pkg_name: p.pkg.name,
          pkg_days: p.pkg.days,
          pkg_sessions: p.pkg.sessions,
          start_date: p.startDate,
          list_price: p.quote.list_price,
          discount: p.quote.discount,
          agreed_price: p.quote.agreed_price,
          discount_approved_by: p.approvedBy,
          coach_name: p.coachName,
          source: p.source,
          source_id: p.sourceId,
        },
      },
      ...(p.pay === null || paymentId === null
        ? []
        : [
            {
              table: 'payments',
              action: 'insert' as const,
              row: {
                id: paymentId,
                staff_id: actor.staff.id,
                customer_id: p.customerId,
                kind: 'payment',
                amount: p.pay.amount,
                method: p.pay.method,
                subscription_id: subscriptionId,
                sale_id: null,
                refund_of: null,
                cash_session_id: p.stamp.cash_session_id,
                business_date: p.stamp.business_date,
                source: p.source,
              },
            },
          ]),
    ],
    p.handled === undefined ? {} : { handled: p.handled },
  );
  return { subscriptionId, paymentId };
}

/** Why an accepted renewal cannot be applied (the codes of `request_failed`). */
export type RenewFailure = 'customer_gone' | 'package_unavailable' | 'price_changed' | 'renewed_meanwhile';

export interface RenewRequest {
  id: string;
  customer_id: string;
  created_at: number;
  package_id: string | null;
  price: number | null;
  method: string | null;
}

/**
 * Applies an accepted renewal request (docs/designs/member_requests.md R7): the same
 * sale a counter makes, with `source='app'` and the request's id, starting the day the
 * current subscription ends (or today), paid by the method the member used. The
 * owner's row is the actor. A list price above the stored price becomes a discount
 * the owner approved by accepting; a lower price, or a package that is gone, is not applied.
 * The sale and the request's handled mark are ONE write.
 */
export async function sellSubscriptionFromRequest(ctx: DeskCtx, actor: Actor, request: RenewRequest): Promise<{ ok: true; subscriptionId: string } | { ok: false; code: RenewFailure }> {
  requirePermission(actor, 'subscribe');
  const { store } = ctx;
  const customer = await getCustomer(store, request.customer_id);
  if (customer === null || !isLive(customer)) return { ok: false, code: 'customer_gone' };
  const pkg = request.package_id === null ? null : await getPackage(store, request.package_id);
  if (pkg === null || !pkg.active) return { ok: false, code: 'package_unavailable' };
  const price = request.price;
  if (price === null || !Number.isInteger(price) || price < 0 || pkg.list_price < price) return { ok: false, code: 'price_changed' };
  const method = request.method === 'wallet' ? 'wallet' : 'transfer';

  const sold = await store.read<{ n: number }>('SELECT count(*) AS n FROM subscriptions WHERE customer_id = ? AND created_at > ?', [customer.id, request.created_at]);
  if ((sold[0]?.n ?? 0) > 0) return { ok: false, code: 'renewed_meanwhile' };

  const settings = await loadSettings(store);
  const today = businessDate(ctx, settings);
  const stamp = await stampOf(ctx, settings);
  const data = (await loadCustomerData(store, [customer.id])).get(customer.id) ?? emptyData();
  const startDate = defaultStartDate(viewsOf(data, today), today);
  const discount = pkg.list_price - price;
  const q = quote(pkg, settings, discount, startDate);
  const approvedBy = discount > 0 ? await ownerStaffId(store) : null;
  const sale = await writeSale(ctx, actor, {
    customerId: customer.id,
    pkg,
    startDate,
    quote: q,
    approvedBy,
    coachName: null,
    pay: price > 0 ? { amount: price, method } : null,
    stamp,
    source: 'app',
    sourceId: request.id,
    handled: { table: 'member_requests', requestId: request.id, outcome: 'applied' },
  });
  return { ok: true, subscriptionId: sale.subscriptionId };
}

interface Loaded {
  customerId: string;
  view: SubView;
  packageId: string;
  today: string;
}

/** A subscription with its derived view, or `not_found`. */
async function loadSubscription(ctx: DeskCtx, subscriptionId: string): Promise<Loaded> {
  const rows = await ctx.store.read<{ customer_id: string; package_id: string }>('SELECT customer_id, package_id FROM subscriptions WHERE id = ?', [subscriptionId]);
  const row = rows[0];
  if (row === undefined) throw new DeskError('not_found');
  const today = businessDate(ctx, await loadSettings(ctx.store));
  const data = (await loadCustomerData(ctx.store, [row.customer_id])).get(row.customer_id) ?? emptyData();
  const sub = data.subscriptions.find((s) => s.id === subscriptionId);
  if (sub === undefined) throw new DeskError('not_found');
  const view = subscriptionView(
    sub,
    data.events.filter((e) => e.subscription_id === sub.id),
    data.used.get(sub.id) ?? 0,
    today,
  );
  return { customerId: row.customer_id, view, packageId: row.package_id, today };
}

async function writeEvent(
  ctx: DeskCtx,
  actor: Actor,
  subscriptionId: string,
  event: { kind: 'frozen' | 'unfrozen' | 'extended' | 'voided'; on_date: string; days: number | null; reason: string | null; request_id?: string },
  handled?: HandledMark,
): Promise<void> {
  await ctx.store.write([{ table: 'subscription_events', action: 'insert', row: { id: ctx.newId(), staff_id: actor.staff.id, subscription_id: subscriptionId, ...event } }], handled === undefined ? {} : { handled });
}

const DEFAULT_MAX_FREEZE = 30;

/**
 * Freezes from today. With [requestId] (a member request, docs/designs/member_requests.md R7)
 * the event names the request, the request is marked handled in the same write, and the
 * package's freeze limit has no owner override.
 */
export async function freeze(ctx: DeskCtx, actor: Actor, subscriptionId: string, reason?: unknown, requestId?: string): Promise<void> {
  requirePermission(actor, 'subscribe');
  const text = reason === undefined || reason === null ? null : cleanText(reason, 200, 'reason');
  const { view, packageId, today } = await loadSubscription(ctx, subscriptionId);
  if (view.status === 'voided') throw new DeskError('not_active');
  if (view.frozenSince !== null) throw new DeskError('already_frozen');
  if (view.status !== 'active') throw new DeskError('not_active');
  const max = (await getPackage(ctx.store, packageId))?.max_freeze_days ?? DEFAULT_MAX_FREEZE;
  // Past the limit the owner's PIN is needed (the owner role passes).
  if (view.frozenDaysUsed >= max && (requestId !== undefined || (actor.staff.role !== 'owner' && actor.ownerApproved !== true))) throw new DeskError('freeze_limit');
  if (requestId === undefined) {
    await writeEvent(ctx, actor, subscriptionId, { kind: 'frozen', on_date: today, days: null, reason: text });
    return;
  }
  await writeEvent(ctx, actor, subscriptionId, { kind: 'frozen', on_date: today, days: null, reason: text, request_id: requestId }, { table: 'member_requests', requestId, outcome: 'applied' });
}

export async function unfreeze(ctx: DeskCtx, actor: Actor, subscriptionId: string): Promise<void> {
  requirePermission(actor, 'subscribe');
  const { view, today } = await loadSubscription(ctx, subscriptionId);
  if (view.status === 'voided' || view.frozenSince === null) throw new DeskError('not_frozen');
  await writeEvent(ctx, actor, subscriptionId, { kind: 'unfrozen', on_date: today, days: null, reason: null });
}

/** A free extension; always the owner. The server raises the alert. */
export async function extend(ctx: DeskCtx, actor: Actor, subscriptionId: string, days: unknown, reason: unknown): Promise<void> {
  requireOwner(actor);
  const n = cleanInt(days, 1, 365, 'days');
  const text = cleanText(reason, 200, 'reason', { required: true });
  const { view, today } = await loadSubscription(ctx, subscriptionId);
  if (view.status === 'voided') throw new DeskError('already_voided');
  await writeEvent(ctx, actor, subscriptionId, { kind: 'extended', on_date: today, days: n, reason: text });
}

/** Payments stay on the books (refunds are W3). */
export async function voidSubscription(ctx: DeskCtx, actor: Actor, subscriptionId: string, reason: unknown): Promise<void> {
  requirePermission(actor, 'void');
  const text = cleanText(reason, 200, 'reason', { required: true });
  const { view, today } = await loadSubscription(ctx, subscriptionId);
  if (view.status === 'voided') throw new DeskError('already_voided');
  await writeEvent(ctx, actor, subscriptionId, { kind: 'voided', on_date: today, days: null, reason: text });
}

