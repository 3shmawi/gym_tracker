// W3b screens: the cashier (Sales), products in Settings, and the stock purchase
// card on Expenses. Driven through the whole desk (DeskApp), with the real
// in-memory desk data underneath.
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { act } from 'preact/test-utils';
import { DeskApp } from '../src/desk/DeskApp';
import { openShift } from '../src/desksync/cash';
import { addProduct, adjustStock, getProduct, listProducts } from '../src/desksync/products';
import { sellProducts } from '../src/desksync/sales';
import { saveSettings } from '../src/desksync/settings';
import { ANA, ANA_PIN, addMember, button, click, ctxFor, fill, makeRig, mount, OWNER, OWNER_PIN, press, q, root, rowsOf, settle, show, signIn, text, unmount, type Rig } from './deskHarness';

beforeEach(() => {
  mount();
  vi.useFakeTimers({ toFake: ['Date', 'setInterval', 'clearInterval'] });
  window.location.hash = '';
});
afterEach(() => {
  unmount();
  vi.useRealTimers();
  vi.restoreAllMocks();
  document.querySelectorAll('.dk-print-host').forEach((el) => {
    el.remove();
  });
});

const owner = { id: OWNER, name: 'Owner', role: 'owner' as const, permissions: [], active: true };
const dialog = (): HTMLElement | null => Array.from(root().querySelectorAll<HTMLElement>('[role=dialog]')).at(-1) ?? null;
/** A payment button of the bill (the rail has a "Cash" button too). */
const payBtn = (label: string): HTMLButtonElement => {
  const found = Array.from(root().querySelectorAll<HTMLButtonElement>('.dk-pay-grid button')).find((b) => b.textContent.trim().startsWith(label));
  if (found === undefined) throw new Error(`no pay button ${label}`);
  return found;
};
const input = (selector: string): HTMLInputElement => q<HTMLInputElement>(selector);
/** Types the owner's PIN into the gate dialog and submits it. */
const ownerPin = async (): Promise<void> => {
  await fill(input('#dk-owner-pin'), OWNER_PIN);
  await submitDialog();
};
/** A product tile by the product's name. */
const tile = (name: string): HTMLButtonElement => {
  const found = Array.from(root().querySelectorAll<HTMLButtonElement>('.dk-tile')).find((b) => b.textContent.includes(name));
  if (found === undefined) throw new Error(`no tile ${name}`);
  return found;
};
const printed = (): Promise<void> => act(() => new Promise<void>((resolve) => setTimeout(resolve, 100)));
const submitDialog = async (): Promise<void> => {
  await act(() => {
    Array.from(root().querySelectorAll<HTMLFormElement>('[role=dialog] form')).at(-1)?.requestSubmit();
  });
  await settle();
};

async function boot(rig: Rig, as: 'Owner' | 'Ana' = 'Owner', lang: 'en' | 'ar' = 'en'): Promise<void> {
  await show(<DeskApp deps={rig.deps} />, lang);
  await signIn(as, as === 'Owner' ? OWNER_PIN : ANA_PIN);
}

async function toSales(rig: Rig, as: 'Owner' | 'Ana' = 'Owner', lang: 'en' | 'ar' = 'en'): Promise<void> {
  await boot(rig, as, lang);
  await click(button(lang === 'ar' ? 'الكاشير' : 'Sales'));
}

async function stocked(): Promise<{ rig: Rig; water: string; creatine: string }> {
  const rig = await makeRig();
  const ctx = ctxFor(rig);
  const actor = { staff: owner };
  const water = await addProduct(ctx, actor, { name: 'Water', barcode: '111', price: 1_000, cost: 600, low_stock_level: 5 });
  const creatine = await addProduct(ctx, actor, { name: 'Creatine', barcode: '222', price: 85_000 });
  await adjustStock(ctx, actor, water, 48);
  await adjustStock(ctx, actor, creatine, 4);
  return { rig, water, creatine };
}

/** Scans a code: text in the field, then Enter (a scanner). */
async function scanCode(code: string): Promise<void> {
  const field = input('input[data-scan]');
  await fill(field, code);
  await act(() => {
    field.form?.requestSubmit();
  });
  await settle();
}

