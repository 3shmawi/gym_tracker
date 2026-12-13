import { describe, expect, it } from 'vitest';
import { openShift } from '../../src/desksync/cash';
import { DeskError } from '../../src/desksync/errors';
import { EXPENSE_CATEGORIES, listExpenses, periodStart, recordExpense, voidExpense } from '../../src/desksync/expenses';
import { loadSettings } from '../../src/desksync/settings';
import { DeskRuleError } from '../../src/desksync/store';
import { actorOf, expectValidChain, makeDesk, OWNER_ID, outboxCount, staffWith, TODAY, type Desk } from './deskHelpers';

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
const list = async (desk: Desk, period: 'today' | 'week' | 'month') => listExpenses(desk.store, await loadSettings(desk.store), period, desk.clock.now);

describe('recordExpense', () => {
  it('writes an expense row stamped with the day, and with the shift when one is open', async () => {
    const desk = await makeDesk();
    const loose = await recordExpense(desk.ctx, desk.owner, { category: 'cleaning', amount: 6_000, fromDrawer: true, note: '  soap  and   mops ' });
    const { sessionId } = await openShift(desk.ctx, desk.owner, 0);
    const inShift = await recordExpense(desk.ctx, desk.owner, { category: 'rent', amount: 800_000, fromDrawer: false });
    const rows = await desk.store.read<Record<string, unknown>>('SELECT * FROM expenses ORDER BY rowid');
    expect(rows[0]).toMatchObject({ id: loose, category: 'cleaning', amount: 6_000, kind: 'expense', void_of: null, paid_from_drawer: 1, note: 'soap and mops', cash_session_id: null, business_date: TODAY });
    expect(rows[1]).toMatchObject({ id: inShift, paid_from_drawer: 0, note: null, cash_session_id: sessionId, business_date: TODAY });
    await expectValidChain(desk);
  });

  it('needs the expenses permission or the owner PIN', async () => {
    const desk = await makeDesk();
    const input = { category: 'other', amount: 100, fromDrawer: true };
    expect(await codeOf(recordExpense(desk.ctx, actorOf(staffWith('sell')), input))).toBe('forbidden');
    expect(await codeOf(recordExpense(desk.ctx, actorOf(staffWith('expenses')), input))).toBe('none');
    expect(await codeOf(recordExpense(desk.ctx, actorOf(staffWith('sell'), true), input))).toBe('none');
  });

  it('refuses hostile input and writes nothing', async () => {
    const desk = await makeDesk();
    const before = await outboxCount(desk);
    const ok = { category: 'other', amount: 100, fromDrawer: true };
    for (const amount of [0, -1, 1.5, Number.NaN, Infinity, 1_000_000_001, '100', null, undefined]) expect(await codeOf(recordExpense(desk.ctx, desk.owner, { ...ok, amount }))).toMatch(/^(invalid|out_of_range):amount$/);
    for (const category of ['stock_purchase', 'nope', "' OR 1=1", '', 5, null, undefined]) expect(await codeOf(recordExpense(desk.ctx, desk.owner, { ...ok, category }))).toBe('invalid:category');
    for (const fromDrawer of [1, 'true', null, undefined]) expect(await codeOf(recordExpense(desk.ctx, desk.owner, { ...ok, fromDrawer }))).toBe('invalid:fromDrawer');
    expect(await codeOf(recordExpense(desk.ctx, desk.owner, { ...ok, note: 'n'.repeat(10_000) }))).toBe('too_long:note');
    expect(await codeOf(recordExpense(desk.ctx, desk.owner, { ...ok, note: 5 }))).toBe('invalid:note');
    expect(await outboxCount(desk)).toBe(before);
    expect(await codeOf(recordExpense(desk.ctx, desk.owner, { ...ok, amount: 1_000_000_000 }))).toBe('none');
    expect(await codeOf(recordExpense(desk.ctx, desk.owner, { ...ok, note: "x'); DROP TABLE expenses;--" }))).toBe('none');
    expect(EXPENSE_CATEGORIES).not.toContain('stock_purchase');
  });
});

describe('voidExpense', () => {
  it('writes an expense_void row with the same amount, category and drawer flag and the reason as its note', async () => {
    const desk = await makeDesk();
    const id = await recordExpense(desk.ctx, desk.owner, { category: 'maintenance', amount: 40_000, fromDrawer: true, note: 'belt' });
    const voidId = await voidExpense(desk.ctx, desk.owner, id, '  wrong   amount ');
    const [row] = await desk.store.read<Record<string, unknown>>('SELECT * FROM expenses WHERE id = ?', [voidId]);
    expect(row).toMatchObject({ kind: 'expense_void', void_of: id, amount: 40_000, category: 'maintenance', paid_from_drawer: 1, note: 'wrong amount', staff_id: OWNER_ID });
    expect(await codeOf(voidExpense(desk.ctx, desk.owner, id, 'again'))).toBe('already_voided');
    expect(await codeOf(voidExpense(desk.ctx, desk.owner, voidId, 'a void'))).toBe('not_found');
    expect(await codeOf(voidExpense(desk.ctx, desk.owner, 'nope', 'x'))).toBe('not_found');
    expect(await codeOf(voidExpense(desk.ctx, desk.owner, "' OR 1=1", 'x'))).toBe('not_found');
    await expectValidChain(desk);
  });

  it('needs the void permission and a reason', async () => {
    const desk = await makeDesk();
    const id = await recordExpense(desk.ctx, desk.owner, { category: 'other', amount: 100, fromDrawer: false });
    expect(await codeOf(voidExpense(desk.ctx, actorOf(staffWith('expenses')), id, 'x'))).toBe('forbidden');
    expect(await codeOf(voidExpense(desk.ctx, actorOf(staffWith('expenses'), true), id, ''))).toBe('required:reason');
    expect(await codeOf(voidExpense(desk.ctx, desk.owner, id, 'r'.repeat(201)))).toBe('too_long:reason');
    expect(await codeOf(voidExpense(desk.ctx, desk.owner, id, 7))).toBe('invalid:reason');
    expect(await codeOf(voidExpense(desk.ctx, actorOf(staffWith('expenses'), true), id, 'ok'))).toBe('none');
  });
});

