import { describe, expect, it } from 'vitest';
import { archiveCustomer } from '../../src/desksync/customers';
import { DeskError } from '../../src/desksync/errors';
import { allocate, collectPayment, customerPayments, owedItems, refundPayment } from '../../src/desksync/payments';
import { debtOf, emptyData, loadCustomerData, viewsOf } from '../../src/desksync/queries';
import { DeskRuleError } from '../../src/desksync/store';
import { sellSubscription, voidSubscription } from '../../src/desksync/subscriptions';
import { actorOf, addCustomer, addPackage, expectValidChain, makeDesk, outboxCount, staffWith, TODAY, type Desk } from './deskHelpers';

const codeOf = async (p: Promise<unknown>): Promise<string> => {
  try {
    await p;
  } catch (error: unknown) {
    if (error instanceof DeskError || error instanceof DeskRuleError) return `${error.code}${error instanceof DeskError && error.field !== undefined ? `:${error.field}` : ''}`;
    throw error;
  }
  return 'none';
};

const debtNow = async (desk: Desk, customerId: string): Promise<number> => {
  const data = (await loadCustomerData(desk.store, [customerId])).get(customerId) ?? emptyData();
  return debtOf(data, viewsOf(data, TODAY)).debtShown;
};

/** A customer with two subscriptions (500 and 300 EGP) bought a minute apart, the first with 100 paid. */
async function indebted(desk: Desk) {
  const big = await addPackage(desk, { name: 'Big', list_price: 50_000 });
  const small = await addPackage(desk, { name: 'Small', list_price: 30_000 });
  const c = await addCustomer(desk);
  const first = await sellSubscription(desk.ctx, desk.owner, { customerId: c.id, packageId: big, startDate: TODAY, discount: 0, payment: { amount: 10_000, method: 'cash' } });
  desk.clock.now += 60_000;
  const second = await sellSubscription(desk.ctx, desk.owner, { customerId: c.id, packageId: small, startDate: TODAY, discount: 0 });
  return { customerId: c.id, first: first.subscriptionId, second: second.subscriptionId, firstPayment: first.paymentId ?? '' };
}

describe('allocate', () => {
  const items = [
    { kind: 'subscription' as const, id: 'a', owed: 400 },
    { kind: 'subscription' as const, id: 'b', owed: 0 },
    { kind: 'subscription' as const, id: 'c', owed: 300 },
  ];
  it('fills the oldest first, each up to what it owes, and says what is left', () => {
    expect(allocate(items, 500)).toEqual({ parts: [{ item: items[0], amount: 400 }, { item: items[2], amount: 100 }], left: 0 });
    expect(allocate(items, 100).parts).toEqual([{ item: items[0], amount: 100 }]);
    expect(allocate(items, 900).left).toBe(200);
    expect(allocate([], 5)).toEqual({ parts: [], left: 5 });
  });
});