const total = (): string => q('.dk-bill-sums .grand dd').textContent;
const billLines = (): string[] => Array.from(root().querySelectorAll('.dk-bill-lines li')).map((li) => li.textContent);

describe('the Cashier page', () => {
  it('with no products offers the owner a way to Settings, and tells staff to ask the owner', async () => {
    const rig = await makeRig();
    await toSales(rig);
    expect(text()).toContain('No products yet');
    await click(button('Add products in Settings'));
    expect(q('h1').textContent).toBe('Settings');
    unmount();
    mount();
    const second = await makeRig();
    await toSales(second, 'Ana');
    expect(text()).toContain('Ask the owner to add products in Settings.');
    expect(root().querySelector('.dk-sales .btn.pri')).toBeNull();
  });

  it('shows the grid with stock texts, and the scan field has the cursor', async () => {
    const { rig, water } = await stocked();
    await adjustStock(ctxFor(rig), { staff: owner }, water, 4);
    await toSales(rig);
    expect(document.activeElement).toBe(input('input[data-scan]'));
    const tiles = Array.from(root().querySelectorAll('.dk-tile')).map((t) => t.textContent);
    expect(tiles.some((t) => t.includes('Water') && t.includes('Only 4'))).toBe(true);
    expect(tiles.some((t) => t.includes('Creatine') && t.includes('4 in stock'))).toBe(true);
    expect(text()).toContain('Pick a product or scan a barcode');
    expect(root().querySelector('.dk-bill-sums')).toBeNull();
    // Last sale line: none yet.
    expect(text()).toContain('No sale yet today.');
  });

  it('scanning a barcode adds one; the same code again adds another; + and − change it; Delete removes the line', async () => {
    const { rig } = await stocked();
    await toSales(rig);
    await scanCode('111');
    expect(billLines()[0]).toContain('Water');
    expect(input('input[data-scan]').value).toBe('');
    await scanCode('111');
    expect(billLines()[0]).toContain('10 EGP × 2');
    expect(total()).toBe('20 EGP');
    await click(button('One more: Water'));
    expect(total()).toBe('30 EGP');
    await click(button('One less: Water'));
    await click(button('One less: Water'));
    expect(billLines()[0]).toContain('10 EGP × 1');
    await click(button('One less: Water'));
    expect(root().querySelector('.dk-bill-lines')).toBeNull();
    await scanCode('222');
    await press('Delete', q('.dk-bill-lines li button'));
    expect(root().querySelector('.dk-bill-lines')).toBeNull();
  });

  it('an unknown barcode shows a short message; text filters the grid; Esc clears the search', async () => {
    const { rig } = await stocked();
    await toSales(rig);
    await scanCode('999999');
    expect(q('.dk-sales-main [role=alert]').textContent).toBe('No product has that barcode.');
    expect(root().querySelector('.dk-bill-lines')).toBeNull();
    await fill(input('input[data-scan]'), 'creat');
    expect(root().querySelectorAll('.dk-tile')).toHaveLength(1);
    expect(root().querySelector('[role=alert]')).toBeNull();
    await press('Escape', input('input[data-scan]'));
    expect(input('input[data-scan]').value).toBe('');
    expect(root().querySelectorAll('.dk-tile')).toHaveLength(2);
  });

  it('clicking a tile adds it; F9 sells for cash, clears the bill and notes the sale', async () => {
    const { rig, water, creatine } = await stocked();
    await openShift(ctxFor(rig), { staff: owner }, 0);
    await toSales(rig);
    await click(tile('Water'));
    await click(tile('Water'));
    await click(tile('Creatine'));
    expect(total()).toBe('870 EGP');
    await fill(input('#dk-sale-discount'), '20');
    expect(total()).toBe('850 EGP');
    await press('F9');
    expect(root().querySelector('.dk-bill-lines')).toBeNull();
    expect(q('.dk-notice').textContent).toContain('Sale recorded: 850 EGP.');
    expect(await rowsOf(rig, 'SELECT method, amount FROM payments')).toEqual([{ method: 'cash', amount: 85_000 }]);
    expect((await getProduct(rig.store, water))?.stock).toBe(46);
    expect((await getProduct(rig.store, creatine))?.stock).toBe(3);
    expect(text()).toMatch(/Last sale · .* · 850 EGP/);
    expect(root().querySelector('.dk-bill-sums')).toBeNull();
  });

  it('shows the exact shortfall under a line and asks the owner PIN once for a sale over the count', async () => {
    const { rig, creatine } = await stocked();
    await toSales(rig, 'Ana');
    for (let i = 0; i < 4; i += 1) await scanCode('222');
    expect(root().querySelector('.dk-line-short')).toBeNull();
    await scanCode('222');
    await scanCode('222');
    expect(q('.dk-line-short').textContent).toBe('Only 4 Creatine in stock — 2 short');
    await click(payBtn('Cash'));
    expect(dialog()?.textContent).toContain('Sell more than in stock');
    expect(dialog()?.textContent).toContain('Only 4 Creatine in stock — 2 short');
    // Cancelled: nothing sold, the warning stays.
    await click(button('Cancel'));
    expect(await rowsOf(rig, 'SELECT id FROM sales')).toHaveLength(0);
    expect(root().querySelector('.dk-line-short')).not.toBeNull();
    await click(payBtn('Cash'));
    await ownerPin();
    expect(dialog()).toBeNull();
    expect(await rowsOf(rig, 'SELECT id FROM sales')).toHaveLength(1);
    expect((await getProduct(rig.store, creatine))?.stock).toBe(-2);
  });

  it('an out-of-stock product says so, and a product below zero reads "n short" on its tile', async () => {
    const { rig, creatine } = await stocked();
    await sellProducts(ctxFor(rig), { staff: owner }, { lines: [{ productId: creatine, qty: 5 }], discount: 0, method: 'card' });
    await toSales(rig);
    expect(tile('Creatine').textContent).toContain('1 short');
    expect(tile('Creatine').textContent).not.toContain('-1');
    await scanCode('222');
    expect(q('.dk-line-short').textContent).toBe('Creatine is out of stock — 1 short');
  });

  it('refuses a discount above the total on screen and pays nothing', async () => {
    const { rig } = await stocked();
    await toSales(rig);
    await scanCode('111');
    await fill(input('#dk-sale-discount'), '11');
    expect(q('#dk-sale-discount-err').textContent).toBe('This value is out of range.');
    expect(total()).toBe('—');
    expect(payBtn('Cash').disabled).toBe(true);
    await fill(input('#dk-sale-discount'), 'abc');
    expect(q('#dk-sale-discount-err').textContent).toBe('This value is not valid.');
    expect(await rowsOf(rig, 'SELECT id FROM sales')).toHaveLength(0);
  });

  it('pays by card; credit without a customer shows the message and opens the picker; with one it records a debt', async () => {
    const { rig } = await stocked();
    const member = await addMember(rig, 'Mona Hassan');
    await toSales(rig);
    await scanCode('111');
    await click(payBtn('Card'));
    expect(await rowsOf(rig, 'SELECT method FROM payments')).toEqual([{ method: 'card' }]);

    await scanCode('222');
    await click(payBtn('On credit'));
    expect(q('.dk-sales-main [role=alert], .dk-bill [role=alert]').textContent).toContain('Pick the customer first');
    expect(dialog()?.textContent).toContain('Pick the customer');
    await fill(input('#dk-pick-q'), 'Mona');
    await click(button('Mona Hassan'));
    expect(dialog()).toBeNull();
    expect(text()).toContain('+ Customer: Mona Hassan');
    await click(payBtn('On credit'));
    const sales = await rowsOf(rig, 'SELECT customer_id, on_credit FROM sales ORDER BY rowid');
    expect(sales[1]).toEqual({ customer_id: member.id, on_credit: 1 });
    expect(await rowsOf(rig, 'SELECT id FROM payments')).toHaveLength(1);
    // The customer is cleared for the next sale.
    expect(text()).not.toContain('+ Customer: Mona');
  });

  it('removes the customer with its button', async () => {
    const { rig } = await stocked();
    await addMember(rig, 'Mona Hassan');
    await toSales(rig);
    await click(button('+ Customer'));
    await click(button('Mona Hassan'));
    expect(text()).toContain('+ Customer: Mona Hassan');
    await click(button('Remove the customer'));
    expect(text()).not.toContain('Mona Hassan');
  });

  it('staff with only `sell` pays cash directly; a discount over the limit asks for the owner PIN once', async () => {
    const { rig } = await stocked();
    await toSales(rig, 'Ana');
    await scanCode('222');
    await fill(input('#dk-sale-discount'), '200');
    await click(payBtn('Cash'));
    expect(dialog()?.textContent).toContain('A sale discount above the limit');
    await ownerPin();
    expect(dialog()).toBeNull();
    expect(await rowsOf(rig, 'SELECT amount FROM payments')).toEqual([{ amount: 65_000 }]);
    // Ana's own sale below the limit needs no PIN.
    await scanCode('111');
    await click(payBtn('Cash'));
    expect(dialog()).toBeNull();
    expect(await rowsOf(rig, 'SELECT id FROM sales')).toHaveLength(2);
    expect(ANA).toBeTruthy();
  });

  it('voids the last sale with a reason (owner gate for staff without `void`), and the stock comes back', async () => {
    const { rig, water } = await stocked();
    await toSales(rig, 'Ana');
    await scanCode('111');
    await click(payBtn('Cash'));
    expect((await getProduct(rig.store, water))?.stock).toBe(47);
    await click(button('Void sale'));
    // Ana has no `void` permission: the owner PIN first.
    expect(dialog()?.textContent).toContain('Voiding a sale');
    await ownerPin();
    expect(dialog()?.textContent).toContain('Void the last sale?');
    await submitDialog();
    expect(dialog()?.textContent).toContain('required');
    await fill(input('#dk-action-reason'), 'customer changed his mind');
    await submitDialog();
    expect(dialog()).toBeNull();
    expect((await getProduct(rig.store, water))?.stock).toBe(48);
    expect(await rowsOf(rig, `SELECT kind, amount FROM payments ORDER BY rowid`)).toEqual([{ kind: 'payment', amount: 1_000 }, { kind: 'refund', amount: 1_000 }]);
    expect(text()).toContain('No sale yet today.');
    expect(Array.from(root().querySelectorAll('.dk-notice')).map((n) => n.textContent).join(' ')).toContain('Sale voided.');
  });

  it('prints a narrow receipt for the last sale: header, lines, total, method, first name; no customer details', async () => {
    const { rig } = await stocked();
    await saveSettings(ctxFor(rig), { staff: owner }, { receipt_header: 'Iron Gym · Cairo' });
    const member = await addMember(rig, 'Mona Hassan', { phone: '01012345678' });
    expect(member.id).toBeTruthy();
    const spy = vi.spyOn(rig.deps, 'print');
    await toSales(rig);
    await scanCode('111');
    await scanCode('111');
    await click(button('+ Customer'));
    await click(button('Mona Hassan'));
    await click(payBtn('Cash'));
    await click(button('Print receipt'));
    await printed();
    expect(spy).toHaveBeenCalledTimes(1);
    const host = document.querySelector('.dk-print-host');
    expect(host?.textContent).toContain('Iron Gym · Cairo');
    expect(host?.textContent).toContain('Water');
    expect(host?.textContent).toContain('10 × 2');
    expect(host?.textContent).toContain('Served by Owner');
    expect(host?.textContent).toContain('Cash');
    expect(host?.textContent).not.toContain('01012345678');
    expect(host?.textContent).not.toContain('Mona');
    window.dispatchEvent(new Event('afterprint'));
    await settle();
    expect(document.querySelector('.dk-print-host')).toBeNull();
  });

  it('reads Arabic: the rail, the title and the stock words', async () => {
    const { rig } = await stocked();
    await toSales(rig, 'Owner', 'ar');
    expect(q('h1').textContent).toBe('الكاشير');
    expect(text()).toContain('في المخزن');
    expect(text()).toContain('الفاتورة');
    expect(q('.dk-sale-scan input').getAttribute('placeholder')).toBe('امسح باركود المنتج أو اكتب اسمه');
  });

  it('shows "out" at zero or below and still sells it', async () => {
    const { rig, creatine } = await stocked();
    await adjustStock(ctxFor(rig), { staff: owner }, creatine, 0);
    await toSales(rig);
    expect(Array.from(root().querySelectorAll('.dk-tile')).some((t) => t.textContent.includes('Out'))).toBe(true);
    await scanCode('222');
    await click(payBtn('Cash'));
    expect((await getProduct(rig.store, creatine))?.stock).toBe(-1);
  });
});

