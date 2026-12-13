// Debt payments and refunds (docs/designs/gym_desk.md §6.3, W3a). A payment
// is allocated to what the customer still owes, oldest first; a refund is a
// `refund` row pointing at its payment. Payments are append-only.
import { requireActive, allowed, requirePermission, type Actor, type DeskCtx } from './ctx';
import { paymentKind, stampOf, type PaymentKindOf } from './cash';
import { debtOf, emptyData, loadCustomerData, viewsOf } from './queries';
import { DeskError } from './errors';
import { getCustomer, isLive } from './customers';
import { loadSettings } from './settings';
import type { DeskStore } from './store';
import { cleanText } from './text';
import { businessDate } from './days';

export const METHODS = ['cash', 'card', 'wallet', 'transfer'] as const;
export type Method = (typeof METHODS)[number];

export const isMethod = (value: unknown): value is Method => typeof value === 'string' && (METHODS as readonly string[]).includes(value);

/** Something a customer owes money on: subscriptions first, then credit sales, each oldest first. */
export interface OwedItem {
  kind: 'subscription' | 'sale';
  id: string;
  owed: number;
}

export interface Allocation {
  item: OwedItem;
  amount: number;
}

/** Pure: spreads [amount] over [items] in the order given, each up to what it still owes. */
export function allocate(items: readonly OwedItem[], amount: number): { parts: Allocation[]; left: number } {
  const parts: Allocation[] = [];
  let left = amount;
  for (const item of items) {
    if (left <= 0) break;
    if (item.owed <= 0) continue;
    const part = Math.min(item.owed, left);
    parts.push({ item, amount: part });
    left -= part;
  }
  return { parts, left };
}

/** What each non-voided subscription and credit sale of the customer still owes: agreed − payments + refunds. */
export async function owedItems(store: DeskStore, customerId: string, today: string): Promise<{ items: OwedItem[]; debt: number }> {
  const data = (await loadCustomerData(store, [customerId])).get(customerId) ?? emptyData();
  const views = viewsOf(data, today);
  const voided = new Set(views.filter((v) => v.status === 'voided').map((v) => v.id));
  const items = data.subscriptions
    .filter((s) => !voided.has(s.id))
    .sort((a, b) => a.created_at - b.created_at || a.id.localeCompare(b.id))
    .map((s): OwedItem => {
      let owed = s.agreed_price;
      for (const p of data.payments) if (p.subscription_id === s.id) owed += p.kind === 'payment' ? -p.amount : p.amount;
      return { kind: 'subscription', id: s.id, owed };
    });
  const sales = data.creditSales
    .filter((sale) => !sale.voided)
    .sort((a, b) => a.created_at - b.created_at || a.id.localeCompare(b.id))
    .map((sale): OwedItem => {
      let owed = sale.total;
      for (const p of data.payments) if (p.sale_id === sale.id) owed += p.kind === 'payment' ? -p.amount : p.amount;
      return { kind: 'sale', id: sale.id, owed };
    });
  return { items: [...items, ...sales], debt: debtOf(data, views).debtShown };
}

/** Collects [amount] of the customer's debt. Returns the payment ids (one per allocation, one tx). */
export async function collectPayment(ctx: DeskCtx, actor: Actor, customerId: string, amount: unknown, method: unknown): Promise<string[]> {
  if (!allowed(actor, 'subscribe') && !allowed(actor, 'sell')) throw new DeskError('forbidden');
  requireActive(actor);
  const { store } = ctx;
  const customer = await getCustomer(store, customerId);
  if (customer === null || !isLive(customer)) throw new DeskError('not_found');
  if (typeof amount !== 'number' || !Number.isInteger(amount)) throw new DeskError('invalid', 'amount');
  if (!isMethod(method)) throw new DeskError('invalid', 'method');
  if (amount < 1) throw new DeskError('out_of_range', 'amount');
  const settings = await loadSettings(store);
  const { items, debt } = await owedItems(store, customer.id, businessDate(ctx, settings));
  if (amount > debt) throw new DeskError('overpaid', 'amount');
  const { parts, left } = allocate(items, amount);
  if (left > 0 || parts.length === 0) throw new DeskError('overpaid', 'amount');
  const stamp = await stampOf(ctx, settings);
  const ids = parts.map(() => ctx.newId());
  await store.write(
    parts.map((part, i) => ({
      table: 'payments',
      action: 'insert' as const,
      row: {
        id: ids[i],
        staff_id: actor.staff.id,
        customer_id: customer.id,
        kind: 'payment',
        amount: part.amount,
        method,
        subscription_id: part.item.kind === 'subscription' ? part.item.id : null,
        sale_id: part.item.kind === 'sale' ? part.item.id : null,
        refund_of: null,
        cash_session_id: stamp.cash_session_id,
        business_date: stamp.business_date,
        source: 'desk',
      },
    })),
  );
  return ids;
}

