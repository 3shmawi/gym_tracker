import { describe, expect, it } from 'vitest';
import { archiveCustomer } from '../../src/desksync/customers';
import { DeskError } from '../../src/desksync/errors';
import { savePackage } from '../../src/desksync/packages';
import { saveSettings } from '../../src/desksync/settings';
import { defaultStartDate, extend, freeze, quote, sellSubscription, unfreeze, voidSubscription } from '../../src/desksync/subscriptions';
import { DeskRuleError } from '../../src/desksync/store';
import { type SubView } from '../../src/desksync/derive';
import { loadCustomerData, viewsOf, debtOf } from '../../src/desksync/queries';
import { actorOf, addCustomer, addPackage, customerWithSub, expectValidChain, makeDesk, NOW, outboxCount, OWNER_ID, setReadOnly, staffWith, TODAY, type Desk } from './deskHelpers';

const codeOf = async (p: Promise<unknown>): Promise<string> => {
  try {
    await p;
  } catch (error: unknown) {
    if (error instanceof DeskError || error instanceof DeskRuleError) return `${error.code}${error instanceof DeskError && error.field !== undefined ? `:${error.field}` : ''}`;
    throw error;
  }
  return 'none';
};

const DAY = 86_400_000;
const sara = (...p: Parameters<typeof staffWith>) => actorOf(staffWith(...p));

async function view(desk: Desk, customerId: string, subscriptionId: string) {
  const data = (await loadCustomerData(desk.store, [customerId])).get(customerId);
  if (data === undefined) throw new Error('no data');
  return viewsOf(data, new Date(desk.clock.now + 2 * 3600_000).toISOString().slice(0, 10)).find((v) => v.id === subscriptionId);
}

describe('quote and defaultStartDate', () => {
  const pkg = { list_price: 50_000, days: 30 };
  it('prices, ends and flags the limit', () => {
    expect(quote(pkg, { discount_limit_pct: 10 }, 5_000, '2026-12-09')).toEqual({ list_price: 50_000, discount: 5_000, agreed_price: 45_000, endDate: '2027-01-07', overLimit: false });
    expect(quote(pkg, { discount_limit_pct: 10 }, 5_001, '2026-12-09').overLimit).toBe(true);
    expect(quote(pkg, { discount_limit_pct: 0 }, 1, '2026-12-09').overLimit).toBe(true);
    expect(quote(pkg, { discount_limit_pct: 0 }, 0, '2026-12-09').overLimit).toBe(false);
  });
  it('refuses a bad discount or date', () => {
    for (const d of [-1, 50_001]) expect(() => quote(pkg, { discount_limit_pct: 10 }, d, '2026-12-09')).toThrow(DeskError);
    expect(() => quote(pkg, { discount_limit_pct: 10 }, '5', '2026-12-09')).toThrow(DeskError);
    expect(() => quote(pkg, { discount_limit_pct: 10 }, 0, '2026-02-30')).toThrow(DeskError);
  });
  it('a renewal starts the day after the current one ends', () => {
    const v = (status: SubView['status'], endDate: string | null): SubView => ({ id: 'x', startDate: '2026-12-01', createdAt: 1, endDate, frozenSince: null, daysLeft: 1, sessionsLeft: null, status, frozenDaysUsed: 0, extendedDays: 0 });
    expect(defaultStartDate([v('active', '2026-12-20'), v('not_started', '2027-01-10')], '2026-12-09')).toBe('2027-01-11');
    expect(defaultStartDate([v('expired', '2026-12-01'), v('voided', '2027-02-01'), v('frozen', null)], '2026-12-09')).toBe('2026-12-09');
    expect(defaultStartDate([], '2026-12-09')).toBe('2026-12-09');
  });
});