describe('Settings, products', () => {
  const toSettings = async (rig: Rig, as: 'Owner' | 'Ana' = 'Owner'): Promise<void> => {
    await boot(rig, as);
    await click(button('Settings'));
  };

  it('adds a product (owner signed in), shows it in the table, and refuses a duplicate name', async () => {
    const rig = await makeRig();
    await toSettings(rig);
    await click(button('+ New product'));
    await fill(input('#dk-prf-name'), 'Protein Bar');
    await fill(input('#dk-prf-barcode'), '6221');
    await fill(input('#dk-prf-price'), '45');
    await fill(input('#dk-prf-cost'), '30.5');
    await fill(input('#dk-prf-low'), '5');
    await submitDialog();
    expect(dialog()).toBeNull();
    const row = (await listProducts(rig.store))[0];
    expect(row).toMatchObject({ name: 'Protein Bar', barcode: '6221', price: 4_500, cost: 3_050, low_stock_level: 5, active: true });
    expect(q('#dk-set-products table').textContent).toContain('Protein Bar');
    await click(button('+ New product'));
    await fill(input('#dk-prf-name'), 'protein bar');
    await fill(input('#dk-prf-price'), '10');
    await submitDialog();
    expect(q('#dk-prf-name-err').textContent).toContain('already used');
    expect(await listProducts(rig.store)).toHaveLength(1);
    // A bad price is caught in the form.
    await fill(input('#dk-prf-name'), 'Other');
    await fill(input('#dk-prf-price'), '');
    await submitDialog();
    expect(q('#dk-prf-price-err').textContent).toContain('required');
  });

  it('edits a product and switches it off', async () => {
    const { rig } = await stocked();
    await toSettings(rig);
    await click(button('Edit Water'));
    expect(input('#dk-prf-name').value).toBe('Water');
    expect(input('#dk-prf-price').value).toBe('10');
    await fill(input('#dk-prf-price'), '12');
    q<HTMLInputElement>('[role=dialog] input[type=checkbox]').click();
    await settle();
    await submitDialog();
    expect((await listProducts(rig.store)).find((p) => p.name === 'Water')).toMatchObject({ price: 1_200, active: false });
  });

  it('counts the stock: only the difference is written', async () => {
    const { rig, water } = await stocked();
    await toSettings(rig);
    await click(button('Count Water'));
    expect(dialog()?.textContent).toContain('The desk shows 48 in stock');
    await fill(input('#dk-action-number'), '40');
    await submitDialog();
    expect(dialog()).toBeNull();
    expect((await getProduct(rig.store, water))?.stock).toBe(40);
    expect(await rowsOf(rig, `SELECT qty FROM stock_moves WHERE kind = 'adjust' ORDER BY rowid`)).toEqual([{ qty: 48 }, { qty: 4 }, { qty: -8 }]);
    expect(q('.dk-notice').textContent).toContain('Stock count saved.');
    await click(button('Count Water'));
    await fill(input('#dk-action-number'), '40');
    await submitDialog();
    expect(Array.from(root().querySelectorAll('.dk-notice')).map((n) => n.textContent).join(' ')).toContain('nothing changed');
    await click(button('Count Water'));
    await fill(input('#dk-action-number'), '4x');
    await submitDialog();
    expect(dialog()?.textContent).toContain('not valid');
  });

  it('asks staff for the owner PIN before saving a product', async () => {
    const rig = await makeRig();
    await toSettings(rig, 'Ana');
    await click(button('+ New product'));
    await fill(input('#dk-prf-name'), 'Gum');
    await fill(input('#dk-prf-price'), '2');
    await submitDialog();
    expect(dialog()?.textContent).toContain('Changing settings');
    await ownerPin();
    expect((await listProducts(rig.store)).map((p) => p.name)).toEqual(['Gum']);
  });
});

