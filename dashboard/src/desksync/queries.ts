// Bulk reads behind the customer views: a handful of queries for any number
// of customers (never one query per customer). All parameterized.
import { customerDebt, subscriptionView, type Debt, type SubEventRow, type SubscriptionRow, type SubView } from './derive';
import type { DeskStore } from './store';

export interface PaymentRow {
  id: string;
  customer_id: string;
  kind: 'payment' | 'refund';
  amount: number;
  method: string;
  subscription_id: string | null;
  sale_id: string | null;
  created_at: number;
  business_date: string;
}

export interface CreditSaleRow {
  id: string;
  total: number;
  voided: boolean;
  created_at: number;
}

export interface CustomerData {
  subscriptions: SubscriptionRow[];
  events: SubEventRow[];
  /** Check-ins that used a session (ok/override, not voided), per subscription id. */
  used: Map<string, number>;
  payments: PaymentRow[];
  creditSales: CreditSaleRow[];
}

export const emptyData = (): CustomerData => ({ subscriptions: [], events: [], used: new Map(), payments: [], creditSales: [] });

const CHUNK = 500;

const SUB_COLUMNS = 's.id, s.customer_id, s.pkg_name, s.pkg_days, s.pkg_sessions, s.start_date, s.list_price, s.discount, s.agreed_price, s.created_at';

/**
 * Subscriptions, events, used sessions, payments and credit sales of the given
 * customers (all customers when `customerIds` is undefined), keyed by customer
 * id. Five queries per chunk of 500 ids.
 */
export async function loadCustomerData(store: DeskStore, customerIds?: string[]): Promise<Map<string, CustomerData>> {
  const result = new Map<string, CustomerData>();
  const slot = (id: string): CustomerData => {
    let data = result.get(id);
    if (data === undefined) {
      data = emptyData();
      result.set(id, data);
    }
    return data;
  };
  const chunks: (string[] | null)[] = [];
  if (customerIds === undefined) chunks.push(null);
  else for (let i = 0; i < customerIds.length; i += CHUNK) chunks.push(customerIds.slice(i, i + CHUNK));
  for (const id of customerIds ?? []) slot(id);

  for (const chunk of chunks) {
    const marks = chunk === null ? '' : chunk.map(() => '?').join(', ');
    const params = chunk ?? [];
    const only = (column: string): string => (chunk === null ? '' : `WHERE ${column} IN (${marks})`);
    const and = (column: string): string => (chunk === null ? '' : `AND ${column} IN (${marks})`);

    const subs = await store.read<SubscriptionRow>(`SELECT ${SUB_COLUMNS} FROM subscriptions s ${only('s.customer_id')}`, params);
    for (const s of subs) slot(s.customer_id).subscriptions.push(s);
    const owner = new Map(subs.map((s) => [s.id, s.customer_id]));

    const events = await store.read<SubEventRow>(
      `SELECT e.id, e.subscription_id, e.kind, e.on_date, e.days, e.created_at FROM subscription_events e JOIN subscriptions s ON s.id = e.subscription_id ${only('s.customer_id')}`,
      params,
    );
    for (const e of events) {
      const customer = owner.get(e.subscription_id);
      if (customer !== undefined) slot(customer).events.push(e);
    }

    const used = await store.read<{ subscription_id: string; n: number }>(
      `SELECT c.subscription_id, count(*) AS n FROM check_ins c
        WHERE c.result IN ('ok', 'override') AND c.subscription_id IS NOT NULL ${and('c.customer_id')}
          AND NOT EXISTS (SELECT 1 FROM check_in_voids v WHERE v.check_in_id = c.id)
        GROUP BY c.subscription_id`,
      params,
    );
    for (const u of used) {
      const customer = owner.get(u.subscription_id);
      if (customer !== undefined) slot(customer).used.set(u.subscription_id, u.n);
    }

    const payments = await store.read<PaymentRow>(
      `SELECT id, customer_id, kind, amount, method, subscription_id, sale_id, created_at, business_date FROM payments WHERE customer_id IS NOT NULL ${and('customer_id')}`,
      params,
    );
    for (const p of payments) slot(p.customer_id).payments.push(p);

    const sales = await store.read<{ id: string; customer_id: string; total: number; voided: number; created_at: number }>(
      `SELECT s.id, s.customer_id, s.created_at,
              COALESCE((SELECT sum(l.agreed_price) FROM sale_lines l WHERE l.sale_id = s.id), 0) AS total,
              EXISTS (SELECT 1 FROM sales v WHERE v.kind = 'sale_void' AND v.void_of = s.id) AS voided
         FROM sales s WHERE s.kind = 'sale' AND s.on_credit = 1 AND s.customer_id IS NOT NULL ${and('s.customer_id')}`,
      params,
    );
    for (const s of sales) slot(s.customer_id).creditSales.push({ id: s.id, total: s.total, voided: s.voided === 1, created_at: s.created_at });
  }
  return result;
}

/** One view per subscription of the customer (voided ones included, status `voided`). */
export function viewsOf(data: CustomerData, today: string): SubView[] {
  return data.subscriptions.map((sub) =>
    subscriptionView(
      sub,
      data.events.filter((e) => e.subscription_id === sub.id),
      data.used.get(sub.id) ?? 0,
      today,
    ),
  );
}

export function debtOf(data: CustomerData, views: SubView[]): Debt {
  const voided = new Set(views.filter((v) => v.status === 'voided').map((v) => v.id));
  return customerDebt({
    subscriptions: data.subscriptions.map((s) => ({ id: s.id, agreed_price: s.agreed_price, voided: voided.has(s.id) })),
    creditSales: data.creditSales,
    payments: data.payments,
  });
}