describe('periods and totals', () => {
  it('the week starts on Saturday (Egypt)', () => {
    // 2026-12-09 is a Wednesday.
    expect(periodStart('week', '2026-12-09')).toBe('2026-12-05');
    expect(periodStart('week', '2026-12-05')).toBe('2026-12-05'); // Saturday
    expect(periodStart('week', '2026-12-06')).toBe('2026-12-05'); // Sunday
    expect(periodStart('week', '2026-12-11')).toBe('2026-12-05'); // Friday
    expect(periodStart('week', '2026-12-12')).toBe('2026-12-12');
    expect(periodStart('month', '2026-12-09')).toBe('2026-12-01');
    expect(periodStart('today', '2026-12-09')).toBe('2026-12-09');
  });

  /** A stock purchase as W3b writes it: the stock move and the expense in one tx. */
  async function purchase(desk: Desk, amount: number): Promise<void> {
    const product = '0194a1b2-0000-7000-8000-00000000f003';
    if ((await desk.store.read('SELECT 1 FROM products WHERE id = ?', [product])).length === 0) {
      await desk.store.write([{ table: 'products', action: 'insert', row: { id: product, staff_id: OWNER_ID, name: 'Water', barcode: null, price: 500, cost: null, low_stock_level: null, active: 1, updated_at: 1 } }]);
    }
    await desk.store.write([
      { table: 'stock_moves', action: 'insert', row: { id: desk.ctx.newId(), staff_id: OWNER_ID, product_id: product, qty: 10, kind: 'purchase', unit_cost: 100, sale_id: null } },
      { table: 'expenses', action: 'insert', row: { id: desk.ctx.newId(), staff_id: OWNER_ID, category: 'stock_purchase', amount, kind: 'expense', void_of: null, paid_from_drawer: 0, note: 'water', cash_session_id: null, business_date: TODAY } },
    ]);
  }

  it('lists newest first by business day, voided ones flagged, with the three totals', async () => {
    const desk = await makeDesk();
    const at = (back: number) => Date.UTC(2026, 11, 9, 10, 0, 0) - back * DAY;
    const spend = async (back: number, category: string, amount: number, note?: string) => {
      desk.clock.now = at(back);
      return recordExpense(desk.ctx, desk.owner, { category, amount, fromDrawer: true, ...(note === undefined ? {} : { note }) });
    };
    await spend(40, 'rent', 900_000); // in October
    await spend(9, 'rent', 800_000); // Nov 30
    await spend(5, 'cleaning', 1_000); // Dec 4, a Friday: before the week
    await spend(4, 'utilities', 7_000); // Dec 5, a Saturday
    const mistake = await spend(2, 'maintenance', 50_000); // Dec 7
    await spend(0, 'cleaning', 2_000, 'mops');
    desk.clock.now = at(0);
    await voidExpense(desk.ctx, desk.owner, mistake, 'wrong');
    await purchase(desk, 24_000);

    const today = await list(desk, 'today');
    expect(today.rows.map((r) => [r.category, r.amount, r.voided])).toEqual([['stock_purchase', 24_000, false], ['cleaning', 2_000, false]]);
    expect(today.rows[1]).toMatchObject({ note: 'mops', staffName: 'Owner', fromDrawer: true, businessDate: TODAY });
    expect(today.totals).toEqual({ expenses: 2_000, purchases: 24_000, biggest: 'cleaning' });

    const week = await list(desk, 'week');
    expect(week.from).toBe('2026-12-05');
    expect(week.rows.map((r) => [r.category, r.voided])).toEqual([['stock_purchase', false], ['cleaning', false], ['maintenance', true], ['utilities', false]]);
    expect(week.totals).toEqual({ expenses: 9_000, purchases: 24_000, biggest: 'utilities' });

    const month = await list(desk, 'month');
    expect(month.rows).toHaveLength(5);
    expect(month.totals).toEqual({ expenses: 1_000 + 7_000 + 2_000, purchases: 24_000, biggest: 'utilities' });
    expect(month.rows.every((r) => r.businessDate.startsWith('2026-12'))).toBe(true);
  });

  it('a desk with no expenses has empty totals', async () => {
    const desk = await makeDesk();
    expect(await list(desk, 'month')).toMatchObject({ rows: [], totals: { expenses: 0, purchases: 0, biggest: null } });
  });
});
