// The desk's money report by date range (N3b, docs/designs/money_reports.md 6.4):
// the same numbers as the server's `report_range` (supabase/migrations/0038), read
// from the local SQLite, so it works offline. The rules are the SQL's, and
// `supabase/tests/fixtures/money_cases.json` runs on both (test/desksync/reports.test.ts).
//   * Money in / refunds / money out use each row's own `business_date`. Money in
//     ignores voids (it is cash collected; a void shows as a refund). Payments are
//     told apart with `paymentKind(…, subsByTx, salesByTx)` of cash.ts.
//   * Money out, product sales and subscriptions sold leave out what is voided now.
//   * Subscriptions sold and cash sessions are by `created_at` in the gym's zone,
//     as epoch-ms bounds worked out once per range.
// All money is integer piastres. No customer name, phone or id is read or returned,
// and nothing is logged.
import { METHODS, RANGE_MIN_DATE, type CashSession, type Method, type RangeDay, type RangePrevious, type ReportRange } from '../desk-owner/api';
import { rangeProblem } from '../desk-owner/ranges';
import { paymentKind, shiftDifference } from './cash';
import type { DeskCtx } from './ctx';
import { addDays, daysBetween, isDate, isTimeZone, localDate } from './days';
import { DeskError } from './errors';
import { DEFAULT_SETTINGS, loadSettings } from './settings';

/** The most cash sessions a report lists (the server's cap). */
export const SESSIONS_CAP = 200;
/** The expense categories listed before the rest are added up as `other`. */
export const CATEGORY_CAP = 12;
/** Packages and products listed. */
export const TOP_CAP = 10;

export interface DateSpan {
  readonly from: string;
  readonly to: string;
}

/** The first instant (ms) the local date in `zone` is `date` or later: midnight, or the first instant after a skipped one. */
export function zoneDayStart(date: string, zone: string): number {
  const base = Date.parse(`${date}T00:00:00Z`);
  // The zone's offset is never beyond +-15 h, and only whole minutes; look for the minute.
  let lo = Math.floor((base - 16 * 3_600_000) / 60_000);
  let hi = Math.ceil((base + 16 * 3_600_000) / 60_000);
  while (lo < hi) {
    const mid = Math.floor((lo + hi) / 2);
    if (localDate(mid * 60_000, zone) >= date) hi = mid;
    else lo = mid + 1;
  }
  return lo * 60_000;
}

const zero = (): Record<Method, number> => ({ cash: 0, card: 0, wallet: 0, transfer: 0 });
const isMethod = (m: string): m is Method => (METHODS as readonly string[]).includes(m);
/** Postgres `trim()`: spaces only. */
const trimSpaces = (s: string): string => s.replace(/^ +| +$/g, '');
const before = (a: string, b: string): number => (a < b ? -1 : a > b ? 1 : 0);

interface PayRow {
  kind: string;
  amount: number;
  method: string;
  business_date: string;
  tx_id: string;
  subscription_id: string | null;
  sale_id: string | null;
}

/**
 * The report of `from`..`to` (at most 366 days, the first valid day 2020-01-01, no later
 * than tomorrow in the gym's zone) with the previous period: `prev`, or when null the
 * same number of days right before (none when that would end before the first valid day).
 * `owner` is the desk owner: only they get expense categories and cash-session notes.
 * A bad range is a `DeskError('invalid', 'range')`.
 */
