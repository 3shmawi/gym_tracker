// The derived values of docs/designs/gym_desk.md §6.3 (end date, days left,
// sessions left, status, debt). Pure: rows in, numbers out.
import { addDays, daysBetween } from './days';

export type SubStatus = 'voided' | 'frozen' | 'not_started' | 'expired' | 'no_sessions' | 'active';

export interface SubscriptionRow {
  id: string;
  customer_id: string;
  pkg_name: string;
  pkg_days: number;
  pkg_sessions: number | null;
  start_date: string;
  list_price: number;
  discount: number;
  agreed_price: number;
  created_at: number;
}

export interface SubEventRow {
  id: string;
  subscription_id: string;
  kind: 'frozen' | 'unfrozen' | 'extended' | 'voided';
  on_date: string;
  days: number | null;
  created_at: number;
}

export interface SubView {
  id: string;
  startDate: string;
  createdAt: number;
  /** Inclusive; null while a freeze is open. */
  endDate: string | null;
  frozenSince: string | null;
  daysLeft: number;
  /** null = unlimited. */
  sessionsLeft: number | null;
  status: SubStatus;
  frozenDaysUsed: number;
  extendedDays: number;
}

/** Days from `at` to the end date, never negative. One formula for open and normal subscriptions. */
const daysLeftAt = (at: string, end: string): number => Math.max(0, daysBetween(at, end));

const byTimeThenId = (a: { created_at: number; id: string }, b: { created_at: number; id: string }): number =>
  a.created_at - b.created_at || a.id.localeCompare(b.id);

export function subscriptionView(sub: SubscriptionRow, events: SubEventRow[], usedSessions: number, today: string): SubView {
  let voided = false;
  let open: string | null = null;
  let closedDays = 0;
  let extendedDays = 0;
  for (const e of [...events].sort(byTimeThenId)) {
    if (e.kind === 'voided') voided = true;
    else if (e.kind === 'extended') extendedDays += e.days ?? 0;
    else if (e.kind === 'frozen') open ??= e.on_date;
    else if (open !== null) {
      // The span is the freeze date up to the day before the unfreeze date.
      closedDays += Math.max(0, daysBetween(open, e.on_date));
      open = null;
    }
  }

  const baseEnd = addDays(sub.start_date, sub.pkg_days - 1 + extendedDays + closedDays);
  const endDate = open === null ? baseEnd : null;
  const daysLeft = daysLeftAt(open ?? today, baseEnd);
  const sessionsLeft = sub.pkg_sessions === null ? null : Math.max(0, sub.pkg_sessions - usedSessions);
  const frozenDaysUsed = closedDays + (open === null ? 0 : daysBetween(open, today));

  let status: SubStatus = 'active';
  if (voided) status = 'voided';
  else if (open !== null) status = 'frozen';
  else if (today < sub.start_date) status = 'not_started';
  else if (endDate !== null && today > endDate) status = 'expired';
  else if (sessionsLeft === 0) status = 'no_sessions';

  return { id: sub.id, startDate: sub.start_date, createdAt: sub.created_at, endDate, frozenSince: open, daysLeft, sessionsLeft, status, frozenDaysUsed, extendedDays };
}

/** The `active` subscription ending first (tie: earliest start, then id), or null. */
export function pickForCheckIn(views: SubView[]): SubView | null {
  const active = views.filter((v) => v.status === 'active');
  active.sort((a, b) => (a.endDate ?? '').localeCompare(b.endDate ?? '') || a.startDate.localeCompare(b.startDate) || a.id.localeCompare(b.id));
  return active[0] ?? null;
}

/** The most recent subscription: latest start, then created, then id. */
export function latest(views: SubView[]): SubView | null {
  const sorted = [...views].sort((a, b) => b.startDate.localeCompare(a.startDate) || b.createdAt - a.createdAt || b.id.localeCompare(a.id));
  return sorted[0] ?? null;
}

export interface DebtInput {
  subscriptions: { id: string; agreed_price: number; voided: boolean }[];
  /** `total` = sum of the sale's line totals. */
  creditSales: { id: string; total: number; voided: boolean }[];
  payments: { kind: 'payment' | 'refund'; amount: number; subscription_id: string | null; sale_id: string | null }[];
}

export interface Debt {
  /** Raw: negative means the customer paid ahead. */
  debt: number;
  debtShown: number;
  credit: number;
}

export function customerDebt(input: DebtInput): Debt {
  const subs = new Set(input.subscriptions.filter((s) => !s.voided).map((s) => s.id));
  const sales = new Set(input.creditSales.filter((s) => !s.voided).map((s) => s.id));
  let debt = 0;
  for (const s of input.subscriptions) if (!s.voided) debt += s.agreed_price;
  for (const s of input.creditSales) if (!s.voided) debt += s.total;
  for (const p of input.payments) {
    const counted = (p.subscription_id !== null && subs.has(p.subscription_id)) || (p.sale_id !== null && sales.has(p.sale_id));
    if (counted) debt += p.kind === 'payment' ? -p.amount : p.amount;
  }
  return { debt, debtShown: Math.max(0, debt), credit: Math.max(0, -debt) };
}
