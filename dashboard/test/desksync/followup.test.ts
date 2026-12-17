import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { debtOf, loadCustomerData, viewsOf } from '../../src/desksync/queries';
import { followupLists, markFor, type FollowupCustomer, type FollowupMark } from '../../src/desksync/followup';
import { makeDesk } from './deskHelpers';

// The shared definitions: the same JSON files are read by the server tests.
const FIXTURES = join(process.cwd(), '..', 'supabase', 'tests', 'fixtures');
const read = (name: string): { today: string; cases: Case[] } => JSON.parse(readFileSync(join(FIXTURES, name), 'utf8')) as { today: string; cases: Case[] };

interface Cust { id: string; name: string; archived: boolean; anonymized: boolean }
interface Sub { id: string; customer_id: string; start_date: string; pkg_days: number; pkg_sessions: number | null; agreed_price: number; events?: { kind: string; on_date: string; days?: number }[] }
interface CheckIn { id: string; customer_id: string; subscription_id: string | null; business_date: string; result: string; voided: boolean }
interface Sale { id: string; customer_id: string | null; kind: string; void_of: string | null; on_credit: number; total: number }
interface Pay { id: string; customer_id: string | null; kind: string; amount: number; subscription_id: string | null; sale_id: string | null; refund_of: string | null }
interface Case { name: string; why: string; customers: Cust[]; subscriptions: Sub[]; check_ins?: CheckIn[]; sales?: Sale[]; payments?: Pay[]; expect: Record<string, unknown> }

async function load(c: Case) {
  const desk = await makeDesk();
  const raw = desk.db.raw;
  let n = 1000;
  raw.exec("INSERT INTO products (id, created_at, tx_id, name, price, active, updated_at) VALUES ('prod', 1, 'tx', 'P', 1, 1, 1)");
  raw.exec("INSERT INTO packages (id, created_at, tx_id, name, days, list_price, \"private\", active, updated_at) VALUES ('pkg', 1, 'tx', 'Pkg', 30, 1, 0, 1, 1)");
  const run = (sql: string, ...p: (string | number | null)[]): void => {
    raw.prepare(sql).run(...p);
  };
  for (const cu of c.customers) {
    run('INSERT INTO customers (id, created_at, tx_id, name, phone, barcode, source, archived_at, anonymized_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)', cu.id, ++n, `tx${n}`, cu.name, '01012345678', `B-${cu.id}`, 'desk', cu.archived ? 5 : null, cu.anonymized ? 5 : null, 1);
  }
  for (const s of c.subscriptions) {
    run('INSERT INTO subscriptions (id, created_at, tx_id, customer_id, package_id, pkg_name, pkg_days, pkg_sessions, start_date, list_price, discount, agreed_price, source) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 0, ?, ?)', s.id, ++n, `tx${n}`, s.customer_id, 'pkg', 'Pkg', s.pkg_days, s.pkg_sessions, s.start_date, s.agreed_price, s.agreed_price, 'desk');
    for (const [i, e] of (s.events ?? []).entries()) {
      run('INSERT INTO subscription_events (id, created_at, tx_id, subscription_id, kind, on_date, days) VALUES (?, ?, ?, ?, ?, ?, ?)', `${s.id}-e${i}`, ++n, `tx${n}`, s.id, e.kind, e.on_date, e.days ?? null);
    }
  }
  for (const k of c.check_ins ?? []) {
    run('INSERT INTO check_ins (id, created_at, tx_id, customer_id, subscription_id, at, result, business_date) VALUES (?, ?, ?, ?, ?, ?, ?, ?)', k.id, ++n, `tx${n}`, k.customer_id, k.subscription_id, n, k.result, k.business_date);
    if (k.voided) run('INSERT INTO check_in_voids (id, created_at, tx_id, check_in_id, reason) VALUES (?, ?, ?, ?, ?)', `${k.id}-v`, ++n, `tx${n}`, k.id, 'x');
  }
  for (const s of c.sales ?? []) {
    run('INSERT INTO sales (id, created_at, tx_id, customer_id, kind, void_of, on_credit, business_date) VALUES (?, ?, ?, ?, ?, ?, ?, ?)', s.id, ++n, `tx${n}`, s.customer_id, s.kind, s.void_of, s.on_credit, '2026-12-01');
    if (s.kind === 'sale') run('INSERT INTO sale_lines (id, created_at, tx_id, sale_id, product_id, qty, unit_price, discount, agreed_price) VALUES (?, ?, ?, ?, ?, 1, ?, 0, ?)', `${s.id}-l`, ++n, `tx${n}`, s.id, 'prod', s.total, s.total);
  }
  for (const p of c.payments ?? []) {
    run("INSERT INTO payments (id, created_at, tx_id, customer_id, kind, amount, method, subscription_id, sale_id, refund_of, business_date, source) VALUES (?, ?, ?, ?, ?, ?, 'cash', ?, ?, ?, '2026-12-02', 'desk')", p.id, ++n, `tx${n}`, p.customer_id, p.kind, p.amount, p.subscription_id, p.sale_id, p.refund_of);
  }
  const data = await loadCustomerData(desk.store);
  const customers: FollowupCustomer[] = c.customers.map((cu) => ({ id: cu.id, name: cu.name, phone: '01012345678', barcode: `B-${cu.id}`, photoId: null, archivedAt: cu.archived ? 5 : null, anonymizedAt: cu.anonymized ? 5 : null }));
  return { data, customers };
}

