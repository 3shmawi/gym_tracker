import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { DeskError } from '../../src/desksync/errors';
import { reportRange, SESSIONS_CAP, zoneDayStart } from '../../src/desksync/reports';
import { makeDesk, type Desk } from './deskHelpers';

// The shared definitions: the server's pgTAP file embeds the same JSON (supabase/tests/report_range.test.sql).
const FIXTURE = join(process.cwd(), '..', 'supabase', 'tests', 'fixtures', 'money_cases.json');

interface Money {
  total: number;
  subscriptions: number;
  sales: number;
  collections: number;
  by_method: Record<string, number>;
}
interface November {
  from: string;
  to: string;
  prev_from: string;
  prev_to: string;
  money_in: Money;
  refunds: { total: number; by_method: Record<string, number> };
  money_out: { total: number; stock_purchases: number; by_category: { category: string; amount: number }[] };
  net: number;
  subscriptions: { count: number; new: number; renewals: number; value: number; by_package: { package: string; count: number; value: number }[] };
  products: { name: string; qty: number; revenue: number }[];
  cash_sessions: { staff_name: string; expected: number; counted: number; difference: number; flagged: boolean; business_date: string; note: string | null }[];
  previous: { from: string; to: string; money_in: number; refunds: number; money_out: number; net: number; subscriptions: number };
  days: Record<string, { in: number; refunds: number; out: number; net: number }>;
}
interface March {
  from: string;
  to: string;
  prev_from: string;
  prev_to: string;
  money_in_total: number;
  subscriptions_count: number;
  previous: November['previous'];
}
interface Fixture {
  time_zone: string;
  cash_diff_alert: number;
  customers: string[];
  packages: { id: string; name: string; days: number; sessions: number | null; price: number }[];
  products: { id: string; name: string; price: number }[];
  staff: { id: string; name: string }[];
  subscriptions: { id: string; customer: string; package: string; name: string; days: number; sessions: number | null; start: string; created_at: number; price: number }[];
  subscription_events: { id: string; subscription: string; kind: string; created_at: number }[];
  sales: { id: string; kind: string; void_of: string | null; customer: string | null; on_credit: number; date: string; tx: string }[];
  sale_lines: { id: string; sale: string; product: string; qty: number; unit: number; discount: number }[];
  payments: { id: string; tx: string; kind: string; amount: number; method: string; date: string; subscription: string | null; sale: string | null; refund_of: string | null; customer: string | null; created_at: number }[];
  expenses: { id: string; category: string; amount: number; kind: string; void_of: string | null; date: string }[];
  cash_events: { id: string; session: string; kind: string; staff: string; created_at: number; float: number | null; expected: number | null; counted: number | null; note: string | null }[];
  cases: { november: November; march: March };
}

const fixture = JSON.parse(readFileSync(FIXTURE, 'utf8')) as Fixture;

type P = string | number | null;