describe('sellSubscription', () => {
  it('writes subscription and payment in one tx, with the package snapshot', async () => {
    const desk = await makeDesk();
    const pkg = await addPackage(desk, { sessions: 12 });
    const c = await addCustomer(desk);
    const before = await outboxCount(desk);
    const out = await sellSubscription(desk.ctx, sara('subscribe'), { customerId: c.id, packageId: pkg, startDate: TODAY, discount: 5_000, coachName: ' Coach  Ali ', payment: { amount: 20_000, method: 'cash' } });
    expect(await outboxCount(desk)).toBe(before + 2);
    const [sub] = await desk.store.read<Record<string, unknown>>('SELECT * FROM subscriptions WHERE id = ?', [out.subscriptionId]);
    expect(sub).toMatchObject({ pkg_name: 'Monthly', pkg_days: 30, pkg_sessions: 12, list_price: 50_000, discount: 5_000, agreed_price: 45_000, discount_approved_by: null, coach_name: 'Coach Ali', source: 'desk', source_id: null });
    const [pay] = await desk.store.read<Record<string, unknown>>('SELECT * FROM payments WHERE id = ?', [out.paymentId]);
    expect(pay).toMatchObject({ kind: 'payment', amount: 20_000, method: 'cash', subscription_id: out.subscriptionId, customer_id: c.id, sale_id: null, refund_of: null, cash_session_id: null, business_date: TODAY, source: 'desk' });
    const txs = await desk.store.read<{ n: number }>('SELECT count(DISTINCT tx_id) AS n FROM outbox WHERE seq > ?', [before]);
    expect(txs[0]?.n).toBe(1);
    await expectValidChain(desk);
  });

  it('works without a payment, and the package edit does not change the sold one', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    await savePackage(desk.ctx, desk.owner, { id: s.packageId, name: 'Renamed', days: 60, list_price: 99_000 });
    const data = (await loadCustomerData(desk.store, [s.customerId])).get(s.customerId);
    expect(data?.subscriptions[0]).toMatchObject({ pkg_name: 'Monthly', pkg_days: 30, agreed_price: 50_000 });
    expect(data?.payments).toHaveLength(0);
  });

  it('needs the subscribe permission, or the owner PIN', async () => {
    const desk = await makeDesk();
    const pkg = await addPackage(desk);
    const c = await addCustomer(desk);
    const input = { customerId: c.id, packageId: pkg, startDate: TODAY, discount: 0 };
    expect(await codeOf(sellSubscription(desk.ctx, sara('sell'), input))).toBe('forbidden');
    expect(await codeOf(sellSubscription(desk.ctx, actorOf({ ...staffWith('subscribe'), active: false }), input))).toBe('forbidden');
    await sellSubscription(desk.ctx, sara('subscribe'), input);
    await sellSubscription(desk.ctx, actorOf(staffWith(), true), input);
  });

  it('a discount over the limit needs discount_over_limit or the owner PIN, and records who approved', async () => {
    const desk = await makeDesk();
    const pkg = await addPackage(desk);
    const c = await addCustomer(desk);
    const input = { customerId: c.id, packageId: pkg, startDate: TODAY, discount: 10_000 }; // 20% > 10%
    expect(await codeOf(sellSubscription(desk.ctx, sara('subscribe'), input))).toBe('discount_limit');
    const withPerm = staffWith('subscribe', 'discount_over_limit');
    const a = await sellSubscription(desk.ctx, actorOf(withPerm), input);
    const viaPin = await sellSubscription(desk.ctx, actorOf(staffWith('subscribe'), true), input);
    const approved = async (id: string) => (await desk.store.read<{ a: string }>('SELECT discount_approved_by AS a FROM subscriptions WHERE id = ?', [id]))[0]?.a;
    expect(await approved(a.subscriptionId)).toBe(withPerm.id);
    expect(await approved(viaPin.subscriptionId)).toBe(OWNER_ID);
    await saveSettings(desk.ctx, desk.owner, { discount_limit_pct: 20 });
    const ok = await sellSubscription(desk.ctx, sara('subscribe'), input);
    expect(await approved(ok.subscriptionId)).toBeNull();
    await expectValidChain(desk);
  });

  it('checks the payment', async () => {
    const desk = await makeDesk();
    const pkg = await addPackage(desk);
    const c = await addCustomer(desk);
    const base = { customerId: c.id, packageId: pkg, startDate: TODAY, discount: 0 };
    const pay = (amount: unknown, method: unknown = 'cash') => sellSubscription(desk.ctx, desk.owner, { ...base, payment: { amount, method } });
    expect(await codeOf(pay(50_001))).toBe('overpaid:amount');
    expect(await codeOf(pay(0))).toBe('out_of_range:amount');
    expect(await codeOf(pay(-5))).toBe('out_of_range:amount');
    expect(await codeOf(pay('100'))).toBe('invalid:amount');
    expect(await codeOf(pay(10.5))).toBe('invalid:amount');
    expect(await codeOf(pay(Number.NaN))).toBe('invalid:amount');
    expect(await codeOf(pay(100, 'bitcoin'))).toBe('invalid:method');
    expect(await codeOf(sellSubscription(desk.ctx, desk.owner, { ...base, payment: 5 as never }))).toBe('invalid:payment');
    await pay(50_000, 'transfer');
    const free = await addPackage(desk, { name: 'Free', list_price: 0 });
    expect(await codeOf(sellSubscription(desk.ctx, desk.owner, { ...base, packageId: free, payment: { amount: 1, method: 'cash' } }))).toBe('overpaid:amount');
    await sellSubscription(desk.ctx, desk.owner, { ...base, packageId: free });
  });

  it('checks the customer, package and start date', async () => {
    const desk = await makeDesk();
    const pkg = await addPackage(desk);
    const c = await addCustomer(desk);
    const base = { customerId: c.id, packageId: pkg, startDate: TODAY, discount: 0 };
    const before = await outboxCount(desk);
    expect(await codeOf(sellSubscription(desk.ctx, desk.owner, { ...base, customerId: 'ghost' }))).toBe('not_found');
    expect(await codeOf(sellSubscription(desk.ctx, desk.owner, { ...base, packageId: 'ghost' }))).toBe('not_found');
    expect(await codeOf(sellSubscription(desk.ctx, desk.owner, { ...base, startDate: '2026-02-30' }))).toBe('invalid:startDate');
    expect(await codeOf(sellSubscription(desk.ctx, desk.owner, { ...base, startDate: 20_261_209 }))).toBe('invalid:startDate');
    expect(await codeOf(sellSubscription(desk.ctx, desk.owner, { ...base, startDate: '2026-11-07' }))).toBe('out_of_range:startDate');
    expect(await codeOf(sellSubscription(desk.ctx, desk.owner, { ...base, startDate: '2027-12-11' }))).toBe('out_of_range:startDate');
    await sellSubscription(desk.ctx, desk.owner, { ...base, startDate: '2026-11-08' });
    await sellSubscription(desk.ctx, desk.owner, { ...base, startDate: '2027-12-10' });
    expect(await codeOf(sellSubscription(desk.ctx, desk.owner, { ...base, discount: '0' }))).toBe('invalid:discount');
    expect(await codeOf(sellSubscription(desk.ctx, desk.owner, { ...base, discount: 60_000 }))).toBe('out_of_range:discount');
    expect(await codeOf(sellSubscription(desk.ctx, desk.owner, { ...base, coachName: 'c'.repeat(81) }))).toBe('too_long:coachName');
    await savePackage(desk.ctx, desk.owner, { id: pkg, name: 'Monthly', days: 30, list_price: 50_000, active: false });
    expect(await codeOf(sellSubscription(desk.ctx, desk.owner, base))).toBe('package_inactive');
    await archiveCustomer(desk.ctx, desk.owner, c.id);
    expect(await codeOf(sellSubscription(desk.ctx, desk.owner, base))).toBe('not_found');
    expect(await outboxCount(desk)).toBe(before + 2 + 1 + 1); // two sales, the package edit, the archive
  });

  it('the start date window follows the gym zone', async () => {
    const desk = await makeDesk();
    const pkg = await addPackage(desk);
    const c = await addCustomer(desk);
    desk.clock.now = Date.UTC(2026, 11, 9, 23, 30); // already 10 Dec in Cairo
    const input = { customerId: c.id, packageId: pkg, discount: 0 };
    await sellSubscription(desk.ctx, desk.owner, { ...input, startDate: '2027-12-11' });
    expect(await codeOf(sellSubscription(desk.ctx, desk.owner, { ...input, startDate: '2027-12-12' }))).toBe('out_of_range:startDate');
  });

  it('a read-only desk refuses the sale', async () => {
    const desk = await makeDesk();
    const pkg = await addPackage(desk);
    const c = await addCustomer(desk);
    await setReadOnly(desk);
    const before = await outboxCount(desk);
    expect(await codeOf(sellSubscription(desk.ctx, desk.owner, { customerId: c.id, packageId: pkg, startDate: TODAY, discount: 0 }))).toBe('read_only');
    expect(await outboxCount(desk)).toBe(before);
  });
});

