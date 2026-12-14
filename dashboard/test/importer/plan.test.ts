import { describe, expect, it } from 'vitest';
import { guessMapping } from '../../src/importer/generic';
import type { Mapping } from '../../src/importer/mapping';
import { buildPlan, hash53, type Existing, type Plan } from '../../src/importer/plan';
import { fakeSource } from '../../src/importer/source';

const TODAY = '2026-12-14';
const NONE: Existing = { customers: [], packages: [] };

const members = { table: 'M', key: 'id', name: 'name', phone: 'phone', barcode: 'card', gender: 'sex', notes: 'notes' };
const subs = { table: 'S', key: null, member: 'mid', package: 'plan', start: 'start', end: 'end', days: null, price: 'price', paid: null, remaining: null, sessionsLeft: null };
const pays = { table: 'P', member: 'mid', amount: 'amount', date: 'date', subscription: null };

const map = (over: Partial<Mapping> = {}): Mapping => ({ members, subscriptions: subs, ...over });
const problem = (plan: Plan, code: string): number => plan.problems.find((p) => p.code === code)?.count ?? 0;

describe('members', () => {
  const rows = [
    { id: 1, name: ' Sam  Fake ', phone: '0100 000 0001', card: 'X1', sex: 'male', notes: 'n' },
    { id: 2, name: 'Dee Fake', phone: '', card: 'X2', sex: '?', notes: '' },
  ];

  it('imports name, phone, gender, notes and the card number with source ids', () => {
    const plan = buildPlan(fakeSource({ M: rows }), map({ subscriptions: undefined }), NONE, TODAY);
    expect(plan.counts).toEqual({ members: 2, subscriptions: 0, payments: 0, debts: 0 });
    expect(plan.bundles[0]?.customer).toEqual({ sourceId: 'm:1', name: 'Sam Fake', phone: '01000000001', gender: 'm', notes: 'n', barcode: 'X1' });
    expect(plan.bundles[1]?.customer).toMatchObject({ sourceId: 'm:2', phone: null, gender: null, notes: null });
  });

  it('skips a row with no name, counts a missing phone, keeps the member', () => {
    const plan = buildPlan(fakeSource({ M: [...rows, { id: 3, name: '  ', phone: '0100', card: 'X3' }, { id: 4, name: '\u202E\u200B', card: 'X4' }] }), map({ subscriptions: undefined }), NONE, TODAY);
    expect(plan.counts.members).toBe(2);
    expect(problem(plan, 'member_no_name')).toBe(2);
    expect(problem(plan, 'member_no_phone')).toBe(1);
  });

  it('counts a bad phone and imports the member without it', () => {
    const plan = buildPlan(fakeSource({ M: [{ id: 1, name: 'A', phone: 'call me' }] }), map({ subscriptions: undefined }), NONE, TODAY);
    expect(plan.bundles[0]?.customer.phone).toBeNull();
    expect(problem(plan, 'member_bad_phone')).toBe(1);
    expect(problem(plan, 'member_no_phone')).toBe(0);
  });

  it('keeps a repeated key once, and numbers by row when there is no key column', () => {
    const twice = buildPlan(fakeSource({ M: [{ id: 1, name: 'A' }, { id: 1, name: 'B' }] }), map({ subscriptions: undefined }), NONE, TODAY);
    expect(twice.counts.members).toBe(1);
    expect(problem(twice, 'member_duplicate_key')).toBe(1);
    const none = buildPlan(fakeSource({ M: [{ name: 'A' }, { name: 'B' }] }), map({ members: { ...members, key: null }, subscriptions: undefined }), NONE, TODAY);
    expect(none.bundles.map((b) => b.customer.sourceId)).toEqual(['m:1', 'm:2']);
    expect(problem(none, 'member_no_key')).toBe(1);
  });

  it('a duplicate card number is told once and the second member gets a new one', () => {
    const plan = buildPlan(fakeSource({ M: [{ id: 1, name: 'A', card: ' x 1 ' }, { id: 2, name: 'B', card: 'X1' }, { id: 3, name: 'C', card: '' }] }), map({ subscriptions: undefined }), NONE, TODAY);
    expect(plan.bundles.map((b) => b.customer.barcode)).toEqual(['X1', null, null]);
    expect(problem(plan, 'member_duplicate_barcode')).toBe(1);
  });

  it('a card number held by a desk customer is a duplicate; the same imported customer keeps theirs', () => {
    const existing: Existing = {
      customers: [
        { id: 'd1', source: 'desk', source_id: null, barcode: 'X1' },
        { id: 'i2', source: 'import', source_id: 'm:2', barcode: 'X2' },
        { id: 'i3', source: 'import', source_id: 'm:3', barcode: 'A00000009' },
      ],
      packages: [],
    };
    const plan = buildPlan(fakeSource({ M: [{ id: 1, name: 'A', card: 'X1' }, { id: 2, name: 'B', card: 'X2' }, { id: 3, name: 'C', card: 'X1' }] }), map({ subscriptions: undefined }), existing, TODAY);
    expect(plan.bundles.map((b) => b.customer.barcode)).toEqual([null, 'X2', 'A00000009']);
    expect(problem(plan, 'member_duplicate_barcode')).toBe(2);
  });

  it('cuts very long text and keeps injection-like strings as plain text', () => {
    const hostile = "Robert'); DROP TABLE customers;-- <img src=x onerror=1>";
    const plan = buildPlan(fakeSource({ M: [{ id: 1, name: 'x'.repeat(100_000), notes: 'n'.repeat(100_000), card: 'c'.repeat(1000) }, { id: 2, name: hostile }] }), map({ subscriptions: undefined }), NONE, TODAY);
    expect(Array.from(plan.bundles[0]?.customer.name ?? '').length).toBe(80);
    expect(Array.from(plan.bundles[0]?.customer.notes ?? '').length).toBe(500);
    expect((plan.bundles[0]?.customer.barcode ?? '').length).toBeLessThanOrEqual(64);
    expect(plan.bundles[1]?.customer.name).toBe(hostile);
  });
});

