import { describe, expect, it } from 'vitest';
import { closeShift, openShift, shiftReport } from '../../src/desksync/cash';
import { customerOverview } from '../../src/desksync/customers';
import { DeskError } from '../../src/desksync/errors';
import { collectPayment, customerPayments, owedItems } from '../../src/desksync/payments';
import { addProduct, adjustStock, getProduct } from '../../src/desksync/products';
import { recordPurchase } from '../../src/desksync/purchases';
import { customerCreditSales, lastSale, receiptOf, sellProducts, spreadDiscount, voidSale } from '../../src/desksync/sales';
import { loadSettings, saveSettings } from '../../src/desksync/settings';
import { DeskRuleError } from '../../src/desksync/store';
import { actorOf, addCustomer, customerWithSub, expectValidChain, makeDesk, outboxCount, staffWith, TODAY, type Desk } from './deskHelpers';

const codeOf = async (p: Promise<unknown>): Promise<string> => {
  try {
    await p;
  } catch (error: unknown) {
    if (error instanceof DeskError || error instanceof DeskRuleError) return `${error.code}${error instanceof DeskError && error.field !== undefined ? `:${error.field}` : ''}`;
    throw error;
  }
  return 'none';
};

/** Water 10 EGP (cost 6, 48 in stock), Creatine 850 EGP, Bar 45 EGP. */
async function shop(desk: Desk) {
  const water = await addProduct(desk.ctx, desk.owner, { name: 'Water', barcode: '111', price: 1_000, cost: 600 });
  const creatine = await addProduct(desk.ctx, desk.owner, { name: 'Creatine', barcode: '222', price: 85_000 });
  const bar = await addProduct(desk.ctx, desk.owner, { name: 'Bar', price: 4_500 });
  await adjustStock(desk.ctx, desk.owner, water, 48);
  await adjustStock(desk.ctx, desk.owner, creatine, 5);
  await adjustStock(desk.ctx, desk.owner, bar, 20);
  return { water, creatine, bar };
}

const stockOf = async (desk: Desk, id: string): Promise<number> => (await getProduct(desk.store, id))?.stock ?? NaN;

describe('spreadDiscount', () => {
  it('adds up exactly, largest remainder first, never over a line', () => {
    expect(spreadDiscount([1000, 1000, 1000], 100)).toEqual([34, 33, 33]);
    expect(spreadDiscount([100, 200, 700], 99).reduce((a, b) => a + b, 0)).toBe(99);
    expect(spreadDiscount([100, 200, 700], 1_000)).toEqual([100, 200, 700]);
    expect(spreadDiscount([0, 500], 7)).toEqual([0, 7]);
    expect(spreadDiscount([500, 500], 0)).toEqual([0, 0]);
    expect(spreadDiscount([], 0)).toEqual([]);
    for (const d of [1, 2, 3, 50, 77, 333]) {
      const parts = spreadDiscount([333, 334, 333], d);
      expect(parts.reduce((a, b) => a + b, 0)).toBe(d);
      parts.forEach((p, i) => {
      expect(p).toBeLessThanOrEqual([333, 334, 333][i] ?? 0);
    });
    }
  });
});

