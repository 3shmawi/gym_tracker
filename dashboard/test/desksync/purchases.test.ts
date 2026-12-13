import { describe, expect, it } from 'vitest';
import { openShift, shiftReport } from '../../src/desksync/cash';
import { DeskError } from '../../src/desksync/errors';
import { listExpenses, voidExpense } from '../../src/desksync/expenses';
import { addProduct, getProduct } from '../../src/desksync/products';
import { recordPurchase } from '../../src/desksync/purchases';
import { loadSettings } from '../../src/desksync/settings';
import { DeskRuleError } from '../../src/desksync/store';
import { actorOf, expectValidChain, makeDesk, outboxCount, staffWith, TODAY } from './deskHelpers';

const codeOf = async (p: Promise<unknown>): Promise<string> => {
  try {
    await p;
  } catch (error: unknown) {
    if (error instanceof DeskError || error instanceof DeskRuleError) return `${error.code}${error instanceof DeskError && error.field !== undefined ? `:${error.field}` : ''}`;
    throw error;
  }
  return 'none';
};

describe('recordPurchase', () => {
  it('adds stock, records a stock_purchase expense and updates the last cost, in one tx', async () => {
    const desk = await makeDesk();
    const water = await addProduct(desk.ctx, desk.owner, { name: 'Water', price: 1_000, cost: 300 });
    const { sessionId } = await openShift(desk.ctx, desk.owner, 100_000);
    const { expenseId, total } = await recordPurchase(desk.ctx, desk.owner, { productId: water, qty: 60, unitCost: 400, fromDrawer: true });
    expect(total).toBe(24_000);
    const product = await getProduct(desk.store, water);
    expect(product).toMatchObject({ stock: 60, cost: 400, price: 1_000, name: 'Water', active: true });
    const moves = await desk.store.read<Record<string, unknown>>('SELECT product_id, qty, kind, unit_cost, sale_id FROM stock_moves');
    expect(moves).toEqual([{ product_id: water, qty: 60, kind: 'purchase', unit_cost: 400, sale_id: null }]);
    const expense = await desk.store.read<Record<string, unknown>>('SELECT * FROM expenses');
    expect(expense[0]).toMatchObject({ id: expenseId, category: 'stock_purchase', kind: 'expense', amount: 24_000, paid_from_drawer: 1, note: 'Water × 60', cash_session_id: sessionId, business_date: TODAY });
    const txs = await desk.store.read<{ n: number }>(`SELECT count(DISTINCT tx_id) AS n FROM outbox WHERE "table" IN ('stock_moves', 'expenses') OR ("table" = 'products' AND action = 'update')`);
    expect(txs[0]?.n).toBe(1);
    // The drawer pays for it.
    const report = await shiftReport(desk.store, await loadSettings(desk.store), sessionId);
    expect(report?.expected).toBe(100_000 - 24_000);
    const list = await listExpenses(desk.store, await loadSettings(desk.store), 'today', desk.clock.now);
    expect(list.totals.purchases).toBe(24_000);
    await expectValidChain(desk);
  });

  it('needs the stock permission, refuses a free item and hostile input', async () => {
    const desk = await makeDesk();
    const water = await addProduct(desk.ctx, desk.owner, { name: 'Water', price: 1_000 });
    const ok = { productId: water, qty: 2, unitCost: 100, fromDrawer: false };
    expect(await codeOf(recordPurchase(desk.ctx, actorOf(staffWith('sell', 'expenses')), ok))).toBe('forbidden');
    expect(await codeOf(recordPurchase(desk.ctx, actorOf(staffWith('stock')), ok))).toBe('none');
    const before = await outboxCount(desk);
    expect(await codeOf(recordPurchase(desk.ctx, desk.owner, { ...ok, unitCost: 0 }))).toBe('out_of_range:total');
    for (const qty of [0, -1, 1.5, 1_000_001, '2', null]) expect(await codeOf(recordPurchase(desk.ctx, desk.owner, { ...ok, qty }))).toMatch(/^(invalid|out_of_range):qty$/);
    for (const unitCost of [-1, 1.5, 50_000_001, '5', null]) expect(await codeOf(recordPurchase(desk.ctx, desk.owner, { ...ok, unitCost }))).toMatch(/^(invalid|out_of_range):unitCost$/);
    expect(await codeOf(recordPurchase(desk.ctx, desk.owner, { ...ok, qty: 1_000_000, unitCost: 2_000 }))).toBe('out_of_range:total');
    for (const fromDrawer of [1, 'yes', null]) expect(await codeOf(recordPurchase(desk.ctx, desk.owner, { ...ok, fromDrawer }))).toBe('invalid:fromDrawer');
    expect(await codeOf(recordPurchase(desk.ctx, desk.owner, { ...ok, productId: 5 }))).toBe('invalid:productId');
    expect(await codeOf(recordPurchase(desk.ctx, desk.owner, { ...ok, productId: 'nope' }))).toBe('not_found:productId');
    expect(await outboxCount(desk)).toBe(before);
  });
});

describe('voiding a stock purchase', () => {
  it('voids the expense and takes the goods back out of the stock with an adjust move', async () => {
    const desk = await makeDesk();
    const water = await addProduct(desk.ctx, desk.owner, { name: 'Water', price: 1_000 });
    await recordPurchase(desk.ctx, desk.owner, { productId: water, qty: 5, unitCost: 100, fromDrawer: false });
    const { expenseId } = await recordPurchase(desk.ctx, desk.owner, { productId: water, qty: 60, unitCost: 400, fromDrawer: true });
    expect((await getProduct(desk.store, water))?.stock).toBe(65);
    await voidExpense(desk.ctx, desk.owner, expenseId, 'wrong quantity');
    expect((await getProduct(desk.store, water))?.stock).toBe(5);
    const adjust = await desk.store.read<Record<string, unknown>>(`SELECT product_id, qty, kind, unit_cost FROM stock_moves WHERE kind = 'adjust'`);
    expect(adjust).toEqual([{ product_id: water, qty: -60, kind: 'adjust', unit_cost: null }]);
    const list = await listExpenses(desk.store, await loadSettings(desk.store), 'today', desk.clock.now);
    expect(list.totals.purchases).toBe(500);
    expect(list.rows.find((r) => r.id === expenseId)?.voided).toBe(true);
    expect(await codeOf(voidExpense(desk.ctx, desk.owner, expenseId, 'again'))).toBe('already_voided');
    expect((await getProduct(desk.store, water))?.stock).toBe(5);
    await expectValidChain(desk);
  });
});