export async function reportRange(ctx: DeskCtx, from: string, to: string, prev: DateSpan | null, owner = false): Promise<ReportRange> {
  const settings = await loadSettings(ctx.store);
  const zone = isTimeZone(settings.time_zone) ? settings.time_zone : DEFAULT_SETTINGS.time_zone;
  const tomorrow = addDays(localDate(ctx.clock(), zone), 1);

  if (!isDate(from) || !isDate(to) || rangeProblem(from, to, tomorrow) !== null) throw new DeskError('invalid', 'range');
  let previous: DateSpan | null;
  if (prev !== null) {
    if (!isDate(prev.from) || !isDate(prev.to) || rangeProblem(prev.from, prev.to, tomorrow) !== null || prev.to >= from) throw new DeskError('invalid', 'range');
    previous = prev;
  } else {
    const pt = addDays(from, -1);
    const pf = addDays(pt, -daysBetween(from, to));
    previous = pt < RANGE_MIN_DATE ? null : { from: pf < RANGE_MIN_DATE ? RANGE_MIN_DATE : pf, to: pt };
  }

  const read = ctx.store.read.bind(ctx.store);
  const lo = zoneDayStart(from, zone);
  const hi = zoneDayStart(addDays(to, 1), zone);

  // ---- money in and refunds -------------------------------------------------
  const pays = await read<PayRow>('SELECT kind, amount, method, business_date, tx_id, subscription_id, sale_id FROM payments WHERE business_date BETWEEN ? AND ?', [from, to]);
  const subRows = await read<{ id: string; tx_id: string }>(
    'SELECT id, tx_id FROM subscriptions WHERE id IN (SELECT subscription_id FROM payments WHERE business_date BETWEEN ? AND ? AND subscription_id IS NOT NULL)',
    [from, to],
  );
  const saleRows = await read<{ id: string; tx_id: string }>(
    'SELECT id, tx_id FROM sales WHERE id IN (SELECT sale_id FROM payments WHERE business_date BETWEEN ? AND ? AND sale_id IS NOT NULL)',
    [from, to],
  );
  const subsByTx = new Map(subRows.map((s) => [s.tx_id, s.id]));
  const salesByTx = new Map(saleRows.map((s) => [s.tx_id, s.id]));

  const days = new Map<string, { in: number; refunds: number; out: number }>();
  for (let day = from; day <= to; day = addDays(day, 1)) days.set(day, { in: 0, refunds: 0, out: 0 });
  const moneyIn = { total: 0, subscriptions: 0, sales: 0, collections: 0, byMethod: zero() };
  const refunds = { total: 0, byMethod: zero() };
  for (const p of pays) {
    const day = days.get(p.business_date);
    if (p.kind === 'payment') {
      const what = paymentKind(p, subsByTx, salesByTx);
      moneyIn.total += p.amount;
      moneyIn[what === 'subscription' ? 'subscriptions' : what === 'sale' ? 'sales' : 'collections'] += p.amount;
      if (isMethod(p.method)) moneyIn.byMethod[p.method] += p.amount;
      if (day !== undefined) day.in += p.amount;
    } else if (p.kind === 'refund') {
      refunds.total += p.amount;
      if (isMethod(p.method)) refunds.byMethod[p.method] += p.amount;
      if (day !== undefined) day.refunds += p.amount;
    }
  }

  // ---- money out: expenses not voided now -----------------------------------
  const expenses = await read<{ amount: number; category: string; business_date: string }>(
    `SELECT amount, category, business_date FROM expenses
      WHERE kind = 'expense' AND business_date BETWEEN ? AND ?
        AND id NOT IN (SELECT void_of FROM expenses WHERE kind = 'expense_void' AND void_of IS NOT NULL)`,
    [from, to],
  );
  let outTotal = 0;
  let stockPurchases = 0;
  const groups = new Map<string, { amount: number; spellings: Map<string, number> }>();
  for (const x of expenses) {
    outTotal += x.amount;
    const day = days.get(x.business_date);
    if (day !== undefined) day.out += x.amount;
    const shown = trimSpaces(x.category);
    const key = shown.toLowerCase();
    if (key === 'stock_purchase') stockPurchases += x.amount;
    const group = groups.get(key) ?? { amount: 0, spellings: new Map<string, number>() };
    group.amount += x.amount;
    group.spellings.set(shown, (group.spellings.get(shown) ?? 0) + 1);
    groups.set(key, group);
  }
  let byCategory: { category: string; amount: number }[] | null = null;
  if (owner) {
    // Each group shows its most common spelling (the first in order on a tie); the 12 largest, the rest as `other`.
    const ranked = [...groups.values()]
      .map((g) => ({ category: [...g.spellings].sort((a, b) => b[1] - a[1] || before(a[0], b[0]))[0]?.[0] ?? '', amount: g.amount }))
      .sort((a, b) => b.amount - a.amount || before(a.category, b.category));
    byCategory = ranked.slice(0, CATEGORY_CAP);
    const rest = ranked.slice(CATEGORY_CAP);
    if (rest.length > 0) byCategory.push({ category: 'other', amount: rest.reduce((a, c) => a + c.amount, 0) });
  }

  const dayList: RangeDay[] = [...days].map(([date, d]) => ({ date, in: d.in, refunds: d.refunds, out: d.out, net: d.in - d.refunds - d.out }));

  // ---- subscriptions sold: created in the range, not voided now -------------
  const sold = await read<{ pkg_name: string; agreed_price: number; renewal: number }>(
    `SELECT s.pkg_name, s.agreed_price,
            EXISTS (SELECT 1 FROM subscriptions o
                     WHERE o.customer_id = s.customer_id
                       AND (o.created_at < s.created_at OR (o.created_at = s.created_at AND o.id < s.id))
                       AND NOT EXISTS (SELECT 1 FROM subscription_events e WHERE e.subscription_id = o.id AND e.kind = 'voided')) AS renewal
       FROM subscriptions s
      WHERE s.created_at >= ? AND s.created_at < ?
        AND NOT EXISTS (SELECT 1 FROM subscription_events e WHERE e.subscription_id = s.id AND e.kind = 'voided')`,
    [lo, hi],
  );
  const packages = new Map<string, { count: number; value: number }>();
  let renewals = 0;
  let value = 0;
  for (const s of sold) {
    if (s.renewal === 1) renewals += 1;
    value += s.agreed_price;
    const p = packages.get(s.pkg_name) ?? { count: 0, value: 0 };
    p.count += 1;
    p.value += s.agreed_price;
    packages.set(s.pkg_name, p);
  }
  const byPackage = [...packages]
    .map(([name, p]) => ({ package: name, count: p.count, value: p.value }))
    .sort((a, b) => b.count - a.count || b.value - a.value || before(a.package, b.package))
    .slice(0, TOP_CAP);

  // ---- top products by revenue: sale lines of sales in the range, not voided -
  const productRows = await read<{ pid: string; name: string; qty: number; revenue: number }>(
    `SELECT pr.id AS pid, pr.name AS name, SUM(l.qty) AS qty, SUM(l.agreed_price) AS revenue
       FROM sales sa
       JOIN sale_lines l ON l.sale_id = sa.id
       JOIN products pr ON pr.id = l.product_id
      WHERE sa.kind = 'sale' AND sa.business_date BETWEEN ? AND ?
        AND sa.id NOT IN (SELECT void_of FROM sales WHERE kind = 'sale_void' AND void_of IS NOT NULL)
      GROUP BY pr.id, pr.name`,
    [from, to],
  );
  const products = productRows
    .sort((a, b) => b.revenue - a.revenue || before(a.name, b.name) || before(a.pid, b.pid))
    .slice(0, TOP_CAP)
    .map((p) => ({ name: p.name, qty: p.qty, revenue: p.revenue }));

  // ---- closed cash sessions opened in the range (pastShifts' rules) ----------
  const sessionRows = await read<{ opened_ms: number; closed_ms: number; staff_name: string | null; expected: number | null; counted: number | null; note: string | null }>(
    `SELECT o.created_at AS opened_ms, c.created_at AS closed_ms, s.name AS staff_name, c.expected, c.counted, c.note
       FROM cash_session_events o
       JOIN cash_session_events c ON c.session_id = o.id AND c.kind = 'closed'
       LEFT JOIN desk_staff s ON s.id = o.staff_id
      WHERE o.kind = 'opened' AND o.created_at >= ? AND o.created_at < ?
      ORDER BY c.created_at DESC, c.id DESC
      LIMIT ?`,
    [lo, hi, SESSIONS_CAP + 1],
  );
  const cashSessions: CashSession[] = sessionRows.slice(0, SESSIONS_CAP).map((r) => ({
    openedAt: new Date(r.opened_ms),
    closedAt: new Date(r.closed_ms),
    businessDate: localDate(r.opened_ms, zone),
    staffName: r.staff_name,
    ...shiftDifference(r.expected, r.counted, settings.cash_diff_alert),
    note: owner ? r.note : undefined,
  }));

  return {
    asOf: null,
    from,
    to,
    timeZone: zone,
    moneyIn,
    refunds,
    moneyOut: { total: outTotal, stockPurchases, byCategory },
    net: moneyIn.total - refunds.total - outTotal,
    days: dayList,
    subscriptions: { count: sold.length, new: sold.length - renewals, renewals, value, byPackage },
    products,
    cashSessions,
    cashSessionsTruncated: sessionRows.length > SESSIONS_CAP,
    previous: previous === null ? null : await previousTotals(ctx, previous, zone),
  };
}

