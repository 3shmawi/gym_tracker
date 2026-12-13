// Product sales and sale voids (docs/designs/gym_desk.md §6.3 "Rules per tx",
// W3b). A sale is ONE tx: the `sales` row, its lines, one stock move per line
// and (cash / card) one payment. A void is a second tx that points at the
// sale and reverses its stock and money. Nothing is edited.
import { currentDay, stampOf } from './cash';
import { allowed, requireActive, requirePermission, type Actor, type DeskCtx } from './ctx';
import { getCustomer, isLive } from './customers';
import { DeskError } from './errors';
import { getProduct } from './products';
import { loadSettings } from './settings';
import type { DeskStore, WriteOp } from './store';
import { cleanInt, cleanText, isRecord } from './text';

export const SALE_METHODS = ['cash', 'card', 'credit'] as const;
export type SaleMethod = (typeof SALE_METHODS)[number];

export const MAX_LINES = 50;
export const MAX_QTY = 1000;
/** A sale's total is one payment: it cannot pass the money cap. */
export const MAX_SALE = 50_000_000;

export interface SaleLineInput {
  productId: unknown;
  qty: unknown;
}

export interface SaleInput {
  lines: unknown;
  discount: unknown;
  method: unknown;
  customerId?: unknown;
}

/**
 * Spreads [discount] over lines in proportion to their gross amounts; the
 * parts add up to exactly [discount] (largest remainder first, ties to the
 * earlier line). A line never gets more than its own gross.
 */
export function spreadDiscount(grosses: readonly number[], discount: number): number[] {
  const total = grosses.reduce((sum, g) => sum + g, 0);
  if (discount === 0 || total === 0) return grosses.map(() => 0);
  const parts = grosses.map((g) => Math.floor((discount * g) / total));
  const rest = grosses.map((g) => (discount * g) % total);
  let left = discount - parts.reduce((sum, p) => sum + p, 0);
  const order = grosses.map((_, i) => i).sort((a, b) => (rest[b] ?? 0) - (rest[a] ?? 0) || a - b);
  for (const i of order) {
    if (left <= 0) break;
    if ((rest[i] ?? 0) === 0) continue;
    parts[i] = (parts[i] ?? 0) + 1;
    left -= 1;
  }
  return parts;
}

/** Whether [discount] on a gross of [gross] is above the gym's limit (in percent). */
export const overLimit = (discount: number, gross: number, limitPct: number): boolean => discount * 100 > gross * limitPct;

export interface SaleResult {
  saleId: string;
  total: number;
}

export async function sellProducts(ctx: DeskCtx, actor: Actor, input: SaleInput): Promise<SaleResult> {
  requirePermission(actor, 'sell');
  requireActive(actor);
  if (!isRecord(input)) throw new DeskError('invalid');
  const { store } = ctx;
  if (!Array.isArray(input.lines)) throw new DeskError('invalid', 'lines');
  if (input.lines.length < 1) throw new DeskError('required', 'lines');
  if (input.lines.length > MAX_LINES) throw new DeskError('out_of_range', 'lines');
  const method = input.method;
  if (typeof method !== 'string' || !(SALE_METHODS as readonly string[]).includes(method)) throw new DeskError('invalid', 'method');
  const how = method as SaleMethod;

  // Lines: a product once (duplicates add up), 1..1000 of it.
  const wanted = new Map<string, number>();
  for (const raw of input.lines as unknown[]) {
    if (!isRecord(raw) || typeof raw.productId !== 'string') throw new DeskError('invalid', 'lines');
    const qty = cleanInt(raw.qty, 1, MAX_QTY, 'qty');
    wanted.set(raw.productId, (wanted.get(raw.productId) ?? 0) + qty);
  }
  const products = [];
  for (const [productId, qty] of wanted) {
    if (qty > MAX_QTY) throw new DeskError('out_of_range', 'qty');
    const product = await getProduct(store, productId);
    if (product === null || !product.active) throw new DeskError('product_unavailable', 'lines');
    products.push({ product, qty, gross: product.price * qty });
  }
  for (const p of products) if (p.gross > MAX_SALE) throw new DeskError('out_of_range', 'qty');
  const gross = products.reduce((sum, p) => sum + p.gross, 0);
  if (gross > MAX_SALE) throw new DeskError('out_of_range', 'lines');

  const discount = cleanInt(input.discount, 0, gross, 'discount');
  const settings = await loadSettings(store);
  if (overLimit(discount, gross, settings.discount_limit_pct) && !allowed(actor, 'discount_over_limit')) throw new DeskError('discount_limit', 'discount');

  // Who is the customer: required on credit, optional otherwise (a live member).
  let customerId: string | null = null;
  if (input.customerId !== undefined && input.customerId !== null) {
    if (typeof input.customerId !== 'string') throw new DeskError('invalid', 'customerId');
    const customer = await getCustomer(store, input.customerId);
    if (customer === null || !isLive(customer)) throw new DeskError('not_found', 'customerId');
    customerId = customer.id;
  }
  if (how === 'credit' && customerId === null) throw new DeskError('customer_required', 'customerId');

  const parts = spreadDiscount(
    products.map((p) => p.gross),
    discount,
  );
  const total = gross - discount;
  const stamp = await stampOf(ctx, settings);
  const saleId = ctx.newId();
  const ops: WriteOp[] = [
    {
      table: 'sales',
      action: 'insert',
      row: { id: saleId, staff_id: actor.staff.id, customer_id: customerId, kind: 'sale', void_of: null, on_credit: how === 'credit' ? 1 : 0, cash_session_id: stamp.cash_session_id, business_date: stamp.business_date },
    },
  ];
  products.forEach((p, i) => {
    const lineDiscount = parts[i] ?? 0;
    ops.push({
      table: 'sale_lines',
      action: 'insert',
      row: { id: ctx.newId(), staff_id: actor.staff.id, sale_id: saleId, product_id: p.product.id, qty: p.qty, unit_price: p.product.price, discount: lineDiscount, agreed_price: p.gross - lineDiscount },
    });
  });
  // Selling below zero is allowed: a stock count never blocks the counter.
  for (const p of products) {
    ops.push({
      table: 'stock_moves',
      action: 'insert',
      row: { id: ctx.newId(), staff_id: actor.staff.id, product_id: p.product.id, qty: -p.qty, kind: 'sale', unit_cost: p.product.cost, sale_id: saleId },
    });
  }
  if (how !== 'credit' && total > 0) {
    ops.push({
      table: 'payments',
      action: 'insert',
      row: {
        id: ctx.newId(),
        staff_id: actor.staff.id,
        customer_id: customerId,
        kind: 'payment',
        amount: total,
        method: how,
        subscription_id: null,
        sale_id: saleId,
        refund_of: null,
        cash_session_id: stamp.cash_session_id,
        business_date: stamp.business_date,
        source: 'desk',
      },
    });
  }
  await store.write(ops);
  return { saleId, total };
}