describe('collectPayment', () => {
  it('pays the oldest subscription first, then the next, in one tx', async () => {
    const desk = await makeDesk();
    const { customerId, first, second } = await indebted(desk);
    expect(await debtNow(desk, customerId)).toBe(70_000);
    const before = await outboxCount(desk);
    const ids = await collectPayment(desk.ctx, desk.owner, customerId, 50_000, 'wallet');
    expect(ids).toHaveLength(2);
    expect(await outboxCount(desk)).toBe(before + 2);
    const rows = await desk.store.read<Record<string, unknown>>('SELECT * FROM payments WHERE id IN (?, ?) ORDER BY rowid', ids);
    expect(rows.map((r) => [r.subscription_id, r.amount, r.method, r.kind])).toEqual([
      [first, 40_000, 'wallet', 'payment'],
      [second, 10_000, 'wallet', 'payment'],
    ]);
    expect(new Set(rows.map((r) => r.tx_id)).size).toBe(1);
    expect(rows.every((r) => r.sale_id === null && r.refund_of === null && r.source === 'desk' && r.cash_session_id === null && r.business_date === TODAY)).toBe(true);
    expect(await debtNow(desk, customerId)).toBe(20_000);
    await expectValidChain(desk);
  });

  it('a partial payment stays on the oldest; paying the rest clears the debt', async () => {
    const desk = await makeDesk();
    const { customerId, first } = await indebted(desk);
    const [one] = await collectPayment(desk.ctx, desk.owner, customerId, 1_000, 'cash');
    const [row] = await desk.store.read<{ subscription_id: string; amount: number }>('SELECT subscription_id, amount FROM payments WHERE id = ?', [one ?? '']);
    expect(row).toEqual({ subscription_id: first, amount: 1_000 });
    await collectPayment(desk.ctx, desk.owner, customerId, 69_000, 'card');
    expect(await debtNow(desk, customerId)).toBe(0);
    expect(await codeOf(collectPayment(desk.ctx, desk.owner, customerId, 1, 'cash'))).toBe('overpaid:amount');
  });

  it('skips a voided subscription', async () => {
    const desk = await makeDesk();
    const { customerId, first, second } = await indebted(desk);
    await voidSubscription(desk.ctx, desk.owner, first, 'mistake');
    expect((await owedItems(desk.store, customerId, TODAY)).items.map((i) => [i.id, i.owed])).toEqual([[second, 30_000]]);
    expect(await codeOf(collectPayment(desk.ctx, desk.owner, customerId, 30_001, 'cash'))).toBe('overpaid:amount');
    await collectPayment(desk.ctx, desk.owner, customerId, 30_000, 'cash');
    expect(await debtNow(desk, customerId)).toBe(0);
  });

  it('refuses more than the debt, a bad method and hostile amounts, and writes nothing', async () => {
    const desk = await makeDesk();
    const { customerId } = await indebted(desk);
    const before = await outboxCount(desk);
    expect(await codeOf(collectPayment(desk.ctx, desk.owner, customerId, 70_001, 'cash'))).toBe('overpaid:amount');
    expect(await codeOf(collectPayment(desk.ctx, desk.owner, customerId, 100, 'bitcoin'))).toBe('invalid:method');
    expect(await codeOf(collectPayment(desk.ctx, desk.owner, customerId, 100, undefined))).toBe('invalid:method');
    expect(await codeOf(collectPayment(desk.ctx, desk.owner, customerId, 0, 'cash'))).toBe('out_of_range:amount');
    expect(await codeOf(collectPayment(desk.ctx, desk.owner, customerId, -5, 'cash'))).toBe('out_of_range:amount');
    for (const bad of [1.5, Number.NaN, Infinity, '100', null, undefined, {}]) expect(await codeOf(collectPayment(desk.ctx, desk.owner, customerId, bad, 'cash'))).toBe('invalid:amount');
    expect(await codeOf(collectPayment(desk.ctx, desk.owner, customerId, 10 ** 12, 'cash'))).toBe('overpaid:amount');
    expect(await codeOf(collectPayment(desk.ctx, desk.owner, "' OR 1=1", 100, 'cash'))).toBe('not_found');
    expect(await outboxCount(desk)).toBe(before);
  });

  it('needs subscribe or sell (or the owner PIN), an active person and a live member', async () => {
    const desk = await makeDesk();
    const { customerId } = await indebted(desk);
    expect(await codeOf(collectPayment(desk.ctx, actorOf(staffWith('stock')), customerId, 100, 'cash'))).toBe('forbidden');
    expect(await codeOf(collectPayment(desk.ctx, actorOf(staffWith('sell')), customerId, 100, 'cash'))).toBe('none');
    expect(await codeOf(collectPayment(desk.ctx, actorOf(staffWith('subscribe')), customerId, 100, 'cash'))).toBe('none');
    expect(await codeOf(collectPayment(desk.ctx, actorOf(staffWith('stock'), true), customerId, 100, 'cash'))).toBe('none');
    expect(await codeOf(collectPayment(desk.ctx, actorOf({ ...staffWith('sell'), active: false }), customerId, 100, 'cash'))).toBe('forbidden');
    await archiveCustomer(desk.ctx, desk.owner, customerId);
    expect(await codeOf(collectPayment(desk.ctx, desk.owner, customerId, 100, 'cash'))).toBe('not_found');
  });
});