async function previousTotals(ctx: DeskCtx, span: DateSpan, zone: string): Promise<RangePrevious> {
  const sum = async (sql: string, params: (string | number)[]): Promise<number> => (await ctx.store.read<{ n: number }>(sql, params))[0]?.n ?? 0;
  const moneyIn = await sum(`SELECT COALESCE(SUM(amount), 0) AS n FROM payments WHERE kind = 'payment' AND business_date BETWEEN ? AND ?`, [span.from, span.to]);
  const refunds = await sum(`SELECT COALESCE(SUM(amount), 0) AS n FROM payments WHERE kind = 'refund' AND business_date BETWEEN ? AND ?`, [span.from, span.to]);
  const moneyOut = await sum(
    `SELECT COALESCE(SUM(amount), 0) AS n FROM expenses
      WHERE kind = 'expense' AND business_date BETWEEN ? AND ?
        AND id NOT IN (SELECT void_of FROM expenses WHERE kind = 'expense_void' AND void_of IS NOT NULL)`,
    [span.from, span.to],
  );
  const subscriptions = await sum(
    `SELECT count(*) AS n FROM subscriptions s
      WHERE s.created_at >= ? AND s.created_at < ?
        AND NOT EXISTS (SELECT 1 FROM subscription_events e WHERE e.subscription_id = s.id AND e.kind = 'voided')`,
    [zoneDayStart(span.from, zone), zoneDayStart(addDays(span.to, 1), zone)],
  );
  return { from: span.from, to: span.to, moneyIn, refunds, moneyOut, net: moneyIn - refunds - moneyOut, subscriptions };
}
