// Products (what the gym sells at the counter), docs/designs/gym_desk.md §6.3
// (W3b). A mutable table managed by the owner (an update carries the whole
// row). Stock is never stored: it is the sum of the product's `stock_moves`.
import { requireOwner, requirePermission, storedRow, type Actor, type DeskCtx } from './ctx';
import { DeskError } from './errors';
import type { DeskStore } from './store';
import { barcodeCandidates, cleanInt, cleanText, isRecord, toLatinDigits } from './text';

export const MAX_PRICE = 50_000_000;
export const MAX_STOCK = 1_000_000;

export interface Product {
  id: string;
  name: string;
  barcode: string | null;
  /** Piastres. */
  price: number;
  /** Piastres: what the last purchase paid per unit; null until known. */
  cost: number | null;
  low_stock_level: number | null;
  active: boolean;
  updated_at: number;
}

export interface ProductStock extends Product {
  /** Sum of the product's stock moves (may be negative: sales are never blocked by a count). */
  stock: number;
  /** A low-stock level is set and the stock is at or under it. */
  low: boolean;
}

interface RawProduct extends Omit<Product, 'active'> {
  active: number;
}

const COLUMNS = 'p.id, p.name, p.barcode, p.price, p.cost, p.low_stock_level, p.active, p.updated_at';

const parse = (r: RawProduct & { stock: number }): ProductStock => ({
  id: r.id,
  name: r.name,
  barcode: r.barcode,
  price: r.price,
  cost: r.cost,
  low_stock_level: r.low_stock_level,
  active: r.active === 1,
  updated_at: r.updated_at,
  stock: r.stock,
  low: r.low_stock_level !== null && r.stock <= r.low_stock_level,
});

/** Products with their stock; `activeOnly` leaves out the switched-off ones. Active first, then by name. */
export async function listProducts(store: Pick<DeskStore, 'read'>, opts: { activeOnly?: boolean } = {}): Promise<ProductStock[]> {
  const where = opts.activeOnly === true ? 'WHERE p.active = 1' : '';
  const rows = await store.read<RawProduct & { stock: number }>(
    `SELECT ${COLUMNS}, COALESCE((SELECT sum(m.qty) FROM stock_moves m WHERE m.product_id = p.id), 0) AS stock FROM products p ${where} ORDER BY p.active DESC, p.name, p.id`,
  );
  return rows.map(parse);
}

export async function getProduct(store: Pick<DeskStore, 'read'>, id: string): Promise<ProductStock | null> {
  const rows = await store.read<RawProduct & { stock: number }>(
    `SELECT ${COLUMNS}, COALESCE((SELECT sum(m.qty) FROM stock_moves m WHERE m.product_id = p.id), 0) AS stock FROM products p WHERE p.id = ?`,
    [id],
  );
  const row = rows[0];
  return row === undefined ? null : parse(row);
}

/** The active product whose barcode is exactly [code], or null. */
export async function findProductByBarcode(store: Pick<DeskStore, 'read'>, code: string): Promise<ProductStock | null> {
  // Arabic digits, letter case and a scanner typing on the Arabic keyboard layout all still match.
  for (const candidate of barcodeCandidates(code)) {
    const rows = await store.read<RawProduct & { stock: number }>(
      `SELECT ${COLUMNS}, COALESCE((SELECT sum(m.qty) FROM stock_moves m WHERE m.product_id = p.id), 0) AS stock FROM products p WHERE p.active = 1 AND upper(p.barcode) = ?`,
      [candidate],
    );
    const row = rows[0];
    if (row !== undefined) return parse(row);
  }
  return null;
}

/** Fields are `unknown`: they come from a form, and are checked here. */
export interface ProductInput {
  name?: unknown;
  barcode?: unknown;
  price?: unknown;
  cost?: unknown;
  low_stock_level?: unknown;
  active?: unknown;
}

const MAX_BARCODE = 40;