describe('Expenses, buy stock', () => {
  const toExpenses = async (rig: Rig, as: 'Owner' | 'Ana' = 'Owner'): Promise<void> => {
    await boot(rig, as);
    await click(button('Expenses'));
  };

  it('an expense larger than the drawer shows the exact shortfall and needs the owner PIN (staff), not when smaller', async () => {
    const { rig } = await stocked();
    await openShift(ctxFor(rig), { staff: owner }, 20_000);
    await toExpenses(rig, 'Ana');
    await fill(input('#dk-exp-amount'), '100');
    expect(root().querySelector('.dk-exp-short')).toBeNull();
    await fill(input('#dk-exp-amount'), '250');
    expect(q('.dk-exp-short').textContent).toBe('The drawer has only 200 EGP — 50 EGP short');
    await act(() => {
      q<HTMLFormElement>('.dk-exp-form').requestSubmit();
    });
    await settle();
    expect(dialog()?.textContent).toContain('Expense larger than the drawer');
    await click(button('Cancel'));
    expect(await rowsOf(rig, 'SELECT id FROM expenses')).toHaveLength(0);
    await act(() => {
      q<HTMLFormElement>('.dk-exp-form').requestSubmit();
    });
    await settle();
    await ownerPin();
    expect(await rowsOf(rig, 'SELECT amount FROM expenses')).toEqual([{ amount: 25_000 }]);
    // The cash page now shows the negative expected amount with its warning.
    await click(button('Cash'));
    expect(q('[data-testid="cash-expected"]').textContent).toContain('-50');
    expect(q('[data-testid="cash-expected-negative"]').textContent).toContain('50 EGP more than the drawer held');
  });

  it('buys stock: more in stock, a stock purchase on the list, the last cost updated; voiding takes it back', async () => {
    const { rig, water } = await stocked();
    await openShift(ctxFor(rig), { staff: owner }, 100_000);
    await toExpenses(rig);
    expect(text()).toContain('Buy stock');
    expect(text()).toContain('Adds to the stock and records an expense at the same time.');
    q<HTMLSelectElement>('#dk-pur-product').value = water;
    await act(() => {
      q('#dk-pur-product').dispatchEvent(new Event('change', { bubbles: true }));
    });
    await fill(input('#dk-pur-qty'), '60');
    await fill(input('#dk-pur-unit'), '4');
    expect(q('.dk-pur-foot b').textContent).toBe('240 EGP');
    await click(button('Record the purchase'));
    expect(q('.dk-notice').textContent).toContain('Purchase recorded.');
    expect(await getProduct(rig.store, water)).toMatchObject({ stock: 108, cost: 400 });
    expect(await rowsOf(rig, `SELECT amount, note, paid_from_drawer FROM expenses WHERE category = 'stock_purchase'`)).toEqual([{ amount: 24_000, note: 'Water × 60', paid_from_drawer: 1 }]);
    expect(q('.dk-exp-main table').textContent).toContain('Water × 60');
    // Void: the dialog says the goods leave the stock.
    await click(button('Void: Water × 60'));
    expect(dialog()?.textContent).toContain('the goods leave the stock again');
    await fill(input('#dk-action-reason'), 'typed the wrong quantity');
    await submitDialog();
    expect((await getProduct(rig.store, water))?.stock).toBe(48);
  });

  it('refuses a free item with the stock-count message, and asks before an empty form', async () => {
    const { rig, water } = await stocked();
    await toExpenses(rig);
    await click(button('Record the purchase'));
    expect(q('.dk-pur [role=alert]').textContent).toBe('This is required.');
    q<HTMLSelectElement>('#dk-pur-product').value = water;
    await act(() => {
      q('#dk-pur-product').dispatchEvent(new Event('change', { bubbles: true }));
    });
    await fill(input('#dk-pur-qty'), '5');
    await fill(input('#dk-pur-unit'), '0');
    await click(button('Record the purchase'));
    expect(q('.dk-pur [role=alert]').textContent).toBe('A free item is a stock count, not a purchase.');
    expect((await getProduct(rig.store, water))?.stock).toBe(48);
  });

  it('with no products says to add some in Settings; staff without `stock` is asked for the owner PIN', async () => {
    const rig = await makeRig();
    await toExpenses(rig);
    expect(text()).toContain('Add products in Settings first.');
    unmount();
    mount();
    const { rig: second, water } = await stocked();
    await toExpenses(second, 'Ana');
    q<HTMLSelectElement>('#dk-pur-product').value = water;
    await act(() => {
      q('#dk-pur-product').dispatchEvent(new Event('change', { bubbles: true }));
    });
    await fill(input('#dk-pur-qty'), '2');
    await fill(input('#dk-pur-unit'), '3');
    await click(button('Record the purchase'));
    expect(dialog()?.textContent).toContain('Counting or buying stock');
    await press('Escape');
    expect((await getProduct(second.store, water))?.stock).toBe(48);
  });
});

