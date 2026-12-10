import { describe, expect, it } from 'vitest';
import { customerDebt, latest, pickForCheckIn, subscriptionView, type SubEventRow, type SubscriptionRow, type SubView } from '../../src/desksync/derive';

const sub = (extra: Partial<SubscriptionRow> = {}): SubscriptionRow => ({
  id: 's1',
  customer_id: 'c1',
  pkg_name: 'Monthly',
  pkg_days: 30,
  pkg_sessions: null,
  start_date: '2026-12-01',
  list_price: 50_000,
  discount: 0,
  agreed_price: 50_000,
  created_at: 1,
  ...extra,
});

let n = 0;
const ev = (kind: SubEventRow['kind'], on_date: string, days: number | null = null): SubEventRow => {
  n += 1;
  return { id: `e${String(n).padStart(3, '0')}`, subscription_id: 's1', kind, on_date, days, created_at: n };
};

interface Case {
  name: string;
  sub?: Partial<SubscriptionRow>;
  events?: SubEventRow[];
  used?: number;
  today: string;
  want: Partial<ReturnType<typeof subscriptionView>>;
}

const cases: Case[] = [
  { name: 'plain: ends 30 Dec, 21 days left on 9 Dec', today: '2026-12-09', want: { endDate: '2026-12-30', daysLeft: 21, status: 'active', sessionsLeft: null } },
  { name: 'board example: ends 27 Dec, 18 days left', sub: { start_date: '2026-11-28' }, today: '2026-12-09', want: { endDate: '2026-12-27', daysLeft: 18, status: 'active' } },
  { name: 'extended', events: [ev('extended', '2026-12-05', 7)], today: '2026-12-09', want: { endDate: '2027-01-06', extendedDays: 7, daysLeft: 28 } },
  { name: 'closed freeze 10..14 = 5 days', events: [ev('frozen', '2026-12-10'), ev('unfrozen', '2026-12-15')], today: '2026-12-20', want: { endDate: '2027-01-04', frozenDaysUsed: 5, frozenSince: null, status: 'active' } },
  { name: 'freeze and unfreeze the same day = 0', events: [ev('frozen', '2026-12-10'), ev('unfrozen', '2026-12-10')], today: '2026-12-10', want: { endDate: '2026-12-30', frozenDaysUsed: 0 } },
  { name: 'open freeze: no end date, days left at the freeze date', events: [ev('frozen', '2026-12-10')], today: '2026-12-14', want: { endDate: null, frozenSince: '2026-12-10', status: 'frozen', daysLeft: 20, frozenDaysUsed: 4 } },
  { name: 'two freezes', events: [ev('frozen', '2026-12-05'), ev('unfrozen', '2026-12-08'), ev('frozen', '2026-12-10'), ev('unfrozen', '2026-12-12')], today: '2026-12-13', want: { endDate: '2027-01-04', frozenDaysUsed: 5 } },
  { name: 'closed freeze then an open one', events: [ev('frozen', '2026-12-05'), ev('unfrozen', '2026-12-08'), ev('frozen', '2026-12-10')], today: '2026-12-12', want: { endDate: null, frozenDaysUsed: 5, status: 'frozen' } },
  { name: 'unfreeze without a freeze is ignored', events: [ev('unfrozen', '2026-12-05')], today: '2026-12-09', want: { endDate: '2026-12-30', frozenDaysUsed: 0, status: 'active' } },
  { name: 'a second freeze while open is ignored', events: [ev('frozen', '2026-12-05'), ev('frozen', '2026-12-07'), ev('unfrozen', '2026-12-09')], today: '2026-12-09', want: { frozenDaysUsed: 4, endDate: '2027-01-03' } },
  { name: 'unlimited sessions never run out', sub: { pkg_sessions: null }, used: 500, today: '2026-12-09', want: { sessionsLeft: null, status: 'active' } },
  { name: 'sessions left', sub: { pkg_sessions: 12 }, used: 5, today: '2026-12-09', want: { sessionsLeft: 7, status: 'active' } },
  { name: 'sessions used up', sub: { pkg_sessions: 12 }, used: 12, today: '2026-12-09', want: { sessionsLeft: 0, status: 'no_sessions' } },
  { name: 'more used than sold never goes negative', sub: { pkg_sessions: 2 }, used: 5, today: '2026-12-09', want: { sessionsLeft: 0, status: 'no_sessions' } },
  { name: 'not started', sub: { start_date: '2026-12-20' }, today: '2026-12-09', want: { status: 'not_started', endDate: '2027-01-18' } },
  { name: 'the end date itself is still active', today: '2026-12-30', want: { status: 'active', daysLeft: 0 } },
  { name: 'the day after the end date is expired', today: '2026-12-31', want: { status: 'expired', daysLeft: 0 } },
  { name: 'expired wins over no_sessions', sub: { pkg_sessions: 1 }, used: 1, today: '2027-02-01', want: { status: 'expired' } },
  { name: 'voided wins over everything and still has dates', events: [ev('frozen', '2026-12-05'), ev('voided', '2026-12-06')], today: '2026-12-09', want: { status: 'voided', frozenSince: '2026-12-05', endDate: null } },
  { name: 'voided and expired', events: [ev('voided', '2026-12-06')], today: '2027-03-01', want: { status: 'voided', endDate: '2026-12-30' } },
];

