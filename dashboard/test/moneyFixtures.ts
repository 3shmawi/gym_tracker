import { toReportRange, type ReportRange } from '../src/desk-owner/api';

// A report_range reply (migration 0038) as the server sends it, for the Money tests.
export const AT = '2026-11-30T10:00:00.123456+00:00';

export const rawRange = (over: Record<string, unknown> = {}, owner = true): Record<string, unknown> => ({
  as_of: AT,
  from: '2026-11-01',
  to: '2026-11-30',
  time_zone: 'Africa/Cairo',
  money_in: { total: 105_700, subscriptions: 75_000, sales: 17_000, collections: 13_700, by_method: { cash: 87_000, card: 15_000, wallet: 1_000, transfer: 2_700 } },
  refunds: { total: 10_000, by_method: { cash: 10_000, card: 0, wallet: 0, transfer: 0 } },
  money_out: {
    total: 196_500,
    stock_purchases: 40_000,
    ...(owner ? { by_category: [{ category: 'Rent', amount: 125_000 }, { category: 'stock_purchase', amount: 40_000 }, { category: 'salary Ahmed', amount: 30_000 }, { category: '=HYPERLINK("http://x")', amount: 1_500 }] } : {}),
  },
  net: -100_800,
  days: Array.from({ length: 30 }, (_, i) => ({
    date: `2026-11-${String(i + 1).padStart(2, '0')}`,
    in: i === 2 ? 30_000 : i === 6 ? 10_000 : 0,
    refunds: i === 6 ? 10_000 : 0,
    out: i === 1 ? 100_000 : 0,
    net: i === 2 ? 30_000 : i === 1 ? -100_000 : 0,
  })),
  subscriptions: { count: 5, new: 4, renewals: 1, value: 145_000, by_package: [{ package: 'Monthly', count: 4, value: 120_000 }, { package: 'Ten sessions', count: 1, value: 25_000 }] },
  products: [{ name: 'Protein bar', qty: 1, revenue: 6_000 }, { name: 'Water', qty: 5, revenue: 5_000 }],
  cash_sessions: [
    { opened_at: '2026-11-20T07:00:00+00:00', closed_at: '2026-11-23T08:00:00+00:00', business_date: '2026-11-20', staff_name: 'Sara', expected: 10_000, counted: 12_000, difference: 2_000, flagged: true, ...(owner ? { note: 'forgot to close' } : {}) },
    { opened_at: '2026-11-05T06:00:00+00:00', closed_at: '2026-11-05T18:00:00+00:00', business_date: '2026-11-05', staff_name: 'Mona', expected: 50_000, counted: 49_800, difference: -200, flagged: false, ...(owner ? { note: null } : {}) },
  ],
  cash_sessions_truncated: false,
  previous: { from: '2026-10-01', to: '2026-10-31', money_in: 65_700, refunds: 1_000, money_out: 100_000, net: -35_300, subscriptions: 2 },
  ...over,
});

export const range = (over: Record<string, unknown> = {}, owner = true): ReportRange => toReportRange(rawRange(over, owner));

export const emptyRange = (): ReportRange =>
  range({
    money_in: { total: 0, subscriptions: 0, sales: 0, collections: 0, by_method: { cash: 0, card: 0, wallet: 0, transfer: 0 } },
    refunds: { total: 0, by_method: { cash: 0, card: 0, wallet: 0, transfer: 0 } },
    money_out: { total: 0, stock_purchases: 0, by_category: [] },
    net: 0,
    days: [{ date: '2026-11-01', in: 0, refunds: 0, out: 0, net: 0 }],
    subscriptions: { count: 0, new: 0, renewals: 0, value: 0, by_package: [] },
    products: [],
    cash_sessions: [],
    previous: null,
  });