describe('credit sales in the member panel', () => {
  it('lists a credit sale as owed (the debt line counts it), collecting clears it, and a void shows as voided', async () => {
    const { rig, water } = await stocked();
    const mona = await addMember(rig, 'Mona Hassan');
    const { sellProducts, voidSale } = await import('../src/desksync/sales');
    const ctx = ctxFor(rig);
    const sold = await sellProducts(ctx, { staff: owner }, { lines: [{ productId: water, qty: 5 }], discount: 0, method: 'credit', customerId: mona.id });
    await boot(rig);
    await click(button('Members'));
    await click(button('Payments'));
    expect(q('.dk-debt-bar').textContent).toContain('Debt: 50 EGP');
    expect(q('#dk-mp-body').textContent).toContain('Credit sale');
    await click(q<HTMLButtonElement>('.dk-debt-bar button'));
    await submitDialog();
    expect(root().querySelector('.dk-debt-bar')).toBeNull();
    expect(await rowsOf(rig, 'SELECT sale_id, subscription_id, amount FROM payments')).toEqual([{ sale_id: sold.saleId, subscription_id: null, amount: 5_000 }]);
    await voidSale(ctx, { staff: owner }, sold.saleId, 'oops');
    await click(button('Sales'));
    await click(button('Members'));
    await click(button('Payments'));
    expect(q('#dk-mp-body').textContent).toContain('Voided');
  });
});