describe('refundPayment', () => {
  it('refunds in parts, then refuses more than is left', async () => {
    const desk = await makeDesk();
    const { firstPayment, customerId, first } = await indebted(desk); // paid 10,000 cash
    const one = await refundPayment(desk.ctx, desk.owner, firstPayment, 4_000, 'cancelled');
    await refundPayment(desk.ctx, desk.owner, firstPayment, 5_000, 'again');
    expect(await codeOf(refundPayment(desk.ctx, desk.owner, firstPayment, 1_001, 'too much'))).toBe('out_of_range:amount');
    const [row] = await desk.store.read<Record<string, unknown>>('SELECT * FROM payments WHERE id = ?', [one]);
    expect(row).toMatchObject({ kind: 'refund', refund_of: firstPayment, amount: 4_000, method: 'cash', customer_id: customerId, subscription_id: first, sale_id: null, source: 'desk', business_date: TODAY, cash_session_id: null });
    await refundPayment(desk.ctx, desk.owner, firstPayment, 1_000, 'last');
    expect(await codeOf(refundPayment(desk.ctx, desk.owner, firstPayment, 1, 'nothing left'))).toBe('out_of_range:amount');
    expect(await debtNow(desk, customerId)).toBe(80_000);
    await expectValidChain(desk);
  });

  it('keeps the payment method, and a refund cannot be refunded', async () => {
    const desk = await makeDesk();
    const { customerId } = await indebted(desk);
    const [paid] = await collectPayment(desk.ctx, desk.owner, customerId, 2_000, 'transfer');
    const refund = await refundPayment(desk.ctx, desk.owner, paid ?? '', 500, 'oops');
    const [row] = await desk.store.read<{ method: string }>('SELECT method FROM payments WHERE id = ?', [refund]);
    expect(row?.method).toBe('transfer');
    expect(await codeOf(refundPayment(desk.ctx, desk.owner, refund, 100, 'x'))).toBe('not_found');
    expect(await codeOf(refundPayment(desk.ctx, desk.owner, 'nope', 100, 'x'))).toBe('not_found');
    expect(await codeOf(refundPayment(desk.ctx, desk.owner, "' OR 1=1", 100, 'x'))).toBe('not_found');
  });

  it('needs the void permission, a reason and a sane amount', async () => {
    const desk = await makeDesk();
    const { firstPayment } = await indebted(desk);
    expect(await codeOf(refundPayment(desk.ctx, actorOf(staffWith('sell', 'subscribe')), firstPayment, 100, 'x'))).toBe('forbidden');
    expect(await codeOf(refundPayment(desk.ctx, actorOf(staffWith('sell'), true), firstPayment, 100, 'x'))).toBe('none');
    expect(await codeOf(refundPayment(desk.ctx, desk.owner, firstPayment, 100, ''))).toBe('required:reason');
    expect(await codeOf(refundPayment(desk.ctx, desk.owner, firstPayment, 100, 'r'.repeat(201)))).toBe('too_long:reason');
    expect(await codeOf(refundPayment(desk.ctx, desk.owner, firstPayment, 100, 'r'.repeat(10_000)))).toBe('too_long:reason');
    expect(await codeOf(refundPayment(desk.ctx, desk.owner, firstPayment, 100, 5))).toBe('invalid:reason');
    for (const bad of [0, -1, 2.5, Number.NaN, '100', null]) expect(await codeOf(refundPayment(desk.ctx, desk.owner, firstPayment, bad, 'x'))).toMatch(/^(invalid|out_of_range):amount$/);
  });

  it('a refund of a voided subscription payment stays possible', async () => {
    const desk = await makeDesk();
    const { first, firstPayment } = await indebted(desk);
    await voidSubscription(desk.ctx, desk.owner, first, 'wrong');
    expect(await codeOf(refundPayment(desk.ctx, desk.owner, firstPayment, 10_000, 'money back'))).toBe('none');
  });
});

describe('customerPayments', () => {
  it('lists newest first with the staff name, what each was for and what can still be refunded', async () => {
    const desk = await makeDesk();
    const { customerId, firstPayment } = await indebted(desk);
    desk.clock.now += 1_000;
    const [collected] = await collectPayment(desk.ctx, desk.owner, customerId, 3_000, 'card');
    desk.clock.now += 1_000;
    const refund = await refundPayment(desk.ctx, desk.owner, firstPayment, 2_500, 'x');
    const lines = await customerPayments(desk.store, customerId);
    expect(lines.map((l) => [l.id, l.kind, l.what, l.refundable, l.refundOf, l.staffName])).toEqual([
      [refund, 'refund', 'subscription', 0, firstPayment, 'Owner'],
      [collected, 'payment', 'collection', 3_000, null, 'Owner'],
      [firstPayment, 'payment', 'subscription', 7_500, null, 'Owner'],
    ]);
    expect(await customerPayments(desk.store, customerId, 1)).toHaveLength(1);
  });
});