describe('debt', () => {
  it('a partial payment leaves the rest as debt; void and refund move it', async () => {
    const desk = await makeDesk();
    const pkg = await addPackage(desk);
    const c = await addCustomer(desk);
    const sold = await sellSubscription(desk.ctx, desk.owner, { customerId: c.id, packageId: pkg, startDate: TODAY, discount: 5_000, payment: { amount: 15_000, method: 'cash' } });
    const debt = async () => {
      const data = (await loadCustomerData(desk.store, [c.id])).get(c.id);
      if (data === undefined) throw new Error('no data');
      return debtOf(data, viewsOf(data, TODAY)).debt;
    };
    expect(await debt()).toBe(45_000 - 15_000);
    // A refund row (W3 writes these) adds the money back.
    await desk.store.write([
      { table: 'payments', action: 'insert', row: { id: desk.ctx.newId(), staff_id: OWNER_ID, customer_id: c.id, kind: 'refund', amount: 5_000, method: 'cash', subscription_id: sold.subscriptionId, sale_id: null, refund_of: sold.paymentId, cash_session_id: null, business_date: TODAY, source: 'desk' } },
    ]);
    expect(await debt()).toBe(35_000);
    await voidSubscription(desk.ctx, desk.owner, sold.subscriptionId, 'wrong package');
    expect(await debt()).toBe(0);
  });
});

