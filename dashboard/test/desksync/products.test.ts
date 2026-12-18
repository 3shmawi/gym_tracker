import { describe, expect, it } from 'vitest';
import { DeskError } from '../../src/desksync/errors';
import { addProduct, adjustStock, editProduct, findProductByBarcode, getProduct, listProducts } from '../../src/desksync/products';
import { DeskRuleError } from '../../src/desksync/store';
import { actorOf, expectValidChain, makeDesk, outboxCount, staffWith } from './deskHelpers';

const codeOf = async (p: Promise<unknown>): Promise<string> => {
  try {
    await p;
  } catch (error: unknown) {
    if (error instanceof DeskError || error instanceof DeskRuleError) return `${error.code}${error instanceof DeskError && error.field !== undefined ? `:${error.field}` : ''}`;
    throw error;
  }
  return 'none';
};

describe('addProduct / editProduct', () => {
  it('adds a product and sends the whole row on an edit, keeping created_at', async () => {
    const desk = await makeDesk();
    const id = await addProduct(desk.ctx, desk.owner, { name: '  Water   1.5 L ', barcode: ' 6221 ', price: 1_000, cost: 600, low_stock_level: 5 });
    const first = await desk.store.read<Record<string, unknown>>('SELECT * FROM products');
    expect(first[0]).toMatchObject({ id, name: 'Water 1.5 L', barcode: '6221', price: 1_000, cost: 600, low_stock_level: 5, active: 1 });
    desk.clock.now += 5_000;
    await editProduct(desk.ctx, desk.owner, id, { name: 'Water', barcode: '', price: 1_200, active: false });
    const after = await desk.store.read<Record<string, unknown>>('SELECT * FROM products');
    expect(after).toHaveLength(1);
    expect(after[0]).toMatchObject({ id, name: 'Water', barcode: null, price: 1_200, cost: null, low_stock_level: null, active: 0, created_at: first[0]?.created_at });
    const ops = await desk.store.read<{ action: string }>(`SELECT action FROM outbox WHERE "table" = 'products' ORDER BY seq`);
    expect(ops.map((o) => o.action)).toEqual(['insert', 'update']);
    await expectValidChain(desk);
  });

  it('is owner only (a staff member needs the owner PIN)', async () => {
    const desk = await makeDesk();
    const input = { name: 'Bar', price: 100 };
    expect(await codeOf(addProduct(desk.ctx, actorOf(staffWith('sell', 'stock')), input))).toBe('owner_needed');
    expect(await codeOf(addProduct(desk.ctx, actorOf(staffWith('sell'), true), input))).toBe('none');
  });

  it('refuses a duplicate name (any case, active products) and a duplicate barcode', async () => {
    const desk = await makeDesk();
    const a = await addProduct(desk.ctx, desk.owner, { name: 'Protein Bar', barcode: 'A1', price: 4_500 });
    expect(await codeOf(addProduct(desk.ctx, desk.owner, { name: 'protein bar', price: 1 }))).toBe('duplicate:name');
    expect(await codeOf(addProduct(desk.ctx, desk.owner, { name: 'Other', barcode: 'A1', price: 1 }))).toBe('duplicate:barcode');
    // An inactive product frees its name, not its barcode.
    await editProduct(desk.ctx, desk.owner, a, { name: 'Protein Bar', barcode: 'A1', price: 4_500, active: false });
    expect(await codeOf(addProduct(desk.ctx, desk.owner, { name: 'PROTEIN BAR', price: 1 }))).toBe('none');
    expect(await codeOf(addProduct(desk.ctx, desk.owner, { name: 'Third', barcode: 'A1', price: 1 }))).toBe('duplicate:barcode');
    // Saving a product again does not clash with itself.
    expect(await codeOf(editProduct(desk.ctx, desk.owner, a, { name: 'Protein Bar', barcode: 'A1', price: 5_000, active: false }))).toBe('none');
  });

  it('refuses hostile input and writes nothing', async () => {
    const desk = await makeDesk();
    const before = await outboxCount(desk);
    const ok = { name: 'Gum', price: 100 };
    expect(await codeOf(addProduct(desk.ctx, desk.owner, { ...ok, name: 'n'.repeat(1_000) }))).toBe('too_long:name');
    expect(await codeOf(addProduct(desk.ctx, desk.owner, { ...ok, name: '   ' }))).toBe('required:name');
    expect(await codeOf(addProduct(desk.ctx, desk.owner, { ...ok, name: 5 }))).toBe('invalid:name');
    for (const barcode of ['ab\ncd', 'a\u0000b', 'tab\there', 'ع123', '\u202eabc', 5]) expect(await codeOf(addProduct(desk.ctx, desk.owner, { ...ok, barcode }))).toBe('invalid:barcode');
    expect(await codeOf(addProduct(desk.ctx, desk.owner, { ...ok, barcode: 'x'.repeat(41) }))).toBe('too_long:barcode');
    for (const price of [-1, 1.5, 50_000_001, '5', null, undefined, Number.NaN]) expect(await codeOf(addProduct(desk.ctx, desk.owner, { ...ok, price }))).toMatch(/^(invalid|out_of_range):price$/);
    expect(await codeOf(addProduct(desk.ctx, desk.owner, { ...ok, cost: -1 }))).toBe('out_of_range:cost');
    expect(await codeOf(addProduct(desk.ctx, desk.owner, { ...ok, low_stock_level: 1_000_001 }))).toBe('out_of_range:low_stock_level');
    expect(await codeOf(addProduct(desk.ctx, desk.owner, { ...ok, active: 'yes' }))).toBe('invalid:active');
    expect(await codeOf(editProduct(desk.ctx, desk.owner, 'nope', ok))).toBe('not_found');
    expect(await outboxCount(desk)).toBe(before);
    expect(await codeOf(addProduct(desk.ctx, desk.owner, { name: "x'); DROP TABLE products;--", barcode: 'x'.repeat(40), price: 50_000_000 }))).toBe('none');
  });
});