/**
 * Voids a sale: a `sale_void` row, the stock back, and a refund of whatever
 * was paid on it (less earlier refunds). The reason is checked and shown, not
 * stored (no column); the server raises the void alert by itself.
 */
export async function voidSale(ctx: DeskCtx, actor: Actor, saleId: string, reason: unknown): Promise<string> {
  requirePermission(actor, 'void');
  cleanText(reason, 200, 'reason', { required: true });
  if (typeof saleId !== 'string') throw new DeskError('invalid', 'id');
  const { store } = ctx;
  const found = await store.read<{ id: string; customer_id: string | null; kind: string; on_credit: number; voided: number }>(
    `SELECT s.id, s.customer_id, s.kind, s.on_credit, EXISTS (SELECT 1 FROM sales v WHERE v.kind = 'sale_void' AND v.void_of = s.id) AS voided FROM sales s WHERE s.id = ?`,
    [saleId],
  );
  const sale = found[0];
  if (sale === undefined || sale.kind !== 'sale') throw new DeskError('not_found');
  if (sale.voided === 1) throw new DeskError('already_voided');

  const moves = await store.read<{ product_id: string; qty: number; unit_cost: number | null }>(`SELECT product_id, qty, unit_cost FROM stock_moves WHERE sale_id = ? AND kind = 'sale' ORDER BY created_at, id`, [saleId]);
  const paid = await store.read<{ id: string; customer_id: string | null; amount: number; method: string; refunded: number }>(
    `SELECT p.id, p.customer_id, p.amount, p.method,
            COALESCE((SELECT sum(r.amount) FROM payments r WHERE r.kind = 'refund' AND r.refund_of = p.id), 0) AS refunded
       FROM payments p WHERE p.sale_id = ? AND p.kind = 'payment' ORDER BY p.created_at, p.id`,
    [saleId],
  );
  const stamp = await stampOf(ctx, await loadSettings(store));
  const voidId = ctx.newId();
  const ops: WriteOp[] = [
    {
      table: 'sales',
      action: 'insert',
      row: { id: voidId, staff_id: actor.staff.id, customer_id: sale.customer_id, kind: 'sale_void', void_of: sale.id, on_credit: sale.on_credit, cash_session_id: stamp.cash_session_id, business_date: stamp.business_date },
    },
  ];
  for (const move of moves) {
    ops.push({
      table: 'stock_moves',
      action: 'insert',
      row: { id: ctx.newId(), staff_id: actor.staff.id, product_id: move.product_id, qty: -move.qty, kind: 'sale_void', unit_cost: move.unit_cost, sale_id: sale.id },
    });
  }
  for (const p of paid) {
    const left = p.amount - p.refunded;
    if (left < 1) continue;
    ops.push({
      table: 'payments',
      action: 'insert',
      row: {
        id: ctx.newId(),
        staff_id: actor.staff.id,
        customer_id: p.customer_id,
        kind: 'refund',
        amount: left,
        method: p.method,
        subscription_id: null,
        sale_id: sale.id,
        refund_of: p.id,
        cash_session_id: stamp.cash_session_id,
        business_date: stamp.business_date,
        source: 'desk',
      },
    });
  }
  await store.write(ops);
  return voidId;
}