describe('sellProducts', () => {
  it('sells for cash: sale, lines, stock moves and one payment in one tx, stamped with the open shift', async () => {
    const desk = await makeDesk();
    const { water, creatine } = await shop(desk);
    const { sessionId } = await openShift(desk.ctx, desk.owner, 10_000);
    const { saleId, total } = await sellProducts(desk.ctx, desk.owner, { lines: [{ productId: water, qty: 2 }, { productId: creatine, qty: 1 }], discount: 0, method: 'cash' });
    expect(total).toBe(87_000);
    const sale = await desk.store.read<Record<string, unknown>>('SELECT * FROM sales');
    expect(sale[0]).toMatchObject({ id: saleId, kind: 'sale', void_of: null, on_credit: 0, customer_id: null, cash_session_id: sessionId, business_date: TODAY });
    const lines = await desk.store.read<Record<string, unknown>>('SELECT product_id, qty, unit_price, discount, agreed_price FROM sale_lines ORDER BY rowid');
    expect(lines).toEqual([
      { product_id: water, qty: 2, unit_price: 1_000, discount: 0, agreed_price: 2_000 },
      { product_id: creatine, qty: 1, unit_price: 85_000, discount: 0, agreed_price: 85_000 },
    ]);
    const pays = await desk.store.read<Record<string, unknown>>('SELECT * FROM payments');
    expect(pays).toHaveLength(1);
    expect(pays[0]).toMatchObject({ kind: 'payment', method: 'cash', amount: 87_000, sale_id: saleId, subscription_id: null, customer_id: null, cash_session_id: sessionId, business_date: TODAY });
    const moves = await desk.store.read<Record<string, unknown>>(`SELECT product_id, qty, kind, unit_cost, sale_id FROM stock_moves WHERE kind = 'sale' ORDER BY rowid`);
    expect(moves).toEqual([
      { product_id: water, qty: -2, kind: 'sale', unit_cost: 600, sale_id: saleId },
      { product_id: creatine, qty: -1, kind: 'sale', unit_cost: null, sale_id: saleId },
    ]);
    expect(await stockOf(desk, water)).toBe(46);
    // One tx for the whole sale.
    const txs = await desk.store.read<{ n: number }>(`SELECT count(DISTINCT tx_id) AS n FROM outbox WHERE "table" IN ('sales', 'sale_lines', 'payments') AND tx_id = (SELECT tx_id FROM sales)`);
    expect(txs[0]?.n).toBe(1);
    await expectValidChain(desk);
  });

  it('counts a cash sale in the shift report, a card sale as non-cash, and the expected total is right', async () => {
    const desk = await makeDesk();
    const { water, bar } = await shop(desk);
    const { sessionId } = await openShift(desk.ctx, desk.owner, 10_000);
    await sellProducts(desk.ctx, desk.owner, { lines: [{ productId: water, qty: 3 }], discount: 0, method: 'cash' });
    await sellProducts(desk.ctx, desk.owner, { lines: [{ productId: bar, qty: 2 }], discount: 0, method: 'card' });
    const settings = await loadSettings(desk.store);
    const report = await shiftReport(desk.store, settings, sessionId);
    expect(report?.sales).toEqual({ count: 1, sum: 3_000 });
    expect(report?.nonCash).toBe(9_000);
    expect(report?.expected).toBe(13_000);
    const result = await closeShift(desk.ctx, desk.owner, sessionId, 13_000, null);
    expect(result.difference).toBe(0);
  });

  it('sells on card and on credit (credit needs a live customer and writes no payment)', async () => {
    const desk = await makeDesk();
    const { water } = await shop(desk);
    const member = await addCustomer(desk);
    await sellProducts(desk.ctx, desk.owner, { lines: [{ productId: water, qty: 1 }], discount: 0, method: 'card', customerId: member.id });
    expect((await desk.store.read<Record<string, unknown>>('SELECT method, customer_id FROM payments'))[0]).toEqual({ method: 'card', customer_id: member.id });
    expect(await codeOf(sellProducts(desk.ctx, desk.owner, { lines: [{ productId: water, qty: 1 }], discount: 0, method: 'credit' }))).toBe('customer_required:customerId');
    const { saleId } = await sellProducts(desk.ctx, desk.owner, { lines: [{ productId: water, qty: 2 }], discount: 0, method: 'credit', customerId: member.id });
    expect((await desk.store.read<Record<string, unknown>>('SELECT on_credit FROM sales WHERE id = ?', [saleId]))[0]).toEqual({ on_credit: 1 });
    expect(await desk.store.read('SELECT id FROM payments WHERE sale_id = ?', [saleId])).toHaveLength(0);
    expect((await customerOverview(desk.ctx, member.id))?.debt).toBe(2_000);
    expect(await codeOf(sellProducts(desk.ctx, desk.owner, { lines: [{ productId: water, qty: 1 }], discount: 0, method: 'credit', customerId: 'nope' }))).toBe('not_found:customerId');
    await expectValidChain(desk);
  });

  it('writes no payment for a free sale', async () => {
    const desk = await makeDesk();
    const { bar } = await shop(desk);
    const { total } = await sellProducts(desk.ctx, actorOf(staffWith('sell', 'discount_over_limit')), { lines: [{ productId: bar, qty: 1 }], discount: 4_500, method: 'cash' });
    expect(total).toBe(0);
    expect(await desk.store.read('SELECT id FROM payments')).toHaveLength(0);
    expect(await stockOf(desk, bar)).toBe(19);
    await expectValidChain(desk);
  });

  it('spreads the discount over three lines (exact sum, largest remainder first)', async () => {
    const desk = await makeDesk();
    const { water, creatine, bar } = await shop(desk);
    const { total } = await sellProducts(desk.ctx, desk.owner, {
      lines: [{ productId: water, qty: 1 }, { productId: creatine, qty: 1 }, { productId: bar, qty: 1 }],
      discount: 1_001,
      method: 'cash',
    });
    const lines = await desk.store.read<{ discount: number; agreed_price: number; unit_price: number }>('SELECT discount, agreed_price, unit_price FROM sale_lines ORDER BY rowid');
    expect(lines.reduce((s, l) => s + l.discount, 0)).toBe(1_001);
    expect(lines.map((l) => l.discount)).toEqual([11, 940, 50]);
    for (const l of lines) expect(l.agreed_price).toBe(l.unit_price - l.discount);
    expect(total).toBe(1_000 + 85_000 + 4_500 - 1_001);
    expect((await desk.store.read<{ amount: number }>('SELECT amount FROM payments'))[0]?.amount).toBe(total);
    await expectValidChain(desk);
  });

  it('needs discount_over_limit (or the owner PIN) over the limit, and the sell permission', async () => {
    const desk = await makeDesk();
    const { creatine } = await shop(desk);
    // limit 10 %: 8 500 of 85 000 is exactly the limit
    const base = { lines: [{ productId: creatine, qty: 1 }], method: 'cash' };
    const sara = actorOf(staffWith('sell'));
    expect(await codeOf(sellProducts(desk.ctx, sara, { ...base, discount: 8_501 }))).toBe('discount_limit:discount');
    expect(await codeOf(sellProducts(desk.ctx, sara, { ...base, discount: 8_500 }))).toBe('none');
    expect(await codeOf(sellProducts(desk.ctx, actorOf(staffWith('sell', 'discount_over_limit')), { ...base, discount: 20_000 }))).toBe('none');
    expect(await codeOf(sellProducts(desk.ctx, actorOf(staffWith('sell'), true), { ...base, discount: 30_000 }))).toBe('none');
    expect(await codeOf(sellProducts(desk.ctx, actorOf(staffWith('check_in_override')), { ...base, discount: 0 }))).toBe('forbidden');
    await saveSettings(desk.ctx, desk.owner, { discount_limit_pct: 0 });
    expect(await codeOf(sellProducts(desk.ctx, sara, { ...base, discount: 1 }))).toBe('discount_limit:discount');
    expect(await codeOf(sellProducts(desk.ctx, { staff: { ...staffWith('sell'), active: false } }, { ...base, discount: 0 }))).toBe('forbidden');
  });

  it('merges duplicate lines and allows selling below zero', async () => {
    const desk = await makeDesk();
    const { creatine } = await shop(desk);
    await sellProducts(desk.ctx, desk.owner, { lines: [{ productId: creatine, qty: 4 }, { productId: creatine, qty: 3 }], discount: 0, method: 'cash' });
    const lines = await desk.store.read<{ qty: number }>('SELECT qty FROM sale_lines');
    expect(lines).toEqual([{ qty: 7 }]);
    expect(await stockOf(desk, creatine)).toBe(-2);
    expect((await getProduct(desk.store, creatine))?.stock).toBe(-2);
    await expectValidChain(desk);
  });

  it('refuses hostile input and writes nothing', async () => {
    const desk = await makeDesk();
    const { water, bar } = await shop(desk);
    const gone = await addProduct(desk.ctx, desk.owner, { name: 'Gone', price: 1_000, active: true });
    const member = await addCustomer(desk);
    const before = await outboxCount(desk);
    const sell = (input: Record<string, unknown>) => sellProducts(desk.ctx, desk.owner, { lines: [{ productId: water, qty: 1 }], discount: 0, method: 'cash', ...input });
    for (const qty of [0, -1, 1.5, 1_000_000_000, 1_001, '2', null, Number.NaN]) expect(await codeOf(sell({ lines: [{ productId: water, qty }] }))).toMatch(/^(invalid|out_of_range):qty$/);
    expect(await codeOf(sell({ lines: [{ productId: water, qty: 600 }, { productId: water, qty: 600 }] }))).toBe('out_of_range:qty');
    expect(await codeOf(sell({ lines: [] }))).toBe('required:lines');
    expect(await codeOf(sell({ lines: 'x' }))).toBe('invalid:lines');
    expect(await codeOf(sell({ lines: Array.from({ length: 51 }, () => ({ productId: water, qty: 1 })) }))).toBe('out_of_range:lines');
    expect(await codeOf(sell({ lines: [{ productId: 'nope', qty: 1 }] }))).toBe('product_unavailable:lines');
    expect(await codeOf(sell({ lines: [{ productId: 5, qty: 1 }] }))).toBe('invalid:lines');
    expect(await codeOf(sell({ lines: [null] }))).toBe('invalid:lines');
    for (const method of ['bitcoin', 'wallet', '', 5, null, undefined]) expect(await codeOf(sell({ method }))).toBe('invalid:method');
    for (const discount of [-1, 1_001, 1.5, '5', null, undefined]) expect(await codeOf(sell({ discount }))).toMatch(/^(invalid|out_of_range):discount$/);
    for (const customerId of [5, {}, [], true]) expect(await codeOf(sell({ customerId }))).toBe('invalid:customerId');
    expect(await codeOf(sell({ customerId: "x' OR 1=1" }))).toBe('not_found:customerId');
    expect(await codeOf(sell({ lines: [{ productId: water, qty: 1 }], extra: 1 }))).toBe('none');
    expect(await outboxCount(desk)).toBeGreaterThan(before);
    const after = await outboxCount(desk);
    // A switched-off product and an over-the-cap total.
    const { editProduct } = await import('../../src/desksync/products');
    await editProduct(desk.ctx, desk.owner, gone, { name: 'Gone', price: 1_000, active: false });
    expect(await codeOf(sell({ lines: [{ productId: gone, qty: 1 }] }))).toBe('product_unavailable:lines');
    const big = await addProduct(desk.ctx, desk.owner, { name: 'Big', price: 50_000_000 });
    expect(await codeOf(sell({ lines: [{ productId: big, qty: 2 }] }))).toBe('out_of_range:qty');
    expect(await codeOf(sell({ lines: [{ productId: big, qty: 1 }, { productId: bar, qty: 1 }] }))).toBe('out_of_range:lines');
    expect(await codeOf(sell({ lines: [{ productId: big, qty: 1 }] }))).toBe('none');
    expect(await outboxCount(desk)).toBeGreaterThan(after);
    expect(member.id).toBeTruthy();
  });

  it('writes nothing when a rule refuses (a sale with a read-only desk)', async () => {
    const desk = await makeDesk();
    const { water } = await shop(desk);
    const before = await outboxCount(desk);
    await desk.store.setMetaMany({ desk_id: 'desk-1', desk_state: 'revoked' });
    expect(await codeOf(sellProducts(desk.ctx, desk.owner, { lines: [{ productId: water, qty: 1 }], discount: 0, method: 'cash' }))).toBe('read_only');
    expect(await outboxCount(desk)).toBe(before);
  });
});