describe('listProducts / findProductByBarcode / adjustStock', () => {
  it('sums the stock moves, flags low stock, and finds only active products by exact barcode', async () => {
    const desk = await makeDesk();
    const a = await addProduct(desk.ctx, desk.owner, { name: 'A', barcode: '111', price: 100, low_stock_level: 5 });
    const b = await addProduct(desk.ctx, desk.owner, { name: 'B', barcode: '222', price: 100 });
    const c = await addProduct(desk.ctx, desk.owner, { name: 'C', price: 100, active: true });
    await adjustStock(desk.ctx, desk.owner, a, 10);
    await adjustStock(desk.ctx, desk.owner, b, 3);
    await adjustStock(desk.ctx, desk.owner, a, 5);
    const all = await listProducts(desk.store);
    expect(all.map((p) => [p.name, p.stock, p.low])).toEqual([['A', 5, true], ['B', 3, false], ['C', 0, false]]);
    await adjustStock(desk.ctx, desk.owner, a, 6);
    expect((await getProduct(desk.store, a))?.low).toBe(false);
    await editProduct(desk.ctx, desk.owner, c, { name: 'C', price: 100, active: false });
    expect((await listProducts(desk.store, { activeOnly: true })).map((p) => p.name)).toEqual(['A', 'B']);
    expect((await findProductByBarcode(desk.store, '111'))?.id).toBe(a);
    expect(await findProductByBarcode(desk.store, '11')).toBeNull();
    expect(await findProductByBarcode(desk.store, '1111')).toBeNull();
    await editProduct(desk.ctx, desk.owner, b, { name: 'B', barcode: '222', price: 100, active: false });
    expect(await findProductByBarcode(desk.store, '222')).toBeNull();
  });

  it('writes only the difference as one adjust move, nothing when equal, and needs the stock permission', async () => {
    const desk = await makeDesk();
    const a = await addProduct(desk.ctx, desk.owner, { name: 'A', price: 100 });
    expect(await adjustStock(desk.ctx, desk.owner, a, 12)).toBe(12);
    expect(await adjustStock(desk.ctx, desk.owner, a, 12)).toBe(0);
    expect(await adjustStock(desk.ctx, desk.owner, a, 4, 'recount')).toBe(-8);
    const moves = await desk.store.read<Record<string, unknown>>('SELECT product_id, qty, kind, unit_cost, sale_id FROM stock_moves ORDER BY rowid');
    expect(moves).toEqual([
      { product_id: a, qty: 12, kind: 'adjust', unit_cost: null, sale_id: null },
      { product_id: a, qty: -8, kind: 'adjust', unit_cost: null, sale_id: null },
    ]);
    expect(await codeOf(adjustStock(desk.ctx, actorOf(staffWith('sell')), a, 1))).toBe('forbidden');
    expect(await codeOf(adjustStock(desk.ctx, actorOf(staffWith('stock')), a, 1))).toBe('none');
    for (const counted of [-1, 1.5, 1_000_001, '5', null]) expect(await codeOf(adjustStock(desk.ctx, desk.owner, a, counted))).toMatch(/^(invalid|out_of_range):counted$/);
    expect(await codeOf(adjustStock(desk.ctx, desk.owner, 'nope', 1))).toBe('not_found');
    expect(await codeOf(adjustStock(desk.ctx, desk.owner, a, 1, 'n'.repeat(500)))).toBe('too_long:note');
    await expectValidChain(desk);
  });
});

describe('findProductByBarcode with Arabic input', () => {
  it('finds a product from Arabic digits, any case, or a scanner on the Arabic layout', async () => {
    const desk = await makeDesk();
    await addProduct(desk.ctx, desk.owner, { name: 'Soda', barcode: '122', price: 1_500 });
    await addProduct(desk.ctx, desk.owner, { name: 'Bar', barcode: 'ab12', price: 500 });
    expect((await findProductByBarcode(desk.store, '١٢٢'))?.name).toBe('Soda');
    expect((await findProductByBarcode(desk.store, 'AB12'))?.name).toBe('Bar');
    expect((await findProductByBarcode(desk.store, 'شلا١٢'))?.name).toBe('Bar');
    expect(await findProductByBarcode(desk.store, '٩٩٩')).toBeNull();
    expect(await findProductByBarcode(desk.store, '')).toBeNull();
  });

  it('saves a barcode typed with Arabic digits as 0-9', async () => {
    const desk = await makeDesk();
    await addProduct(desk.ctx, desk.owner, { name: 'Water', barcode: '٦٢٢١', price: 1_000 });
    const rows = await desk.store.read<{ barcode: string }>('SELECT barcode FROM products');
    expect(rows[0]?.barcode).toBe('6221');
  });
});