describe('subscriptionView', () => {
  it.each(cases)('$name', (c) => {
    const view = subscriptionView(sub(c.sub), c.events ?? [], c.used ?? 0, c.today);
    expect(view).toMatchObject(c.want);
  });

  it('orders events by time then id, whatever order they arrive in', () => {
    const events = [ev('unfrozen', '2026-12-15'), ev('frozen', '2026-12-10')];
    // Same created_at: the id decides, so the freeze must carry the smaller id.
    const a = { ...events[1], created_at: 5, id: 'a' } as SubEventRow;
    const b = { ...events[0], created_at: 5, id: 'b' } as SubEventRow;
    expect(subscriptionView(sub(), [b, a], 0, '2026-12-20').frozenDaysUsed).toBe(5);
  });
});

const view = (id: string, extra: Partial<SubView>): SubView => ({
  id,
  startDate: '2026-12-01',
  createdAt: 1,
  endDate: '2026-12-30',
  frozenSince: null,
  daysLeft: 10,
  sessionsLeft: null,
  status: 'active',
  frozenDaysUsed: 0,
  extendedDays: 0,
  ...extra,
});

describe('pickForCheckIn and latest', () => {
  it('picks the active one ending first, then earliest start, then id', () => {
    expect(pickForCheckIn([view('b', { endDate: '2026-12-30' }), view('a', { endDate: '2026-12-20' })])?.id).toBe('a');
    expect(pickForCheckIn([view('b', {}), view('a', { startDate: '2026-12-02' })])?.id).toBe('b');
    expect(pickForCheckIn([view('b', {}), view('a', {})])?.id).toBe('a');
  });
  it('ignores everything but active, and null when none', () => {
    expect(pickForCheckIn([view('a', { status: 'frozen' }), view('b', { status: 'expired' })])).toBeNull();
    expect(pickForCheckIn([])).toBeNull();
  });
  it('latest by start, created, id', () => {
    expect(latest([view('a', {}), view('b', { startDate: '2026-12-05' })])?.id).toBe('b');
    expect(latest([view('a', {}), view('b', { createdAt: 2 })])?.id).toBe('b');
    expect(latest([])).toBeNull();
  });
});

describe('customerDebt', () => {
  const s = (id: string, agreed_price: number, voided = false) => ({ id, agreed_price, voided });
  const pay = (amount: number, subscription_id: string | null, sale_id: string | null = null, kind: 'payment' | 'refund' = 'payment') => ({ kind, amount, subscription_id, sale_id });

  it('agreed minus paid', () => {
    expect(customerDebt({ subscriptions: [s('s1', 50_000)], creditSales: [], payments: [pay(20_000, 's1')] })).toEqual({ debt: 30_000, debtShown: 30_000, credit: 0 });
  });
  it('a voided subscription drops out with its payments', () => {
    expect(customerDebt({ subscriptions: [s('s1', 50_000, true), s('s2', 10_000)], creditSales: [], payments: [pay(20_000, 's1')] }).debt).toBe(10_000);
  });
  it('a refund adds it back', () => {
    expect(customerDebt({ subscriptions: [s('s1', 50_000)], creditSales: [], payments: [pay(50_000, 's1'), pay(20_000, 's1', null, 'refund')] }).debt).toBe(20_000);
  });
  it('credit sales count, cash sale payments do not', () => {
    const out = customerDebt({
      subscriptions: [],
      creditSales: [{ id: 'k1', total: 8_000, voided: false }, { id: 'k2', total: 3_000, voided: true }],
      payments: [pay(2_000, null, 'k1'), pay(9_999, null, 'cash-sale')],
    });
    expect(out.debt).toBe(6_000);
  });
  it('paid ahead shows as credit, never negative debt', () => {
    expect(customerDebt({ subscriptions: [s('s1', 10_000)], creditSales: [], payments: [pay(10_000, 's1'), pay(5_000, 's1')] })).toEqual({ debt: -5_000, debtShown: 0, credit: 5_000 });
  });
});