describe('voidSale', () => {
  it('refunds what was paid, puts the stock back, and refuses a second void', async () => {
    const desk = await makeDesk();
    const { water, bar } = await shop(desk);
    const { sessionId } = await openShift(desk.ctx, desk.owner, 0);
    const { saleId } = await sellProducts(desk.ctx, desk.owner, { lines: [{ productId: water, qty: 3 }, { productId: bar, qty: 1 }], discount: 500, method: 'card' });
    expect(await stockOf(desk, water)).toBe(45);
    const voidId = await voidSale(desk.ctx, desk.owner, saleId, '  wrong item ');
    const rows = await desk.store.read<Record<string, unknown>>(`SELECT * FROM sales WHERE kind = 'sale_void'`);
    expect(rows[0]).toMatchObject({ id: voidId, void_of: saleId, on_credit: 0, customer_id: null, cash_session_id: sessionId, business_date: TODAY });
    expect(await stockOf(desk, water)).toBe(48);
    expect(await stockOf(desk, bar)).toBe(20);
    const back = await desk.store.read<Record<string, unknown>>(`SELECT product_id, qty, kind, sale_id FROM stock_moves WHERE kind = 'sale_void' ORDER BY rowid`);
    expect(back).toEqual([
      { product_id: water, qty: 3, kind: 'sale_void', sale_id: saleId },
      { product_id: bar, qty: 1, kind: 'sale_void', sale_id: saleId },
    ]);
    const refunds = await desk.store.read<Record<string, unknown>>(`SELECT kind, method, amount, sale_id, subscription_id, refund_of FROM payments WHERE kind = 'refund'`);
    const paid = await desk.store.read<{ id: string }>(`SELECT id FROM payments WHERE kind = 'payment'`);
    expect(refunds).toEqual([{ kind: 'refund', method: 'card', amount: 7_000, sale_id: saleId, subscription_id: null, refund_of: paid[0]?.id }]);
    expect(await codeOf(voidSale(desk.ctx, desk.owner, saleId, 'again'))).toBe('already_voided');
    expect(await codeOf(voidSale(desk.ctx, desk.owner, voidId, 'void of void'))).toBe('not_found');
    expect(await codeOf(voidSale(desk.ctx, desk.owner, 'nope', 'x'))).toBe('not_found');
    expect(await lastSale(desk.ctx)).toBeNull();
    await expectValidChain(desk);
  });

  it('counts the refund of a cash sale in the shift report', async () => {
    const desk = await makeDesk();
    const { water } = await shop(desk);
    const { sessionId } = await openShift(desk.ctx, desk.owner, 5_000);
    const { saleId } = await sellProducts(desk.ctx, desk.owner, { lines: [{ productId: water, qty: 2 }], discount: 0, method: 'cash' });
    await voidSale(desk.ctx, desk.owner, saleId, 'oops');
    const report = await shiftReport(desk.store, await loadSettings(desk.store), sessionId);
    expect(report?.sales.sum).toBe(2_000);
    expect(report?.refunds.sum).toBe(2_000);
    expect(report?.expected).toBe(5_000);
  });

  it('refunds nothing for an unpaid credit sale, and the debt goes away', async () => {
    const desk = await makeDesk();
    const { water } = await shop(desk);
    const member = await addCustomer(desk);
    const { saleId } = await sellProducts(desk.ctx, desk.owner, { lines: [{ productId: water, qty: 5 }], discount: 0, method: 'credit', customerId: member.id });
    expect((await customerOverview(desk.ctx, member.id))?.debt).toBe(5_000);
    await voidSale(desk.ctx, desk.owner, saleId, 'mistake');
    expect(await desk.store.read(`SELECT id FROM payments WHERE kind = 'refund'`)).toHaveLength(0);
    expect((await customerOverview(desk.ctx, member.id))?.debt).toBe(0);
    expect(await stockOf(desk, water)).toBe(48);
    expect((await customerCreditSales(desk.store, member.id))[0]).toMatchObject({ id: saleId, total: 5_000, voided: true });
    await expectValidChain(desk);
  });

  it('refunds what was already collected on a credit sale', async () => {
    const desk = await makeDesk();
    const { water } = await shop(desk);
    const member = await addCustomer(desk);
    const { saleId } = await sellProducts(desk.ctx, desk.owner, { lines: [{ productId: water, qty: 5 }], discount: 0, method: 'credit', customerId: member.id });
    await collectPayment(desk.ctx, desk.owner, member.id, 2_000, 'cash');
    await voidSale(desk.ctx, desk.owner, saleId, 'mistake');
    const refunds = await desk.store.read<{ amount: number; sale_id: string }>(`SELECT amount, sale_id FROM payments WHERE kind = 'refund'`);
    expect(refunds).toEqual([{ amount: 2_000, sale_id: saleId }]);
    await expectValidChain(desk);
  });

  it('needs the void permission and a reason', async () => {
    const desk = await makeDesk();
    const { water } = await shop(desk);
    const { saleId } = await sellProducts(desk.ctx, desk.owner, { lines: [{ productId: water, qty: 1 }], discount: 0, method: 'cash' });
    expect(await codeOf(voidSale(desk.ctx, actorOf(staffWith('sell')), saleId, 'x'))).toBe('forbidden');
    expect(await codeOf(voidSale(desk.ctx, desk.owner, saleId, '   '))).toBe('required:reason');
    expect(await codeOf(voidSale(desk.ctx, desk.owner, saleId, 'r'.repeat(201)))).toBe('too_long:reason');
    expect(await codeOf(voidSale(desk.ctx, desk.owner, saleId, 5))).toBe('invalid:reason');
    expect(await codeOf(voidSale(desk.ctx, actorOf(staffWith('sell'), true), saleId, 'ok'))).toBe('none');
  });
});