describe('follow-up lists on the shared cases', () => {
  const file = read('followup_cases.json');
  for (const c of file.cases) {
    it(`${c.name}: ${c.why}`, async () => {
      const { data, customers } = await load(c);
      const r = followupLists(customers, data, [], file.today);
      const expect_ = c.expect as { expiring: string[]; expired: { customer_id: string; ended: string }[]; inactive?: { customer_id: string; days: number }[] };
      expect(r.lists.expiring.map((x) => x.customerId).sort()).toEqual([...expect_.expiring].sort());
      expect(r.lists.expired.map((x) => ({ customer_id: x.customerId, ended: x.endDate })).sort((a, b) => a.customer_id.localeCompare(b.customer_id))).toEqual([...expect_.expired].sort((a, b) => a.customer_id.localeCompare(b.customer_id)));
      // The `inactive` list is checked for the cases that expect it (the others were written before it existed).
      if (expect_.inactive !== undefined) {
        expect(r.lists.inactive.map((x) => ({ customer_id: x.customerId, days: x.days }))).toEqual(expect_.inactive);
        expect(r.counts.inactive).toBe(expect_.inactive.length);
      }
      // Nobody is in the ending list and the inactive list at once.
      const ending = new Set(r.lists.expiring.map((x) => x.customerId));
      expect(r.lists.inactive.filter((x) => ending.has(x.customerId))).toEqual([]);
    });
  }
});

describe('debt on the shared cases', () => {
  const file = read('debt_cases.json');
  for (const c of file.cases) {
    it(`${c.name}: ${c.why}`, async () => {
      const { data, customers } = await load(c);
      const want = (c.expect as { debt: { customer_id: string; debt: number }[] }).debt;
      const got: { customer_id: string; debt: number }[] = [];
      for (const cu of customers) {
        const d = data.get(cu.id);
        if (d === undefined) continue;
        const total = debtOf(d, viewsOf(d, file.today)).debt;
        if (total > 0) got.push({ customer_id: cu.id, debt: total });
      }
      expect(got.sort((a, b) => a.customer_id.localeCompare(b.customer_id))).toEqual([...want].sort((a, b) => a.customer_id.localeCompare(b.customer_id)));
      const r = followupLists(customers, data, [], file.today);
      expect(r.lists.debt.map((x) => x.customerId).sort()).toEqual(want.map((w) => w.customer_id).sort());
    });
  }
});

describe('contacted marks', () => {
  const mark = (over: Partial<FollowupMark>): FollowupMark => ({ id: 'm', customerId: 'c1', list: 'expiring', subscriptionId: 's1', channel: 'whatsapp', businessDate: '2026-12-14', createdAt: 1, staffId: null, staffName: null, ...over });
  it('an expiring mark counts for the same subscription only', () => {
    const marks = [mark({})];
    expect(markFor(marks, 'expiring', 'c1', 's1', '2026-12-14')?.id).toBe('m');
    expect(markFor(marks, 'expiring', 'c1', 's2', '2026-12-14')).toBeNull();
  });
  it('a debt mark lasts 6 days and not 8', () => {
    expect(markFor([mark({ list: 'debt', subscriptionId: null, businessDate: '2026-12-08' })], 'debt', 'c1', null, '2026-12-14')).not.toBeNull();
    expect(markFor([mark({ list: 'debt', subscriptionId: null, businessDate: '2026-12-06' })], 'debt', 'c1', null, '2026-12-14')).toBeNull();
  });
  it('an inactive mark is of the same subscription and lasts 6 days, not 7', () => {
    const inactive = (over: Partial<FollowupMark>): FollowupMark => mark({ list: 'inactive', ...over });
    expect(markFor([inactive({ businessDate: '2026-12-08' })], 'inactive', 'c1', 's1', '2026-12-14')).not.toBeNull();
    expect(markFor([inactive({ businessDate: '2026-12-07' })], 'inactive', 'c1', 's1', '2026-12-14')).toBeNull();
    expect(markFor([inactive({ businessDate: '2026-12-14' })], 'inactive', 'c1', 's2', '2026-12-14')).toBeNull();
    expect(markFor([mark({ list: 'expiring' })], 'inactive', 'c1', 's1', '2026-12-14')).toBeNull();
  });
  it('the newest mark wins', () => {
    const marks = [mark({ id: 'old', createdAt: 1 }), mark({ id: 'new', createdAt: 2 })];
    expect(markFor(marks, 'expiring', 'c1', 's1', '2026-12-14')?.id).toBe('new');
  });
});