/** The fixture's rows in the desk's SQLite (what the server's pgTAP file puts in the mirrors). */
async function load(f: Fixture): Promise<Desk> {
  const desk = await makeDesk();
  const raw = desk.db.raw;
  const run = (sql: string, ...p: P[]): void => {
    raw.prepare(sql).run(...p);
  };
  raw.exec('BEGIN');
  run("INSERT INTO settings (id, created_at, staff_id, tx_id, time_zone, discount_limit_pct, cash_diff_alert, receipt_header, wa_templates, updated_at) VALUES ('gym', 1, 'st1', 'tx-set', ?, 10, ?, '', '{}', 1)", f.time_zone, f.cash_diff_alert);
  for (const s of f.staff) run("INSERT INTO desk_staff (id, created_at, staff_id, tx_id, name, role, permissions, active, updated_at) VALUES (?, 1, 'st1', ?, ?, 'staff', '[]', 1, 1)", s.id, `tx-${s.id}`, s.name);
  for (const k of f.customers) run("INSERT INTO customers (id, created_at, staff_id, tx_id, name, phone, barcode, source, updated_at) VALUES (?, 1, 'st1', ?, ?, '01012345678', ?, 'desk', 1)", k, `tx-c-${k}`, `Zainab ${k}`, `bc-${k}`);
  for (const p of f.packages) run('INSERT INTO packages (id, created_at, staff_id, tx_id, name, days, sessions, list_price, "private", active, updated_at) VALUES (?, 1, \'st1\', ?, ?, ?, ?, ?, 0, 1, 1)', p.id, `tx-${p.id}`, p.name, p.days, p.sessions, p.price);
  for (const p of f.products) run("INSERT INTO products (id, created_at, staff_id, tx_id, name, price, active, updated_at) VALUES (?, 1, 'st1', ?, ?, ?, 1, 1)", p.id, `tx-${p.id}`, p.name, p.price);
  for (const s of f.subscriptions) {
    run(
      "INSERT INTO subscriptions (id, created_at, staff_id, tx_id, customer_id, package_id, pkg_name, pkg_days, pkg_sessions, start_date, list_price, discount, agreed_price, source) VALUES (?, ?, 'st1', ?, ?, ?, ?, ?, ?, ?, ?, 0, ?, 'desk')",
      s.id, s.created_at, `tx-${s.id}`, s.customer, s.package, s.name, s.days, s.sessions, s.start, s.price, s.price,
    );
  }
  for (const e of f.subscription_events) run("INSERT INTO subscription_events (id, created_at, staff_id, tx_id, subscription_id, kind, on_date) VALUES (?, ?, 'st1', ?, ?, ?, '2026-11-10')", e.id, e.created_at, `tx-${e.id}`, e.subscription, e.kind);
  for (const s of f.sales) run("INSERT INTO sales (id, created_at, staff_id, tx_id, customer_id, kind, void_of, on_credit, business_date) VALUES (?, 1, 'st1', ?, ?, ?, ?, ?, ?)", s.id, s.tx, s.customer, s.kind, s.void_of, s.on_credit, s.date);
  for (const l of f.sale_lines) run("INSERT INTO sale_lines (id, created_at, staff_id, tx_id, sale_id, product_id, qty, unit_price, discount, agreed_price) VALUES (?, 1, 'st1', ?, ?, ?, ?, ?, ?, ?)", l.id, `tx-${l.sale}`, l.sale, l.product, l.qty, l.unit, l.discount, l.unit * l.qty - l.discount);
  for (const p of f.payments) {
    run(
      "INSERT INTO payments (id, created_at, staff_id, tx_id, customer_id, kind, amount, method, subscription_id, sale_id, refund_of, business_date, source) VALUES (?, ?, 'st1', ?, ?, ?, ?, ?, ?, ?, ?, ?, 'desk')",
      p.id, p.created_at, p.tx, p.customer, p.kind, p.amount, p.method, p.subscription, p.sale, p.refund_of, p.date,
    );
  }
  for (const e of f.expenses) run("INSERT INTO expenses (id, created_at, staff_id, tx_id, category, amount, kind, void_of, paid_from_drawer, business_date) VALUES (?, 1, 'st1', ?, ?, ?, ?, ?, 0, ?)", e.id, `tx-${e.id}`, e.category, e.amount, e.kind, e.void_of, e.date);
  for (const e of f.cash_events) {
    run('INSERT INTO cash_session_events (id, created_at, staff_id, tx_id, session_id, kind, "float", counted, expected, note) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)', e.id, e.created_at, e.staff, `tx-${e.id}`, e.session, e.kind, e.float, e.counted, e.expected, e.note);
  }
  raw.exec('COMMIT');
  return desk;
}

/** A desk with only the settings row (zone Cairo, alert 500). */
async function bare(): Promise<Desk> {
  return load({ ...fixture, customers: [], packages: [], products: [], staff: [], subscriptions: [], subscription_events: [], sales: [], sale_lines: [], payments: [], expenses: [], cash_events: [] });
}