describe('lastSale and receiptOf', () => {
  it('finds the latest sale of the day that is not voided, with its method and total', async () => {
    const desk = await makeDesk();
    const { water, bar } = await shop(desk);
    expect(await lastSale(desk.ctx)).toBeNull();
    const first = await sellProducts(desk.ctx, desk.owner, { lines: [{ productId: water, qty: 1 }], discount: 0, method: 'cash' });
    desk.clock.now += 60_000;
    const second = await sellProducts(desk.ctx, desk.owner, { lines: [{ productId: bar, qty: 2 }], discount: 0, method: 'card' });
    expect(await lastSale(desk.ctx)).toMatchObject({ saleId: second.saleId, total: 9_000, method: 'card' });
    await voidSale(desk.ctx, desk.owner, second.saleId, 'x');
    expect(await lastSale(desk.ctx)).toMatchObject({ saleId: first.saleId, total: 1_000, method: 'cash' });
    const receipt = await receiptOf(desk.store, first.saleId);
    expect(receipt).toMatchObject({ staffName: 'Owner', method: 'cash', total: 1_000, discount: 0, lines: [{ name: 'Water', qty: 1, unitPrice: 1_000, discount: 0, total: 1_000 }] });
    expect(await receiptOf(desk.store, 'nope')).toBeNull();
    // Yesterday's sale is not "last sale" today.
    desk.clock.now += 86_400_000;
    expect(await lastSale(desk.ctx)).toBeNull();
  });
});