export interface SaleSummary {
  saleId: string;
  at: number;
  total: number;
  method: SaleMethod;
}

/** The latest sale of the business day that is not voided, or null (the "last sale" line). */
export async function lastSale(ctx: Pick<DeskCtx, 'store' | 'clock'>): Promise<SaleSummary | null> {
  const day = await currentDay(ctx, await loadSettings(ctx.store));
  const rows = await ctx.store.read<{ id: string; created_at: number; on_credit: number; total: number; method: string | null }>(
    `SELECT s.id, s.created_at, s.on_credit,
            COALESCE((SELECT sum(l.agreed_price) FROM sale_lines l WHERE l.sale_id = s.id), 0) AS total,
            (SELECT p.method FROM payments p WHERE p.sale_id = s.id AND p.kind = 'payment' ORDER BY p.created_at, p.id LIMIT 1) AS method
       FROM sales s
      WHERE s.kind = 'sale' AND s.business_date = ?
        AND NOT EXISTS (SELECT 1 FROM sales v WHERE v.kind = 'sale_void' AND v.void_of = s.id)
      ORDER BY s.created_at DESC, s.id DESC LIMIT 1`,
    [day],
  );
  const row = rows[0];
  if (row === undefined) return null;
  return { saleId: row.id, at: row.created_at, total: row.total, method: row.on_credit === 1 ? 'credit' : row.method === 'card' ? 'card' : 'cash' };
}

export interface ReceiptLine {
  name: string;
  qty: number;
  unitPrice: number;
  discount: number;
  total: number;
}

export interface Receipt {
  saleId: string;
  at: number;
  staffName: string;
  method: SaleMethod;
  lines: ReceiptLine[];
  discount: number;
  total: number;
}

/** What a receipt prints for a sale (no customer phone), or null for an unknown sale. */
export async function receiptOf(store: Pick<DeskStore, 'read'>, saleId: string): Promise<Receipt | null> {
  const head = await store.read<{ created_at: number; on_credit: number; name: string | null; method: string | null }>(
    `SELECT s.created_at, s.on_credit, d.name,
            (SELECT p.method FROM payments p WHERE p.sale_id = s.id AND p.kind = 'payment' ORDER BY p.created_at, p.id LIMIT 1) AS method
       FROM sales s LEFT JOIN desk_staff d ON d.id = s.staff_id WHERE s.id = ? AND s.kind = 'sale'`,
    [saleId],
  );
  const sale = head[0];
  if (sale === undefined) return null;
  const rows = await store.read<{ name: string | null; qty: number; unit_price: number; discount: number; agreed_price: number }>(
    `SELECT p.name, l.qty, l.unit_price, l.discount, l.agreed_price FROM sale_lines l LEFT JOIN products p ON p.id = l.product_id WHERE l.sale_id = ? ORDER BY l.created_at, l.id`,
    [saleId],
  );
  const lines = rows.map((r) => ({ name: r.name ?? '', qty: r.qty, unitPrice: r.unit_price, discount: r.discount, total: r.agreed_price }));
  return {
    saleId,
    at: sale.created_at,
    staffName: sale.name ?? '',
    method: sale.on_credit === 1 ? 'credit' : sale.method === 'card' ? 'card' : 'cash',
    lines,
    discount: lines.reduce((sum, l) => sum + l.discount, 0),
    total: lines.reduce((sum, l) => sum + l.total, 0),
  };
}

export interface CustomerSale {
  id: string;
  at: number;
  businessDate: string;
  total: number;
  voided: boolean;
}

/** A customer's credit sales, newest first (a voided one stays listed, flagged). */
export async function customerCreditSales(store: Pick<DeskStore, 'read'>, customerId: string, limit = 100): Promise<CustomerSale[]> {
  const cap = Number.isInteger(limit) && limit > 0 ? Math.min(limit, 1000) : 100;
  const rows = await store.read<{ id: string; created_at: number; business_date: string; total: number; voided: number }>(
    `SELECT s.id, s.created_at, s.business_date,
            COALESCE((SELECT sum(l.agreed_price) FROM sale_lines l WHERE l.sale_id = s.id), 0) AS total,
            EXISTS (SELECT 1 FROM sales v WHERE v.kind = 'sale_void' AND v.void_of = s.id) AS voided
       FROM sales s WHERE s.kind = 'sale' AND s.on_credit = 1 AND s.customer_id = ? ORDER BY s.created_at DESC, s.id DESC LIMIT ?`,
    [customerId, cap],
  );
  return rows.map((r) => ({ id: r.id, at: r.created_at, businessDate: r.business_date, total: r.total, voided: r.voided === 1 }));
}
