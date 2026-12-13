// Stock purchases (docs/designs/gym_desk.md §6.3 "Rules per tx", W3b): one tx
// holds the `purchase` stock move, the `stock_purchase` expense and the
// product's new last cost. Voiding it is `voidExpense` (it reverses the stock
// with an `adjust` move in the same tx).
import { stampOf } from './cash';
import { requirePermission, storedRow, type Actor, type DeskCtx } from './ctx';
import { DeskError } from './errors';
import { MAX_EXPENSE, STOCK_PURCHASE } from './expenses';
import { getProduct, MAX_PRICE, MAX_STOCK } from './products';
import { loadSettings } from './settings';
import { cleanInt, isRecord } from './text';

export interface PurchaseInput {
  productId: unknown;
  qty: unknown;
  /** Piastres per unit. */
  unitCost: unknown;
  fromDrawer: unknown;
}

/** Records a purchase; returns the expense id and the total (piastres). */
export async function recordPurchase(ctx: DeskCtx, actor: Actor, input: PurchaseInput): Promise<{ expenseId: string; total: number }> {
  requirePermission(actor, 'stock');
  if (!isRecord(input)) throw new DeskError('invalid');
  if (typeof input.productId !== 'string') throw new DeskError('invalid', 'productId');
  const qty = cleanInt(input.qty, 1, MAX_STOCK, 'qty');
  const unitCost = cleanInt(input.unitCost, 0, MAX_PRICE, 'unitCost');
  if (typeof input.fromDrawer !== 'boolean') throw new DeskError('invalid', 'fromDrawer');
  const total = qty * unitCost;
  if (total > MAX_EXPENSE) throw new DeskError('out_of_range', 'total');
  // A free item is a stock count, not a purchase (an expense is at least 1 piastre).
  if (total < 1) throw new DeskError('out_of_range', 'total');
  const product = await getProduct(ctx.store, input.productId);
  if (product === null) throw new DeskError('not_found', 'productId');

  const stamp = await stampOf(ctx, await loadSettings(ctx.store));
  const stored = await storedRow(ctx.store, 'products', product.id);
  const expenseId = ctx.newId();
  await ctx.store.write([
    { table: 'stock_moves', action: 'insert', row: { id: ctx.newId(), staff_id: actor.staff.id, product_id: product.id, qty, kind: 'purchase', unit_cost: unitCost, sale_id: null } },
    {
      table: 'expenses',
      action: 'insert',
      row: {
        id: expenseId,
        staff_id: actor.staff.id,
        category: STOCK_PURCHASE,
        amount: total,
        kind: 'expense',
        void_of: null,
        paid_from_drawer: input.fromDrawer ? 1 : 0,
        note: `${product.name} × ${String(qty)}`,
        cash_session_id: stamp.cash_session_id,
        business_date: stamp.business_date,
      },
    },
    // The last cost: the whole row is sent.
    {
      table: 'products',
      action: 'update',
      row: {
        ...(stored === null ? {} : { created_at: stored.created_at }),
        id: product.id,
        staff_id: actor.staff.id,
        name: product.name,
        barcode: product.barcode,
        price: product.price,
        cost: unitCost,
        low_stock_level: product.low_stock_level,
        active: product.active ? 1 : 0,
        updated_at: ctx.clock(),
      },
    },
  ]);
  return { expenseId, total };
}