describe('freeze and unfreeze', () => {
  it('freezes an active subscription and unfreezes it; the end date moves by the span', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    await freeze(desk.ctx, sara('subscribe'), s.subscriptionId, ' travel  ');
    expect(await view(desk, s.customerId, s.subscriptionId)).toMatchObject({ status: 'frozen', frozenSince: TODAY, endDate: null });
    desk.clock.now = NOW + 5 * DAY;
    await unfreeze(desk.ctx, sara('subscribe'), s.subscriptionId);
    expect(await view(desk, s.customerId, s.subscriptionId)).toMatchObject({ status: 'active', endDate: '2027-01-12', frozenDaysUsed: 5 });
    const [event] = await desk.store.read<Record<string, unknown>>("SELECT * FROM subscription_events WHERE kind = 'frozen'");
    expect(event).toMatchObject({ on_date: TODAY, days: null, reason: 'travel' });
    await expectValidChain(desk);
  });

  it('refuses a second freeze, a frozen/expired/voided one, and an unfreeze without a freeze', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    expect(await codeOf(unfreeze(desk.ctx, desk.owner, s.subscriptionId))).toBe('not_frozen');
    await freeze(desk.ctx, desk.owner, s.subscriptionId);
    expect(await codeOf(freeze(desk.ctx, desk.owner, s.subscriptionId))).toBe('already_frozen');
    await unfreeze(desk.ctx, desk.owner, s.subscriptionId);
    expect(await codeOf(unfreeze(desk.ctx, desk.owner, s.subscriptionId))).toBe('not_frozen');
    await voidSubscription(desk.ctx, desk.owner, s.subscriptionId, 'x');
    expect(await codeOf(freeze(desk.ctx, desk.owner, s.subscriptionId))).toBe('not_active');
    expect(await codeOf(unfreeze(desk.ctx, desk.owner, s.subscriptionId))).toBe('not_frozen');
    const old = await customerWithSub(desk, {}, '2026-11-08');
    desk.clock.now = NOW + 40 * DAY;
    expect(await codeOf(freeze(desk.ctx, desk.owner, old.subscriptionId))).toBe('not_active');
    expect(await codeOf(freeze(desk.ctx, desk.owner, 'ghost'))).toBe('not_found');
  });

  it('needs the subscribe permission, or the owner PIN', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    expect(await codeOf(freeze(desk.ctx, sara('void'), s.subscriptionId))).toBe('forbidden');
    expect(await codeOf(unfreeze(desk.ctx, sara('void'), s.subscriptionId))).toBe('forbidden');
    await freeze(desk.ctx, actorOf(staffWith(), true), s.subscriptionId);
  });

  it('past max_freeze_days needs the owner', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk, { max_freeze_days: 3 });
    await freeze(desk.ctx, sara('subscribe'), s.subscriptionId);
    desk.clock.now = NOW + 3 * DAY;
    await unfreeze(desk.ctx, sara('subscribe'), s.subscriptionId);
    expect(await codeOf(freeze(desk.ctx, sara('subscribe'), s.subscriptionId))).toBe('freeze_limit');
    await freeze(desk.ctx, actorOf(staffWith('subscribe'), true), s.subscriptionId);
    await unfreeze(desk.ctx, desk.owner, s.subscriptionId);
    await freeze(desk.ctx, desk.owner, s.subscriptionId); // the owner role passes
  });

  it('a missing package row means a 30 day limit', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    desk.db.raw.exec('PRAGMA foreign_keys = OFF');
    desk.db.raw.exec('DELETE FROM packages');
    await freeze(desk.ctx, sara('subscribe'), s.subscriptionId);
    desk.clock.now = NOW + 30 * DAY;
    await unfreeze(desk.ctx, sara('subscribe'), s.subscriptionId);
    expect(await codeOf(freeze(desk.ctx, sara('subscribe'), s.subscriptionId))).toBe('freeze_limit');
  });

  it('hostile reason text', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    expect(await codeOf(freeze(desk.ctx, desk.owner, s.subscriptionId, 'r'.repeat(201)))).toBe('too_long:reason');
    expect(await codeOf(freeze(desk.ctx, desk.owner, s.subscriptionId, { a: 1 }))).toBe('invalid:reason');
    await freeze(desk.ctx, desk.owner, s.subscriptionId, "'; DROP TABLE subscription_events; --");
  });
});