const codeOf = async (p: Promise<unknown>): Promise<string> => {
  try {
    await p;
    return 'none';
  } catch (error: unknown) {
    return error instanceof DeskError ? `${error.code}:${error.field ?? ''}` : 'other';
  }
};

describe('the shared November case (owner)', () => {
  const c = fixture.cases.november;

  it('gives every number of the server', async () => {
    const desk = await load(fixture);
    const r = await reportRange(desk.ctx, c.from, c.to, { from: c.prev_from, to: c.prev_to }, true);
    expect(r.asOf).toBeNull();
    expect(r.from).toBe(c.from);
    expect(r.to).toBe(c.to);
    expect(r.timeZone).toBe('Africa/Cairo');
    expect(r.moneyIn).toEqual({ total: c.money_in.total, subscriptions: c.money_in.subscriptions, sales: c.money_in.sales, collections: c.money_in.collections, byMethod: c.money_in.by_method });
    expect(r.refunds).toEqual({ total: c.refunds.total, byMethod: c.refunds.by_method });
    expect(r.moneyOut).toEqual({ total: c.money_out.total, stockPurchases: c.money_out.stock_purchases, byCategory: c.money_out.by_category });
    expect(r.net).toBe(c.net);
    expect(r.subscriptions).toEqual({ count: c.subscriptions.count, new: c.subscriptions.new, renewals: c.subscriptions.renewals, value: c.subscriptions.value, byPackage: c.subscriptions.by_package });
    expect(r.products).toEqual(c.products);
    expect(r.cashSessionsTruncated).toBe(false);
    expect(r.previous).toEqual({ from: c.previous.from, to: c.previous.to, moneyIn: c.previous.money_in, refunds: c.previous.refunds, moneyOut: c.previous.money_out, net: c.previous.net, subscriptions: c.previous.subscriptions });
  });

  it('lists the closed cash sessions, newest closing first, with notes, flags and business dates', async () => {
    const desk = await load(fixture);
    const r = await reportRange(desk.ctx, c.from, c.to, null, true);
    expect(r.cashSessions.map((s) => ({ staff_name: s.staffName, expected: s.expected, counted: s.counted, difference: s.difference, flagged: s.flagged, business_date: s.businessDate, note: s.note }))).toEqual(c.cash_sessions);
  });

  it('has one row per day with zeros for gap days, and the fixture samples match', async () => {
    const desk = await load(fixture);
    const r = await reportRange(desk.ctx, c.from, c.to, null, true);
    expect(r.days).toHaveLength(30);
    expect(r.days[0]?.date).toBe('2026-11-01');
    expect(r.days[29]?.date).toBe('2026-11-30');
    for (const [date, want] of Object.entries(c.days)) expect(r.days.find((d) => d.date === date)).toEqual({ date, ...want });
    expect(r.days.reduce((a, d) => a + d.in, 0)).toBe(c.money_in.total);
    expect(r.days.reduce((a, d) => a + d.refunds, 0)).toBe(c.refunds.total);
    expect(r.days.reduce((a, d) => a + d.out, 0)).toBe(c.money_out.total);
    expect(r.days.reduce((a, d) => a + d.net, 0)).toBe(c.net);
  });

  it('without a given previous period, it is the same number of days right before', async () => {
    const desk = await load(fixture);
    const r = await reportRange(desk.ctx, c.from, c.to, null, true);
    // 30 days before 2026-11-01 is 2026-10-02..2026-10-31, not October: the server's rule is the same days right before.
    expect(r.previous?.from).toBe('2026-10-02');
    expect(r.previous?.to).toBe('2026-10-31');
  });

  it('reads the alert setting now: a larger alert flags nothing', async () => {
    const desk = await load({ ...fixture, cash_diff_alert: 5000 });
    const r = await reportRange(desk.ctx, c.from, c.to, null, true);
    expect(r.cashSessions.every((s) => !s.flagged)).toBe(true);
  });
});