describe('packages and subscriptions', () => {
  const people = [{ id: 1, name: 'A' }, { id: 2, name: 'B' }];

  it('makes one package per name with the usual length and price', () => {
    const plan = buildPlan(
      fakeSource({
        M: people,
        S: [
          { mid: 1, plan: 'Monthly', start: '2026-01-01', end: '2026-01-30', price: 500 },
          { mid: 2, plan: 'monthly ', start: '2026-02-01', end: '2026-03-02', price: 500 },
          { mid: 2, plan: 'Monthly', start: '2026-03-01', end: '2026-03-30', price: 450 },
          { mid: 1, plan: 'Quarterly', start: '2026-01-01', end: '2026-03-31', price: 1300 },
        ],
      }),
      map(),
      NONE,
      TODAY,
    );
    expect(plan.packages.map((p) => [p.name, p.days, p.listPrice])).toEqual([
      ['Monthly', 30, 50000],
      ['Quarterly', 90, 130000],
    ]);
    const b = plan.bundles[0];
    expect(b?.subs.map((s) => [s.packageName, s.startDate, s.endDate, s.days, s.price, s.sessions])).toEqual([
      ['Monthly', '2026-01-01', '2026-01-30', 30, 50000, null],
      ['Quarterly', '2026-01-01', '2026-03-31', 90, 130000, null],
    ]);
  });

  it('reuses an existing desk package with the same name', () => {
    const plan = buildPlan(fakeSource({ M: people, S: [{ mid: 1, plan: ' monthly', start: '2026-01-01', end: '2026-01-30', price: 5 }] }), map(), { customers: [], packages: [{ id: 'p1', name: 'Monthly' }] }, TODAY);
    expect(plan.packages[0]?.existingId).toBe('p1');
  });

  it('a subscription with no package goes to the old package and is told', () => {
    const plan = buildPlan(fakeSource({ M: people, S: [{ mid: 1, plan: '', start: '2026-01-01', end: '2026-01-30', price: 5 }] }), map(), NONE, TODAY, { oldPackageName: 'باقة قديمة' });
    expect(plan.packages[0]?.name).toBe('باقة قديمة');
    expect(problem(plan, 'sub_no_package')).toBe(1);
    expect(buildPlan(fakeSource({ M: people, S: [{ mid: 1, start: '2026-01-01', end: '2026-01-30', price: 5 }] }), map(), NONE, TODAY).packages[0]?.name).toBe('Old package');
  });

  it('takes the length from the end date, else the days column, else the package, clamped to 1..3650', () => {
    const plan = buildPlan(
      fakeSource({
        M: people,
        S: [
          { mid: 1, plan: 'A', start: '2026-01-01', end: '2026-01-10', days: 99, price: 1 },
          { mid: 1, plan: 'A', start: '2026-02-01', end: null, days: 45, price: 1 },
          { mid: 1, plan: 'A', start: '2026-03-01', end: null, days: null, price: 1 },
          { mid: 2, plan: 'B', start: '2000-01-01', end: '2099-01-01', price: 1 },
        ],
      }),
      map({ subscriptions: { ...subs, days: 'days' } }),
      NONE,
      TODAY,
    );
    expect(plan.bundles[0]?.subs.map((s) => s.days)).toEqual([10, 45, 10]);
    expect(plan.bundles[1]?.subs[0]?.days).toBe(3650);
  });

  it('skips unknown members and missing or impossible start dates; a wrong end or price is told', () => {
    const plan = buildPlan(
      fakeSource({
        M: people,
        S: [
          { mid: 9, plan: 'A', start: '2026-01-01', end: '2026-01-30', price: 1 },
          { mid: 1, plan: 'A', start: '', end: '2026-01-30', price: 1 },
          { mid: 1, plan: 'A', start: '2026-02-31', end: '2026-01-30', price: 1 },
          { mid: 1, plan: 'A', start: '2026-03-10', end: '2026-03-01', price: 1 },
          { mid: 1, plan: 'A', start: '2026-04-01', end: '2026-04-30', price: -5 },
        ],
      }),
      map(),
      NONE,
      TODAY,
    );
    expect(plan.counts.subscriptions).toBe(2);
    expect(problem(plan, 'sub_unknown_member')).toBe(1);
    expect(problem(plan, 'sub_no_start')).toBe(2);
    expect(problem(plan, 'sub_bad_end')).toBe(1);
    expect(problem(plan, 'sub_bad_price')).toBe(1);
    expect(plan.bundles[0]?.subs.map((s) => s.price)).toEqual([100, 0]);
  });

  it('sessions left become the session count; zero means used up and ends yesterday', () => {
    const plan = buildPlan(
      fakeSource({
        M: people,
        S: [
          { mid: 1, plan: 'A', start: '2026-12-01', end: '2027-01-01', price: 1, left: 7 },
          { mid: 1, plan: 'A', start: '2026-12-02', end: '2027-01-01', price: 1, left: 0 },
          { mid: 2, plan: 'A', start: '2026-12-14', end: '2027-01-01', price: 1, left: 0 },
          { mid: 2, plan: 'A', start: '2026-12-02', end: '2027-01-01', price: 1, left: null },
        ],
      }),
      map({ subscriptions: { ...subs, sessionsLeft: 'left' } }),
      NONE,
      TODAY,
    );
    const [a, b] = plan.bundles;
    expect(a?.subs.map((s) => [s.sessions, s.endDate])).toEqual([
      [7, '2027-01-01'],
      [null, '2026-12-13'],
    ]);
    expect(b?.subs.map((s) => [s.sessions, s.days, s.endDate])).toEqual([
      [null, 31, '2027-01-01'],
      [null, 1, '2026-12-14'],
    ]);
    expect(problem(plan, 'sub_sessions_used')).toBe(2);
  });

  it('two identical subscriptions get different source ids; long keys are shortened to fit', () => {
    const row = { plan: 'A', start: '2026-01-01', end: '2026-01-30', price: 1 };
    const long = 'k'.repeat(60);
    const plan = buildPlan(fakeSource({ M: [{ id: long, name: 'A' }], S: [{ ...row, mid: long }, { ...row, mid: long }] }), map(), NONE, TODAY);
    const ids = plan.bundles[0]?.subs.map((s) => s.sourceId) ?? [];
    expect(new Set(ids).size).toBe(2);
    for (const id of ids) expect(id.length).toBeLessThanOrEqual(64);
    expect(plan.bundles[0]?.customer.sourceId.length).toBeLessThanOrEqual(64);
  });

  it('uses the subscription key as the source id when there is one', () => {
    const plan = buildPlan(fakeSource({ M: people, S: [{ sid: 77, mid: 1, plan: 'A', start: '2026-01-01', end: '2026-01-30', price: 1 }] }), map({ subscriptions: { ...subs, key: 'sid' } }), NONE, TODAY);
    expect(plan.bundles[0]?.subs[0]?.sourceId).toBe('s:77');
  });
});