interface PaymentRowFull {
  id: string;
  customer_id: string | null;
  kind: 'payment' | 'refund';
  amount: number;
  method: Method;
  subscription_id: string | null;
  sale_id: string | null;
}

/** What is left of a payment to refund: its amount less its earlier refunds. */
async function refundable(store: DeskStore, payment: PaymentRowFull): Promise<number> {
  const rows = await store.read<{ total: number | null }>(`SELECT sum(amount) AS total FROM payments WHERE kind = 'refund' AND refund_of = ?`, [payment.id]);
  return payment.amount - (rows[0]?.total ?? 0);
}

/**
 * Refunds all or part of a payment: a `refund` row with the payment's
 * customer, subscription, sale and method. The reason is checked here and
 * shown on screen, but not stored (the `payments` table has no column for
 * it); the server raises the `refund` alert by itself.
 */
export async function refundPayment(ctx: DeskCtx, actor: Actor, paymentId: string, amount: unknown, reason: unknown): Promise<string> {
  requirePermission(actor, 'void');
  cleanText(reason, 200, 'reason', { required: true });
  if (typeof amount !== 'number' || !Number.isInteger(amount)) throw new DeskError('invalid', 'amount');
  const { store } = ctx;
  const found = await store.read<PaymentRowFull>('SELECT id, customer_id, kind, amount, method, subscription_id, sale_id FROM payments WHERE id = ?', [paymentId]);
  const payment = found[0];
  if (payment === undefined || payment.kind !== 'payment') throw new DeskError('not_found');
  const left = await refundable(store, payment);
  if (amount < 1 || amount > left) throw new DeskError('out_of_range', 'amount');
  const stamp = await stampOf(ctx, await loadSettings(store));
  const id = ctx.newId();
  await store.write([
    {
      table: 'payments',
      action: 'insert',
      row: {
        id,
        staff_id: actor.staff.id,
        customer_id: payment.customer_id,
        kind: 'refund',
        amount,
        method: payment.method,
        subscription_id: payment.subscription_id,
        sale_id: payment.sale_id,
        refund_of: payment.id,
        cash_session_id: stamp.cash_session_id,
        business_date: stamp.business_date,
        source: 'desk',
      },
    },
  ]);
  return id;
}

export interface PaymentLine {
  id: string;
  kind: 'payment' | 'refund';
  amount: number;
  method: Method;
  at: number;
  businessDate: string;
  staffName: string;
  /** For a refund: the payment it refunds. */
  refundOf: string | null;
  /** For a payment: what can still be refunded. */
  refundable: number;
  /** `subscription` (paid at the sale), `collection` (a debt paid later) or `sale`. */
  what: PaymentKindOf;
}

/** One customer's payments and refunds, newest first (at most [limit]). */
export async function customerPayments(store: DeskStore, customerId: string, limit = 100): Promise<PaymentLine[]> {
  const cap = Number.isInteger(limit) && limit > 0 ? Math.min(limit, 1000) : 100;
  const rows = await store.read<{
    id: string;
    kind: 'payment' | 'refund';
    amount: number;
    method: Method;
    created_at: number;
    business_date: string;
    name: string | null;
    refund_of: string | null;
    subscription_id: string | null;
    sale_id: string | null;
    tx_id: string;
  }>(
    `SELECT p.id, p.kind, p.amount, p.method, p.created_at, p.business_date, s.name, p.refund_of, p.subscription_id, p.sale_id, p.tx_id
       FROM payments p LEFT JOIN desk_staff s ON s.id = p.staff_id
      WHERE p.customer_id = ? ORDER BY p.created_at DESC, p.id DESC`,
    [customerId],
  );
  const subs = await store.read<{ id: string; tx_id: string }>('SELECT id, tx_id FROM subscriptions WHERE customer_id = ?', [customerId]);
  const subsByTx = new Map(subs.map((s) => [s.tx_id, s.id]));
  const saleRows = await store.read<{ id: string; tx_id: string }>('SELECT id, tx_id FROM sales WHERE customer_id = ?', [customerId]);
  const salesByTx = new Map(saleRows.map((s) => [s.tx_id, s.id]));
  const refunded = new Map<string, number>();
  for (const r of rows) if (r.kind === 'refund' && r.refund_of !== null) refunded.set(r.refund_of, (refunded.get(r.refund_of) ?? 0) + r.amount);
  const whatOf = new Map(rows.filter((r) => r.kind === 'payment').map((r) => [r.id, paymentKind(r, subsByTx, salesByTx)]));
  return rows.slice(0, cap).map((r) => ({
    id: r.id,
    kind: r.kind,
    amount: r.amount,
    method: r.method,
    at: r.created_at,
    businessDate: r.business_date,
    staffName: r.name ?? '',
    refundOf: r.refund_of,
    refundable: r.kind === 'payment' ? r.amount - (refunded.get(r.id) ?? 0) : 0,
    // A refund is what its payment was.
    what: (r.refund_of === null ? undefined : whatOf.get(r.refund_of)) ?? paymentKind(r, subsByTx, salesByTx),
  }));
}