describe('the shared March case', () => {
  const c = fixture.cases.march;
  it('counts a payment with no subscription or sale as money in, and the previous period', async () => {
    const desk = await load(fixture);
    const r = await reportRange(desk.ctx, c.from, c.to, { from: c.prev_from, to: c.prev_to }, true);
    expect(r.moneyIn.total).toBe(c.money_in_total);
    expect(r.subscriptions.count).toBe(c.subscriptions_count);
    expect(r.previous).toEqual({ from: c.previous.from, to: c.previous.to, moneyIn: c.previous.money_in, refunds: c.previous.refunds, moneyOut: c.previous.money_out, net: c.previous.net, subscriptions: c.previous.subscriptions });
  });
});

describe('the captain shape', () => {
  const c = fixture.cases.november;
  it('has no categories and no notes, and the same numbers', async () => {
    const desk = await load(fixture);
    const owner = await reportRange(desk.ctx, c.from, c.to, null, true);
    const captain = await reportRange(desk.ctx, c.from, c.to, null);
    expect(captain.moneyOut.byCategory).toBeNull();
    expect(captain.cashSessions.length).toBeGreaterThan(0);
    for (const s of captain.cashSessions) expect(s.note).toBeUndefined();
    expect(owner.cashSessions.some((s) => s.note !== null && s.note !== undefined)).toBe(true);
    expect({ ...captain, moneyOut: { ...captain.moneyOut, byCategory: null }, cashSessions: [] }).toEqual({ ...owner, moneyOut: { ...owner.moneyOut, byCategory: null }, cashSessions: [] });
  });
});

describe('the range rules', () => {
  it('refuses a bad range with an invalid DeskError', async () => {
    const desk = await load(fixture);
    const ask = (from: string, to: string, prev: { from: string; to: string } | null = null) => codeOf(reportRange(desk.ctx, from, to, prev, true));
    expect(await ask('2026-11-30', '2026-11-01')).toBe('invalid:range');
    expect(await ask('2025-12-08', '2026-12-09')).toBe('invalid:range'); // 367 days
    expect(await ask('2019-12-31', '2020-01-02')).toBe('invalid:range');
    expect(await ask('2026-12-01', '2026-12-11')).toBe('invalid:range'); // after tomorrow
    expect(await ask('2026-02-30', '2026-03-02')).toBe('invalid:range');
    expect(await ask('last week', '2026-03-02')).toBe('invalid:range');
    expect(await ask('2026-11-01', '2026-11-30', { from: '2026-10-15', to: '2026-11-01' })).toBe('invalid:range'); // overlaps
    expect(await ask('2026-11-01', '2026-11-30', { from: '2026-12-01', to: '2026-12-05' })).toBe('invalid:range'); // after
    expect(await ask('2026-11-01', '2026-11-30', { from: '2026-10-31', to: '2026-10-01' })).toBe('invalid:range');
    expect(await ask('2026-11-01', '2026-11-30', { from: '2019-12-01', to: '2019-12-31' })).toBe('invalid:range');
  });

  it('accepts 366 days, tomorrow, and the first valid day', async () => {
    const desk = await bare();
    const year = await reportRange(desk.ctx, '2025-12-09', '2026-12-09', null);
    expect(year.days).toHaveLength(366);
    expect((await reportRange(desk.ctx, '2026-12-10', '2026-12-10', null)).days).toHaveLength(1);
    expect((await reportRange(desk.ctx, '2020-01-01', '2020-01-10', null)).previous).toBeNull();
  });

  it('works the previous range out as the server does', async () => {
    const desk = await bare();
    const a = await reportRange(desk.ctx, '2026-12-01', '2026-12-07', null);
    expect(a.previous).toMatchObject({ from: '2026-11-24', to: '2026-11-30' });
    const b = await reportRange(desk.ctx, '2020-01-05', '2020-01-20', null);
    expect(b.previous).toMatchObject({ from: '2020-01-01', to: '2020-01-04' });
    const given = await reportRange(desk.ctx, '2026-12-01', '2026-12-07', { from: '2026-11-01', to: '2026-11-30' });
    expect(given.previous).toMatchObject({ from: '2026-11-01', to: '2026-11-30' });
  });

  it('an empty range is zeros for every day, nothing in the lists', async () => {
    const desk = await bare();
    const r = await reportRange(desk.ctx, '2026-12-01', '2026-12-07', null, true);
    expect(r.days).toEqual(Array.from({ length: 7 }, (_, i) => ({ date: `2026-12-0${String(i + 1)}`, in: 0, refunds: 0, out: 0, net: 0 })));
    expect(r.moneyIn).toEqual({ total: 0, subscriptions: 0, sales: 0, collections: 0, byMethod: { cash: 0, card: 0, wallet: 0, transfer: 0 } });
    expect(r.refunds.total).toBe(0);
    expect(r.moneyOut).toEqual({ total: 0, stockPurchases: 0, byCategory: [] });
    expect(r.net).toBe(0);
    expect(r.subscriptions).toEqual({ count: 0, new: 0, renewals: 0, value: 0, byPackage: [] });
    expect(r.products).toEqual([]);
    expect(r.cashSessions).toEqual([]);
    expect(r.cashSessionsTruncated).toBe(false);
    expect(r.previous).toEqual({ from: '2026-11-24', to: '2026-11-30', moneyIn: 0, refunds: 0, moneyOut: 0, net: 0, subscriptions: 0 });
  });

  it('falls back to Cairo when the stored zone is unknown', async () => {
    const desk = await load({ ...fixture, time_zone: 'Mars/Olympus' });
    expect((await reportRange(desk.ctx, '2026-11-01', '2026-11-30', null)).timeZone).toBe('Africa/Cairo');
  });
});