describe('payments and debt', () => {
  const people = [{ id: 1, name: 'A' }, { id: 2, name: 'B' }];
  const S = [
    { mid: 1, plan: 'A', start: '2026-01-01', end: '2026-01-30', price: 500, paid: 500, rest: 0 },
    { mid: 1, plan: 'A', start: '2026-03-01', end: '2026-03-30', price: 500, paid: 100, rest: 400 },
    { mid: 2, plan: 'A', start: '2026-02-01', end: '2026-02-28', price: 300, paid: 0, rest: 300 },
  ];

  it('without a payments table: paid per subscription, dated at the start; zero is skipped', () => {
    const plan = buildPlan(fakeSource({ M: people, S }), map({ subscriptions: { ...subs, paid: 'paid', remaining: 'rest' } }), NONE, TODAY);
    expect(plan.bundles[0]?.payments.map((p) => [p.amount, p.date])).toEqual([
      [50000, '2026-01-01'],
      [10000, '2026-03-01'],
    ]);
    expect(plan.bundles[1]?.payments).toEqual([]);
    expect(plan.counts).toMatchObject({ payments: 2, debts: 2 });
    expect(plan.debt).toEqual({ plan: 70000, file: 70000 });
  });

  it('with only "remaining": paid is price minus remaining, clamped to 0..price', () => {
    const odd = [
      { mid: 1, plan: 'A', start: '2026-01-01', end: '2026-01-30', price: 500, rest: 900 },
      { mid: 1, plan: 'A', start: '2026-02-01', end: '2026-02-28', price: 500, rest: 0 },
    ];
    const plan = buildPlan(fakeSource({ M: people, S: odd }), map({ subscriptions: { ...subs, remaining: 'rest' } }), NONE, TODAY);
    expect(plan.bundles[0]?.payments.map((p) => p.amount)).toEqual([50000]);
    const rest = buildPlan(fakeSource({ M: people, S: S.map((s) => ({ ...s, paid: undefined })) }), map({ subscriptions: { ...subs, remaining: 'rest' } }), NONE, TODAY);
    expect(rest.bundles[0]?.payments.map((p) => p.amount)).toEqual([50000, 10000]);
  });

  it('a payments table is spread oldest first over the subscriptions, the rest is credit on the newest', () => {
    const P = [
      { mid: 1, amount: 300, date: '2026-01-05' },
      { mid: 1, amount: 400, date: '2026-01-20' },
      { mid: 1, amount: 500, date: '2026-03-02' },
    ];
    const plan = buildPlan(fakeSource({ M: people, S, P }), map({ payments: pays }), NONE, TODAY);
    const first = plan.bundles[0];
    expect(first?.payments.map((p) => [p.amount, p.date])).toEqual([
      [30000, '2026-01-05'],
      [20000, '2026-01-20'],
      [20000, '2026-01-20'],
      [30000, '2026-03-02'],
      [20000, '2026-03-02'],
    ]);
    const [a, b] = first?.subs ?? [];
    expect(first?.payments.filter((p) => p.subSourceId === a?.sourceId).reduce((n, p) => n + p.amount, 0)).toBe(50000);
    expect(first?.payments.filter((p) => p.subSourceId === b?.sourceId).reduce((n, p) => n + p.amount, 0)).toBe(70000);
    expect(first?.debt).toBe(0);
    const over = buildPlan(fakeSource({ M: people, S, P: [{ mid: 1, amount: 1500, date: '2026-03-02' }] }), map({ payments: pays }), NONE, TODAY);
    expect(over.bundles[0]?.payments.reduce((n, p) => n + p.amount, 0)).toBe(150000);
    expect(over.bundles[0]?.debt).toBe(0);
    const part = buildPlan(fakeSource({ M: people, S, P: [{ mid: 1, amount: 700, date: '2026-01-05' }] }), map({ payments: pays }), NONE, TODAY);
    expect(part.bundles[0]?.debt).toBe(30000);
  });

  it('the payments table wins over the paid column; payments of unknown or subscription-less members are skipped', () => {
    const P = [
      { mid: 1, amount: 100, date: '2026-01-05' },
      { mid: 9, amount: 100, date: '2026-01-05' },
      { mid: 3, amount: 5, date: '2026-01-05' },
      { mid: 1, amount: -4, date: '2026-01-05' },
      { mid: 1, amount: 0, date: '' },
    ];
    const plan = buildPlan(fakeSource({ M: [...people, { id: 3, name: 'C' }], S, P }), map({ subscriptions: { ...subs, paid: 'paid' }, payments: pays }), NONE, TODAY);
    expect(plan.counts.payments).toBe(1);
    expect(problem(plan, 'pay_unknown_member')).toBe(1);
    expect(problem(plan, 'pay_no_subscription')).toBe(1);
    expect(problem(plan, 'pay_bad_amount')).toBe(1);
  });

  it('a payment with a bad date takes the subscription start', () => {
    const plan = buildPlan(fakeSource({ M: people, S, P: [{ mid: 1, amount: 100, date: 'not a date' }] }), map({ payments: pays }), NONE, TODAY);
    expect(plan.bundles[0]?.payments[0]?.date).toBe('2026-01-01');
    expect(problem(plan, 'pay_bad_date')).toBe(1);
  });

  it('a payment tied to a subscription goes there first', () => {
    const rows = [
      { sid: 'a', mid: 1, plan: 'A', start: '2026-01-01', end: '2026-01-30', price: 500 },
      { sid: 'b', mid: 1, plan: 'A', start: '2026-03-01', end: '2026-03-30', price: 500 },
    ];
    const plan = buildPlan(
      fakeSource({ M: people, S: rows, P: [{ mid: 1, amount: 500, date: '2026-03-05', sub: 'b' }] }),
      map({ subscriptions: { ...subs, key: 'sid' }, payments: { ...pays, subscription: 'sub' } }),
      NONE,
      TODAY,
    );
    expect(plan.bundles[0]?.payments.map((p) => p.subSourceId)).toEqual(['s:b']);
    expect(plan.bundles[0]?.debt).toBe(50000);
  });

  it('the debt check shows both numbers, and no file number without a remaining column', () => {
    const wrong = [{ mid: 1, plan: 'A', start: '2026-01-01', end: '2026-01-30', price: 500, rest: 100 }];
    const plan = buildPlan(fakeSource({ M: people, S: wrong, P: [{ mid: 1, amount: 100, date: '2026-01-05' }] }), map({ subscriptions: { ...subs, remaining: 'rest' }, payments: pays }), NONE, TODAY);
    expect(plan.debt).toEqual({ plan: 40000, file: 10000 });
    expect(buildPlan(fakeSource({ M: people, S: wrong }), map(), NONE, TODAY).debt.file).toBeNull();
  });

  it('lists the first 20 members as the sample with their latest subscription and what they owe', () => {
    const many = Array.from({ length: 30 }, (_, i) => ({ id: i + 1, name: `Member ${i + 1}` }));
    const plan = buildPlan(
      fakeSource({
        M: many,
        S: [
          { mid: 1, plan: 'Old', start: '2026-01-01', end: '2026-01-30', price: 5 },
          { mid: 1, plan: 'New', start: '2026-03-01', end: '2026-03-30', price: 5 },
        ],
      }),
      map(),
      NONE,
      TODAY,
    );
    expect(plan.sample).toHaveLength(20);
    expect(plan.sample[0]).toEqual({ name: 'Member 1', packageName: 'New', endDate: '2026-03-30', remaining: 1000 });
    expect(plan.sample[1]).toEqual({ name: 'Member 2', packageName: null, endDate: null, remaining: 0 });
  });
});

