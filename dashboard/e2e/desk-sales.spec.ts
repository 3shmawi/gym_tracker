import type { Page } from '@playwright/test';
import { dk, expect, openDesk, OWNER_PIN, signInReady, test, type Lang } from './fixtures/desk';

interface Printed {
  /** The receipt text at the moment of printing. */
  text: string;
}

declare global {
  interface Window {
    __receipts: Printed[];
  }
}

/** Replaces window.print: it records the receipt the page holds; `afterprint` is fired by the test. */
async function stubPrint(page: Page): Promise<void> {
  await page.addInitScript(() => {
    window.__receipts = [];
    window.print = () => {
      window.__receipts.push({ text: document.querySelector('.dk-print .dk-receipt')?.textContent ?? '' });
    };
  });
}

const money = (lang: Lang, amount: string): string =>
  lang === 'ar' ? `\u2068${dk(lang, 'dk.money', { amount: `\u2066${amount}\u2069` })}\u2069` : dk(lang, 'dk.money', { amount });

for (const lang of ['ar', 'en'] as const) {
  test.describe(`desk sales (${lang})`, () => {
    test('add a product, buy stock, open a shift, sell 2 by barcode for cash, see it on Cash, void it, stock is back', async ({ page, desk }) => {
      await desk.seed();
      await stubPrint(page);
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);

      // Settings: the owner adds a product.
      await page.getByRole('button', { name: dk(lang, 'dk.nav.settings') }).click();
      await page.getByRole('button', { name: dk(lang, 'dk.set.prod.add') }).click();
      const form = page.getByRole('dialog', { name: dk(lang, 'dk.set.prod.new') });
      await expect(form).toBeVisible();
      await form.getByLabel(dk(lang, 'dk.set.prod.name'), { exact: true }).fill('Water 1.5 L');
      await form.getByLabel(dk(lang, 'dk.set.prod.barcodeField')).fill('6221234');
      await form.getByLabel(dk(lang, 'dk.set.prod.priceField')).fill('10');
      await form.getByLabel(dk(lang, 'dk.set.prod.lowField')).fill('5');
      await page.keyboard.press('Enter');
      await expect(form).toBeHidden();
      await expect(page.locator('#dk-set-products tbody tr')).toHaveCount(1);
      await expect(page.locator('#dk-set-products tbody tr')).toContainText('6221234');

      // Expenses: buy 60 at 4 EGP (240) from the drawer.
      await page.getByRole('button', { name: dk(lang, 'dk.nav.expenses') }).click();
      await page.getByLabel(dk(lang, 'dk.pur.product')).selectOption({ label: 'Water 1.5 L' });
      await page.getByLabel(dk(lang, 'dk.pur.qty')).fill('60');
      await page.getByLabel(dk(lang, 'dk.pur.unit')).fill('4');
      await expect(page.locator('.dk-pur-foot b')).toHaveText(dk(lang, 'dk.money', { amount: '240' }));
      await page.getByRole('button', { name: dk(lang, 'dk.pur.submit') }).click();
      await expect(page.locator('.dk-notice').last()).toContainText(dk(lang, 'dk.pur.recorded'));
      await expect(page.locator('.dk-table.exp tbody tr')).toHaveCount(1);
      await expect(page.locator('.dk-table.exp tbody tr')).toContainText('Water 1.5 L');

      // A shift with 100 in the drawer; then the cashier.
      await desk.shift(10_000);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.sales') }).click();
      await expect(page.locator('.dk-tile')).toContainText(dk(lang, 'dk.sale.stock.in', { n: 60 }));
      const scan = page.locator('input[data-scan]');
      await expect(scan).toBeFocused();
      await scan.fill('6221234');
      await page.keyboard.press('Enter');
      // The same code typed with Arabic-Indic digits (an Arabic keyboard) is still found.
      await scan.fill('٦٢٢١٢٣٤');
      await page.keyboard.press('Enter');
      await expect(page.locator('.dk-bill-lines li')).toHaveCount(1);
      await expect(page.locator('.dk-bill-sums .grand dd')).toHaveText(dk(lang, 'dk.money', { amount: '20' }));
      await page.locator('.dk-pay-grid').getByRole('button', { name: new RegExp(`^${dk(lang, 'dk.sale.pay.cash')}`) }).click();
      await expect(page.locator('.dk-notice').last()).toContainText(dk(lang, 'dk.sale.done', { total: money(lang, '20') }));
      await expect(page.locator('.dk-bill-lines')).toHaveCount(0);
      await expect(page.locator('.dk-tile')).toContainText(dk(lang, 'dk.sale.stock.in', { n: 58 }));
      await expect(page.locator('.dk-last-sale')).toContainText(dk(lang, 'dk.money', { amount: '20' }));

      // The receipt goes to the printer (narrow page), and away on afterprint.
      await page.locator('.dk-last-sale').getByRole('button', { name: dk(lang, 'dk.sale.print') }).click();
      await page.waitForFunction(() => window.__receipts.length === 1);
      const [receipt] = await page.evaluate(() => window.__receipts);
      expect(receipt?.text).toContain('Water 1.5 L');
      expect(receipt?.text).toContain('20');
      await page.evaluate(() => window.dispatchEvent(new Event('afterprint')));
      await expect(page.locator('.dk-print')).toHaveCount(0);

      // The Cash page: 100 float + 20 sale - 240 purchase (the purchase was before the shift: no drawer row).
      await page.getByRole('button', { name: dk(lang, 'dk.nav.cash'), exact: true }).click();
      await expect(page.locator('.dk-cash-lines')).toContainText(dk(lang, 'dk.cash.sales', { n: 1 }));
      await expect(page.locator('[data-testid="cash-expected"]')).toContainText('120');

      // Void the last sale: the stock is back, and the refund is on the Cash page.
      await page.getByRole('button', { name: dk(lang, 'dk.nav.sales') }).click();
      await page.locator('.dk-last-sale').getByRole('button', { name: dk(lang, 'dk.sale.void') }).click();
      const voiding = page.getByRole('dialog', { name: dk(lang, 'dk.sale.void.title') });
      await expect(voiding).toBeVisible();
      await voiding.getByLabel(dk(lang, 'dk.sale.void.reason')).fill('wrong item');
      await page.keyboard.press('Enter');
      await expect(voiding).toBeHidden();
      await expect(page.locator('.dk-tile')).toContainText(dk(lang, 'dk.sale.stock.in', { n: 60 }));
      await expect(page.locator('.dk-last-sale')).toContainText(dk(lang, 'dk.sale.last.none'));
      await page.getByRole('button', { name: dk(lang, 'dk.nav.cash'), exact: true }).click();
      await expect(page.locator('[data-testid="cash-expected"]')).toContainText('100');

      expect(await desk.db.query("SELECT kind, amount, method FROM payments ORDER BY created_at, rowid")).toEqual([
        { kind: 'payment', amount: 2_000, method: 'cash' },
        { kind: 'refund', amount: 2_000, method: 'cash' },
      ]);
    });

    test('a credit sale to a member shows as debt in the panel; collecting it clears the debt', async ({ page, desk }) => {
      await desk.seed();
      await desk.member('Mona Said');
      const bar = await desk.product('Protein Bar', 4_500, { barcode: 'BAR1' });
      await desk.stock(bar, 20);
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.sales') }).click();

      // Credit needs a customer: the message and the picker.
      await page.locator('.dk-tile').click();
      await page.getByRole('button', { name: dk(lang, 'dk.sale.pay.credit') }).click();
      const picker = page.getByRole('dialog', { name: dk(lang, 'dk.sale.picker.title') });
      await expect(picker).toBeVisible();
      await expect(page.getByRole('alert').first()).toContainText(dk(lang, 'dk.err.customer_required'));
      await picker.getByLabel(dk(lang, 'dk.sale.picker.label')).fill('Mona');
      await picker.getByRole('button', { name: /Mona Said/ }).click();
      await expect(picker).toBeHidden();
      await expect(page.locator('.dk-bill-head')).toContainText('Mona Said');
      await page.getByRole('button', { name: dk(lang, 'dk.sale.pay.credit') }).click();
      await expect(page.locator('.dk-notice')).toBeVisible();

      // The member panel: the debt, the credit sale, and Collect.
      await page.getByRole('button', { name: dk(lang, 'dk.nav.members') }).click();
      await page.getByRole('tab', { name: dk(lang, 'dk.mp.tab.payments') }).click();
      await expect(page.locator('.dk-debt-bar')).toContainText(money(lang, '45'));
      await expect(page.locator('#dk-mp-body')).toContainText(dk(lang, 'dk.mp.creditSale'));
      await page.getByRole('button', { name: dk(lang, 'dk.mp.collect'), exact: true }).click();
      const collect = page.getByRole('dialog', { name: dk(lang, 'dk.collect.title') });
      await expect(collect).toBeVisible();
      await expect(collect.getByLabel(dk(lang, 'dk.collect.amount'))).toHaveValue('45');
      await page.keyboard.press('Enter');
      await expect(collect).toBeHidden();
      await expect(page.locator('.dk-debt-bar')).toHaveCount(0);
      expect(await desk.db.query("SELECT amount, sale_id IS NOT NULL AS for_sale FROM payments")).toEqual([{ amount: 4_500, for_sale: 1 }]);
    });
  });
}

test.describe('desk text fields, Arabic page', () => {
  test('an empty search field is right-to-left, typed Latin text is left-to-right', async ({ page, desk }) => {
    await desk.seed();
    await openDesk(page, desk, 'ar');
    await signInReady(page, 'Owner', OWNER_PIN);
    await page.getByRole('button', { name: dk('ar', 'dk.nav.sales') }).click();
    const field = page.locator('.dk-top input[type=search]').first();
    const direction = (): Promise<string> => field.evaluate((el) => getComputedStyle(el).direction);
    await expect(field).toBeVisible();
    expect(await direction()).toBe('rtl');
    await field.fill('soda');
    expect(await direction()).toBe('ltr');
    await field.fill('');
    expect(await direction()).toBe('rtl');
  });
});
