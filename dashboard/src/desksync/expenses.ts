// Expenses (docs/designs/gym_desk.md §6.3, W3a): append-only rows; a void is a
// second row (`expense_void`) that points at the first and carries the reason
// in its `note`.
import { requirePermission, type Actor, type DeskCtx } from './ctx';
import { stampOf, currentDay } from './cash';
import { addDays } from './days';
import { DeskError } from './errors';
import { loadSettings, type GymSettings } from './settings';
import type { DeskStore } from './store';
import { cleanInt, cleanText } from './text';

/** What the form offers. */
export const EXPENSE_CATEGORIES = ['cleaning', 'maintenance', 'salaries', 'utilities', 'rent', 'other'] as const;
export type ExpenseCategory = (typeof EXPENSE_CATEGORIES)[number];
/** Written only by a stock purchase (`purchases.ts`); shown here, never offered in the form. */
export const STOCK_PURCHASE = 'stock_purchase';

export const MAX_EXPENSE = 1_000_000_000;

export interface ExpenseInput {
  category: unknown;
  amount: unknown;
  fromDrawer: unknown;
  note?: unknown;
}

export async function recordExpense(ctx: DeskCtx, actor: Actor, input: ExpenseInput): Promise<string> {
  requirePermission(actor, 'expenses');
  const { category } = input;
  if (typeof category !== 'string' || !(EXPENSE_CATEGORIES as readonly string[]).includes(category)) throw new DeskError('invalid', 'category');
  const amount = cleanInt(input.amount, 1, MAX_EXPENSE, 'amount');
  if (typeof input.fromDrawer !== 'boolean') throw new DeskError('invalid', 'fromDrawer');
  const note = input.note === undefined || input.note === null ? null : cleanText(input.note, 500, 'note');
  const stamp = await stampOf(ctx, await loadSettings(ctx.store));
  const id = ctx.newId();
  await ctx.store.write([
    {
      table: 'expenses',
      action: 'insert',
      row: { id, staff_id: actor.staff.id, category, amount, kind: 'expense', void_of: null, paid_from_drawer: input.fromDrawer ? 1 : 0, note, cash_session_id: stamp.cash_session_id, business_date: stamp.business_date },
    },
  ]);
  return id;
}

/** Voids an expense: a row of kind `expense_void` with the same amount, category and drawer flag. */
export async function voidExpense(ctx: DeskCtx, actor: Actor, expenseId: string, reason: unknown): Promise<string> {
  requirePermission(actor, 'void');
  const text = cleanText(reason, 200, 'reason', { required: true });
  const rows = await ctx.store.read<{ kind: string; category: string; amount: number; paid_from_drawer: number; tx_id: string; voided: number }>(
    `SELECT e.kind, e.category, e.amount, e.paid_from_drawer, e.tx_id, EXISTS (SELECT 1 FROM expenses v WHERE v.kind = 'expense_void' AND v.void_of = e.id) AS voided FROM expenses e WHERE e.id = ?`,
    [expenseId],
  );
  const found = rows[0];
  if (found === undefined || found.kind !== 'expense') throw new DeskError('not_found');
  if (found.voided === 1) throw new DeskError('already_voided');
  const stamp = await stampOf(ctx, await loadSettings(ctx.store));
  const id = ctx.newId();
  // A voided stock purchase takes its goods back out of the stock (an `adjust` move, W3b).
  const back =
    found.category === STOCK_PURCHASE
      ? await ctx.store.read<{ product_id: string; qty: number }>(`SELECT product_id, qty FROM stock_moves WHERE kind = 'purchase' AND tx_id = ?`, [found.tx_id])
      : [];
  await ctx.store.write([
    ...back.map((move) => ({
      table: 'stock_moves',
      action: 'insert' as const,
      row: { id: ctx.newId(), staff_id: actor.staff.id, product_id: move.product_id, qty: -move.qty, kind: 'adjust', unit_cost: null, sale_id: null },
    })),
    {
      table: 'expenses',
      action: 'insert',
      row: { id, staff_id: actor.staff.id, category: found.category, amount: found.amount, kind: 'expense_void', void_of: expenseId, paid_from_drawer: found.paid_from_drawer, note: text, cash_session_id: stamp.cash_session_id, business_date: stamp.business_date },
    },
  ]);
  return id;
}

export type ExpensePeriod = 'today' | 'week' | 'month';

export interface ExpenseLine {
  id: string;
  category: string;
  amount: number;
  staffName: string;
  at: number;
  businessDate: string;
  fromDrawer: boolean;
  voided: boolean;
  note: string | null;
}

export interface ExpenseList {
  rows: ExpenseLine[];
  totals: {
    /** Not voided, without stock purchases. */
    expenses: number;
    /** Not voided stock purchases. */
    purchases: number;
    /** The category with the most spent (stock purchases left out), or null. */
    biggest: string | null;
  };
  /** First and last business day of the period. */
  from: string;
  to: string;
}


/** The first day of the period that ends on [today]: the week starts on Saturday (Egypt). */
export function periodStart(period: ExpensePeriod, today: string): string {
  if (period === 'today') return today;
  if (period === 'month') return `${today.slice(0, 7)}-01`;
  const [y, m, d] = today.split('-').map(Number);
  const weekday = new Date(Date.UTC(y ?? 1970, (m ?? 1) - 1, d ?? 1)).getUTCDay(); // 0 = Sunday … 6 = Saturday
  return addDays(today, -((weekday + 1) % 7));
}

/** Expenses of a period by business day in the gym's zone, newest first. A voided one stays listed, flagged. */
export async function listExpenses(store: DeskStore, settings: Pick<GymSettings, 'time_zone'>, period: ExpensePeriod, now: number): Promise<ExpenseList> {
  const day = await currentDay({ store, clock: () => now }, settings);
  const from = periodStart(period, day);
  const found = await store.read<{
    id: string;
    category: string;
    amount: number;
    created_at: number;
    business_date: string;
    paid_from_drawer: number;
    note: string | null;
    name: string | null;
    voided: number;
  }>(
    `SELECT e.id, e.category, e.amount, e.created_at, e.business_date, e.paid_from_drawer, e.note, s.name,
            EXISTS (SELECT 1 FROM expenses v WHERE v.kind = 'expense_void' AND v.void_of = e.id) AS voided
       FROM expenses e LEFT JOIN desk_staff s ON s.id = e.staff_id
      WHERE e.kind = 'expense' AND e.business_date >= ? AND e.business_date <= ?
      ORDER BY e.created_at DESC, e.id DESC`,
    [from, day],
  );
  const rows = found.map((r) => ({
    id: r.id,
    category: r.category,
    amount: r.amount,
    staffName: r.name ?? '',
    at: r.created_at,
    businessDate: r.business_date,
    fromDrawer: r.paid_from_drawer === 1,
    voided: r.voided === 1,
    note: r.note,
  }));
  let expenses = 0;
  let purchases = 0;
  const byCategory = new Map<string, number>();
  for (const row of rows) {
    if (row.voided) continue;
    if (row.category === STOCK_PURCHASE) {
      purchases += row.amount;
      continue;
    }
    expenses += row.amount;
    byCategory.set(row.category, (byCategory.get(row.category) ?? 0) + row.amount);
  }
  let biggest: string | null = null;
  let most = 0;
  for (const [category, sum] of [...byCategory.entries()].sort((a, b) => a[0].localeCompare(b[0]))) {
    if (sum > most) {
      most = sum;
      biggest = category;
    }
  }
  return { rows, totals: { expenses, purchases, biggest }, from, to: day };
}