describe('the gym clock edge (Cairo, UTC+2 in winter)', () => {
  it('23:30 belongs to the day before and 00:30 to the day after', async () => {
    const desk = await bare();
    const raw = desk.db.raw;
    raw.exec("INSERT INTO customers (id, created_at, tx_id, name, barcode, source, updated_at) VALUES ('c1', 1, 'tx-c', 'A', 'bc1', 'desk', 1)");
    raw.exec("INSERT INTO packages (id, created_at, tx_id, name, days, list_price, \"private\", active, updated_at) VALUES ('pk', 1, 'tx-pk', 'Monthly', 30, 100, 0, 1, 1)");
    const sub = (id: string, ms: number): void => {
      raw.exec(`INSERT INTO subscriptions (id, created_at, tx_id, customer_id, package_id, pkg_name, pkg_days, start_date, list_price, discount, agreed_price, source) VALUES ('${id}', ${String(ms)}, 'tx-${id}', 'c1', 'pk', 'Monthly', 30, '2026-11-30', 100, 0, 100, 'desk')`);
    };
    sub('late', Date.UTC(2026, 10, 30, 21, 30)); // 23:30 on 30 Nov in Cairo
    sub('early', Date.UTC(2026, 10, 30, 22, 30)); // 00:30 on 1 Dec in Cairo
    const open = (id: string, ms: number): void => {
      raw.exec(`INSERT INTO cash_session_events (id, created_at, tx_id, session_id, kind, "float") VALUES ('${id}', ${String(ms)}, 'tx-${id}', '${id}', 'opened', 0)`);
      raw.exec(`INSERT INTO cash_session_events (id, created_at, tx_id, session_id, kind, counted, expected) VALUES ('${id}x', ${String(ms + 1000)}, 'tx-${id}x', '${id}', 'closed', 0, 0)`);
    };
    open('s1', Date.UTC(2026, 10, 30, 21, 30));
    open('s2', Date.UTC(2026, 10, 30, 22, 30));
    const nov = await reportRange(desk.ctx, '2026-11-30', '2026-11-30', null, true);
    expect(nov.subscriptions.count).toBe(1);
    expect(nov.cashSessions.map((s) => s.businessDate)).toEqual(['2026-11-30']);
    const dec = await reportRange(desk.ctx, '2026-12-01', '2026-12-01', null, true);
    expect(dec.subscriptions.count).toBe(1);
    // The second subscription is the customer's later one: a renewal of the first.
    expect(dec.subscriptions.renewals).toBe(1);
    expect(dec.cashSessions.map((s) => s.businessDate)).toEqual(['2026-12-01']);
    // The previous of 1 Dec is 30 Nov: its subscription count uses the same bounds.
    expect(dec.previous?.subscriptions).toBe(1);
  });

  it('works the start of a local day out, also across a clock change', () => {
    expect(zoneDayStart('2026-11-01', 'Africa/Cairo')).toBe(Date.UTC(2026, 9, 31, 22));
    expect(zoneDayStart('2026-11-01', 'Asia/Riyadh')).toBe(Date.UTC(2026, 9, 31, 21));
    expect(zoneDayStart('2026-03-08', 'America/New_York')).toBe(Date.UTC(2026, 2, 8, 5));
    expect(zoneDayStart('2026-03-09', 'America/New_York')).toBe(Date.UTC(2026, 2, 9, 4));
  });
});