describe('extend and void', () => {
  it('extend is owner only and moves the end date', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    expect(await codeOf(extend(desk.ctx, sara('subscribe', 'void'), s.subscriptionId, 5, 'gift'))).toBe('owner_needed');
    await extend(desk.ctx, actorOf(staffWith(), true), s.subscriptionId, 7, ' gym was closed ');
    expect(await view(desk, s.customerId, s.subscriptionId)).toMatchObject({ endDate: '2027-01-14', extendedDays: 7 });
    const [event] = await desk.store.read<Record<string, unknown>>("SELECT * FROM subscription_events WHERE kind = 'extended'");
    expect(event).toMatchObject({ days: 7, reason: 'gym was closed', on_date: TODAY });
    await expectValidChain(desk);
  });

  it('validates extend input and state', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    expect(await codeOf(extend(desk.ctx, desk.owner, s.subscriptionId, 0, 'x'))).toBe('out_of_range:days');
    expect(await codeOf(extend(desk.ctx, desk.owner, s.subscriptionId, 366, 'x'))).toBe('out_of_range:days');
    expect(await codeOf(extend(desk.ctx, desk.owner, s.subscriptionId, '5', 'x'))).toBe('invalid:days');
    expect(await codeOf(extend(desk.ctx, desk.owner, s.subscriptionId, 1.5, 'x'))).toBe('invalid:days');
    expect(await codeOf(extend(desk.ctx, desk.owner, s.subscriptionId, 5, ' '))).toBe('required:reason');
    expect(await codeOf(extend(desk.ctx, desk.owner, s.subscriptionId, 5, 'x'.repeat(201)))).toBe('too_long:reason');
    expect(await codeOf(extend(desk.ctx, desk.owner, 'ghost', 5, 'x'))).toBe('not_found');
    await voidSubscription(desk.ctx, desk.owner, s.subscriptionId, 'x');
    expect(await codeOf(extend(desk.ctx, desk.owner, s.subscriptionId, 5, 'x'))).toBe('already_voided');
  });

  it('void needs the void permission or the owner PIN, a reason, and works once', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    expect(await codeOf(voidSubscription(desk.ctx, sara('subscribe'), s.subscriptionId, 'x'))).toBe('forbidden');
    expect(await codeOf(voidSubscription(desk.ctx, sara('void'), s.subscriptionId, ''))).toBe('required:reason');
    await voidSubscription(desk.ctx, sara('void'), s.subscriptionId, 'sold twice');
    expect((await view(desk, s.customerId, s.subscriptionId))?.status).toBe('voided');
    expect(await codeOf(voidSubscription(desk.ctx, desk.owner, s.subscriptionId, 'again'))).toBe('already_voided');
    const s2 = await customerWithSub(desk);
    await voidSubscription(desk.ctx, actorOf(staffWith(), true), s2.subscriptionId, 'pin');
  });

  it('a read-only desk refuses every subscription action', async () => {
    const desk = await makeDesk();
    const s = await customerWithSub(desk);
    await freeze(desk.ctx, desk.owner, s.subscriptionId);
    await setReadOnly(desk);
    const before = await outboxCount(desk);
    for (const run of [
      () => unfreeze(desk.ctx, desk.owner, s.subscriptionId),
      () => extend(desk.ctx, desk.owner, s.subscriptionId, 3, 'x'),
      () => voidSubscription(desk.ctx, desk.owner, s.subscriptionId, 'x'),
    ]) expect(await codeOf(run())).toBe('read_only');
    expect(await outboxCount(desk)).toBe(before);
  });
});