/** A barcode as stored: trimmed, printable ASCII, 1 to 40 characters; empty or null is "none". */
function cleanBarcode(input: unknown): string | null {
  if (input === undefined || input === null) return null;
  if (typeof input !== 'string') throw new DeskError('invalid', 'barcode');
  // Arabic-Indic digits typed on an Arabic keyboard are saved as 0-9.
  const code = toLatinDigits(input).trim();
  if (code === '') return null;
  if (code.length > MAX_BARCODE) throw new DeskError('too_long', 'barcode');
  if (!/^[\x20-\x7E]+$/.test(code)) throw new DeskError('invalid', 'barcode');
  return code;
}

function optionalInt(input: unknown, max: number, field: string): number | null {
  return input === undefined || input === null ? null : cleanInt(input, 0, max, field);
}

async function save(ctx: DeskCtx, actor: Actor, existing: ProductStock | null, input: unknown): Promise<string> {
  requireOwner(actor);
  if (!isRecord(input)) throw new DeskError('invalid');
  const name = cleanText(input.name, 80, 'name', { required: true });
  if (name === null) throw new DeskError('required', 'name');
  const barcode = cleanBarcode(input.barcode);
  const price = cleanInt(input.price, 0, MAX_PRICE, 'price');
  const cost = optionalInt(input.cost, MAX_PRICE, 'cost');
  const low = optionalInt(input.low_stock_level, 1_000_000, 'low_stock_level');
  if (input.active !== undefined && typeof input.active !== 'boolean') throw new DeskError('invalid', 'active');
  const active = input.active === undefined ? (existing?.active ?? true) : input.active;

  const others = (await listProducts(ctx.store)).filter((p) => p.id !== existing?.id);
  if (active && others.some((p) => p.active && p.name.toLowerCase() === name.toLowerCase())) throw new DeskError('duplicate', 'name');
  if (barcode !== null && others.some((p) => p.barcode === barcode)) throw new DeskError('duplicate', 'barcode');

  const id = existing?.id ?? ctx.newId();
  const stored = existing === null ? null : await storedRow(ctx.store, 'products', id);
  await ctx.store.write([
    {
      table: 'products',
      action: existing === null ? 'insert' : 'update',
      row: {
        ...(stored === null ? {} : { created_at: stored.created_at }),
        id,
        staff_id: actor.staff.id,
        name,
        barcode,
        price,
        cost,
        low_stock_level: low,
        active: active ? 1 : 0,
        updated_at: ctx.clock(),
      },
    },
  ]);
  return id;
}

/** Adds a product; returns its id. Owner only. */
export function addProduct(ctx: DeskCtx, actor: Actor, input: ProductInput): Promise<string> {
  return save(ctx, actor, null, input);
}

/** Replaces a product's fields (the whole row is sent). Owner only. */
export async function editProduct(ctx: DeskCtx, actor: Actor, productId: string, input: ProductInput): Promise<string> {
  if (typeof productId !== 'string') throw new DeskError('invalid', 'id');
  requireOwner(actor);
  const existing = await getProduct(ctx.store, productId);
  if (existing === null) throw new DeskError('not_found');
  return save(ctx, actor, existing, input);
}

/**
 * The stock count: writes one `adjust` move of (counted − current), nothing when
 * they are equal. Returns the difference. The note is checked but not stored
 * (`stock_moves` has no column for it).
 */
export async function adjustStock(ctx: DeskCtx, actor: Actor, productId: string, counted: unknown, note?: unknown): Promise<number> {
  requirePermission(actor, 'stock');
  const amount = cleanInt(counted, 0, MAX_STOCK, 'counted');
  if (note !== undefined && note !== null) cleanText(note, 200, 'note');
  if (typeof productId !== 'string') throw new DeskError('invalid', 'id');
  const product = await getProduct(ctx.store, productId);
  if (product === null) throw new DeskError('not_found');
  const diff = amount - product.stock;
  if (diff === 0) return 0;
  if (Math.abs(diff) > MAX_STOCK) throw new DeskError('out_of_range', 'counted');
  await ctx.store.write([
    { table: 'stock_moves', action: 'insert', row: { id: ctx.newId(), staff_id: actor.staff.id, product_id: product.id, qty: diff, kind: 'adjust', unit_cost: null, sale_id: null } },
  ]);
  return diff;
}