describe('blockers and a whole file', () => {
  it('says why nothing can be planned', () => {
    expect(buildPlan(fakeSource({ M: [{ name: 'A' }] }), map({ members: { ...members, table: 'Gone' } }), NONE, TODAY).blocker).toBe('no_members_table');
    expect(buildPlan(fakeSource({ M: [{ name: 'A' }] }), map({ members: { ...members, name: null } }), NONE, TODAY).blocker).toBe('no_name_column');
    expect(buildPlan(fakeSource({ M: [{ name: 'A' }] }), map({ subscriptions: { ...subs, table: 'Gone' } }), NONE, TODAY).counts.subscriptions).toBe(0);
  });

  it('the bundle hash follows the subscriptions and payments, not the member fields', () => {
    const base = fakeSource({ M: [{ id: 1, name: 'A' }], S: [{ mid: 1, plan: 'A', start: '2026-01-01', end: '2026-01-30', price: 5 }] });
    const renamed = fakeSource({ M: [{ id: 1, name: 'A2' }], S: [{ mid: 1, plan: 'A', start: '2026-01-01', end: '2026-01-30', price: 5 }] });
    const pricier = fakeSource({ M: [{ id: 1, name: 'A' }], S: [{ mid: 1, plan: 'A', start: '2026-01-01', end: '2026-01-30', price: 6 }] });
    const h = (db: ReturnType<typeof fakeSource>): string | undefined => buildPlan(db, map(), NONE, TODAY).bundles[0]?.hash;
    expect(h(base)).toBe(h(renamed));
    expect(h(base)).not.toBe(h(pricier));
    expect(hash53('a')).not.toBe(hash53('b'));
    expect(hash53('a')).toHaveLength(14);
  });

  it('plans 5,000 members and 20,000 subscriptions well inside the time budget', () => {
    const many = Array.from({ length: 5000 }, (_, i) => ({ id: i + 1, name: `Member ${i + 1}`, phone: `010${String(i).padStart(8, '0')}`, card: `C${i}` }));
    const all = Array.from({ length: 20_000 }, (_, i) => ({
      mid: (i % 5000) + 1,
      plan: `Plan ${i % 6}`,
      start: `2026-${String((i % 12) + 1).padStart(2, '0')}-05`,
      end: `2026-${String((i % 12) + 1).padStart(2, '0')}-28`,
      price: 400 + (i % 5) * 50,
    }));
    const pay = all.map((s, i) => ({ mid: s.mid, amount: i % 3 === 0 ? 100 : s.price, date: s.start }));
    const db = fakeSource({ M: many, S: all, P: pay });
    const started = performance.now();
    const plan = buildPlan(db, map({ payments: pays }), NONE, TODAY);
    const took = performance.now() - started;
    expect(plan.counts.members).toBe(5000);
    expect(plan.counts.subscriptions).toBe(20_000);
    // The spec's budget is 2 s; the bound is the same, and the plan takes a fraction of it.
    expect(took).toBeLessThan(2000);
  });

  it('gets a sensible plan from the guessed mapping too', () => {
    const db = fakeSource({ Members: [{ ID: 1, Name: 'A', Mobile: '01000000001' }], Subs: [{ MemberID: 1, Plan: 'Monthly', Start: '2026-01-01', End: '2026-01-30', Price: 500, Balance: 0 }] });
    const plan = buildPlan(db, guessMapping(db), NONE, TODAY);
    expect(plan.counts).toMatchObject({ members: 1, subscriptions: 1 });
  });
});