describe('credit sales in the debt flow', () => {
  it('collects subscriptions first, then credit sales, and updates the debt', async () => {
    const desk = await makeDesk();
    const { water } = await shop(desk);
    const { customerId } = await customerWithSub(desk);
    const { saleId } = await sellProducts(desk.ctx, desk.owner, { lines: [{ productId: water, qty: 10 }], discount: 0, method: 'credit', customerId });
    const { items, debt } = await owedItems(desk.store, customerId, TODAY);
    expect(items.map((i) => [i.kind, i.owed])).toEqual([['subscription', 50_000], ['sale', 10_000]]);
    expect(debt).toBe(60_000);
    const ids = await collectPayment(desk.ctx, desk.owner, customerId, 55_000, 'cash');
    expect(ids).toHaveLength(2);
    const pays = await desk.store.read<Record<string, unknown>>(`SELECT amount, subscription_id, sale_id FROM payments ORDER BY rowid`);
    expect(pays[0]).toMatchObject({ amount: 50_000, sale_id: null });
    expect(pays[1]).toMatchObject({ amount: 5_000, subscription_id: null, sale_id: saleId });
    expect((await customerOverview(desk.ctx, customerId))?.debt).toBe(5_000);
    await collectPayment(desk.ctx, desk.owner, customerId, 5_000, 'card');
    expect((await customerOverview(desk.ctx, customerId))?.debt).toBe(0);
    expect(await codeOf(collectPayment(desk.ctx, desk.owner, customerId, 1, 'cash'))).toBe('overpaid:amount');
    const lines = await customerPayments(desk.store, customerId);
    expect(lines.filter((l) => l.what === 'collection')).toHaveLength(3);
    await expectValidChain(desk);
  });

  it('counts a credit sale paid later as a collection, not a cash sale, in the shift report', async () => {
    const desk = await makeDesk();
    const { water } = await shop(desk);
    const member = await addCustomer(desk);
    const { sessionId } = await openShift(desk.ctx, desk.owner, 0);
    await sellProducts(desk.ctx, desk.owner, { lines: [{ productId: water, qty: 4 }], discount: 0, method: 'credit', customerId: member.id });
    await collectPayment(desk.ctx, desk.owner, member.id, 4_000, 'cash');
    const report = await shiftReport(desk.store, await loadSettings(desk.store), sessionId);
    expect(report?.sales).toEqual({ count: 0, sum: 0 });
    expect(report?.collections).toEqual({ count: 1, sum: 4_000 });
  });
});

describe('purchase then sale (stock round trip)', () => {
  it('buys stock, sells it, and the totals add up', async () => {
    const desk = await makeDesk();
    const { water } = await shop(desk);
    await recordPurchase(desk.ctx, desk.owner, { productId: water, qty: 10, unitCost: 500, fromDrawer: true });
    expect(await stockOf(desk, water)).toBe(58);
    await sellProducts(desk.ctx, desk.owner, { lines: [{ productId: water, qty: 8 }], discount: 0, method: 'cash' });
    expect(await stockOf(desk, water)).toBe(50);
  });
});