describe('names keep the page direction (Arabic page, Latin name)', () => {
  it('the sales tile and the products table do not use dir=auto on the name containers', async () => {
    const { rig } = await stocked();
    await toSales(rig, 'Owner', 'ar');
    const tileName = tile('Water').querySelector('.dk-tile-name');
    expect(tileName?.getAttribute('dir')).toBeNull();
    expect(tileName?.querySelector('bdi')?.textContent).toBe('Water');
    expect(tile('Water').querySelector('svg')).not.toBeNull();
    await click(tile('Water'));
    expect(tile('Water').querySelector('.dk-tile-add')?.textContent).toBe('×1');
    expect(tile('Water').className).toContain('sel');
    // The visible name is the start of the accessible name (label in name), with the hints read around it.
    expect(tile('Water').textContent).toContain('أضف للفاتورة:');
    expect(tile('Water').textContent).toContain('في الفاتورة 1');
    expect(tile('Water').getAttribute('aria-label')).toBeNull();
    await click(button('الإعدادات'));
    const cells = Array.from(q('#dk-set-products table').querySelectorAll('th, td'));
    expect(cells.length).toBeGreaterThan(0);
    for (const cell of cells) expect(cell.closest('[dir="auto"]')).toBeNull();
    expect(q('#dk-set-products tbody th bdi').textContent).toMatch(/Water|Creatine/);
  });
});