describe('the cash sessions list', () => {
  it('stops at 200 and says it was cut', async () => {
    const desk = await bare();
    const raw = desk.db.raw;
    raw.exec('BEGIN');
    const base = Date.UTC(2026, 10, 10, 10);
    for (let i = 0; i < SESSIONS_CAP + 1; i += 1) {
      raw.exec(`INSERT INTO cash_session_events (id, created_at, tx_id, session_id, kind, "float") VALUES ('o${String(i)}', ${String(base + i * 1000)}, 'to${String(i)}', 'o${String(i)}', 'opened', 0)`);
      raw.exec(`INSERT INTO cash_session_events (id, created_at, tx_id, session_id, kind, counted, expected) VALUES ('c${String(i)}', ${String(base + i * 1000 + 500)}, 'tc${String(i)}', 'o${String(i)}', 'closed', 0, 0)`);
    }
    raw.exec('COMMIT');
    const r = await reportRange(desk.ctx, '2026-11-01', '2026-11-30', null, true);
    expect(r.cashSessions).toHaveLength(SESSIONS_CAP);
    expect(r.cashSessionsTruncated).toBe(true);
    // newest closing first
    expect(r.cashSessions[0]?.closedAt.getTime()).toBe(base + SESSIONS_CAP * 1000 + 500);
  });
});

describe('the expense categories', () => {
  it('group by lower-case trimmed name, show the commonest spelling, and add the rest as other', async () => {
    const desk = await bare();
    const raw = desk.db.raw;
    raw.exec('BEGIN');
    for (let i = 0; i < 14; i += 1) raw.exec(`INSERT INTO expenses (id, created_at, tx_id, category, amount, kind, paid_from_drawer, business_date) VALUES ('e${String(i)}', 1, 'te${String(i)}', 'cat${String(i).padStart(2, '0')}', ${String(1000 - i)}, 'expense', 0, '2026-11-05')`);
    raw.exec("INSERT INTO expenses (id, created_at, tx_id, category, amount, kind, paid_from_drawer, business_date) VALUES ('x1', 1, 'tx1', 'Gas', 2000, 'expense', 0, '2026-11-05'), ('x2', 1, 'tx2', 'gas ', 2000, 'expense', 0, '2026-11-05'), ('x3', 1, 'tx3', 'gas', 2000, 'expense', 0, '2026-11-05')");
    raw.exec('COMMIT');
    const r = await reportRange(desk.ctx, '2026-11-01', '2026-11-30', null, true);
    const list = r.moneyOut.byCategory ?? [];
    expect(list).toHaveLength(13);
    expect(list[0]).toEqual({ category: 'gas', amount: 6000 });
    expect(list[1]).toEqual({ category: 'cat00', amount: 1000 });
    expect(list[12]).toEqual({ category: 'other', amount: 989 + 988 + 987 });
    expect(list.reduce((a, c) => a + c.amount, 0)).toBe(r.moneyOut.total);
  });
});
