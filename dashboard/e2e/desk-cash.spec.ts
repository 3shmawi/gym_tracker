import type { Page } from '@playwright/test';
import { dk, expect, openDesk, OWNER_PIN, signInReady, test, type Lang } from './fixtures/desk';

interface ShiftPrinted {
  /** The report text at the moment of printing. */
  text: string;
}

declare global {
  interface Window {
    __reports: ShiftPrinted[];
  }
}

/** Replaces window.print: it records the shift report the page holds; `afterprint` is fired by the test. */
async function stubPrint(page: Page): Promise<void> {
  await page.addInitScript(() => {
    window.__reports = [];
    window.print = () => {
      window.__reports.push({ text: document.querySelector('.dk-print .dk-shiftrep')?.textContent ?? '' });
    };
  });
}

const money = (lang: Lang, amount: string): string =>
  lang === 'ar' ? `\u2068${dk(lang, 'dk.money', { amount: `\u2066${amount}\u2069` })}\u2069` : dk(lang, 'dk.money', { amount });

for (const lang of ['ar', 'en'] as const) {
  test.describe(`desk cash (${lang})`, () => {
    test('open a shift, sell for cash, collect a debt, spend from the drawer, close short with a note, print', async ({ page, desk }) => {
      await desk.seed();
      await desk.member('Mona Said', { start: -31, pay: 50_000 });
      await stubPrint(page);
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);

      // No shift yet: the banner says so, and takes us to the Cash page.
      const banner = page.locator('[data-banner="no_shift"]');
      await expect(banner).toContainText(dk(lang, 'dk.banner.noShift.title'));
      await banner.getByRole('button', { name: dk(lang, 'dk.banner.noShift.action') }).click();
      await expect(page.getByRole('heading', { level: 1 })).toContainText(dk(lang, 'dk.cash.title').split(' ')[0] ?? '');
      await page.getByRole('button', { name: dk(lang, 'dk.cash.open'), exact: true }).click();
      const open = page.getByRole('dialog', { name: dk(lang, 'dk.cash.open.title') });
      await expect(open).toBeVisible();
      await open.getByLabel(dk(lang, 'dk.cash.open.float')).fill('100');
      await page.keyboard.press('Enter');
      await expect(open).toBeHidden();
      await expect(page.locator('[data-testid="cash-expected"]')).toContainText('100');

      // A renewal paid 200 of 500 in cash.
      await page.getByRole('button', { name: dk(lang, 'dk.nav.members') }).click();
      await expect(banner).toBeHidden();
      await page.getByRole('button', { name: new RegExp(dk(lang, 'dk.mp.sell.renew')) }).click();
      await page.getByLabel(dk(lang, 'dk.sub.paidNow')).fill('200');
      await page.keyboard.press('Control+Enter');
      await expect(page.locator('.dk-notice')).toBeVisible();
      await expect(page.locator('.dk-panel .dk-stats .debt')).toContainText(money(lang, '300'));

      // Collect 100 of the debt (cash is the default method).
      await page.getByRole('tab', { name: dk(lang, 'dk.mp.tab.payments') }).click();
      await page.getByRole('button', { name: dk(lang, 'dk.mp.collect'), exact: true }).click();
      const collect = page.getByRole('dialog', { name: dk(lang, 'dk.collect.title') });
      await expect(collect).toBeVisible();
      await expect(collect.getByLabel(dk(lang, 'dk.collect.amount'))).toHaveValue('300');
      await collect.getByLabel(dk(lang, 'dk.collect.amount')).fill('100');
      await page.keyboard.press('Enter');
      await expect(collect).toBeHidden();
      await expect(page.locator('.dk-debt-bar')).toContainText(money(lang, '200'));

      // A 30 EGP expense from the drawer.
      await page.getByRole('button', { name: dk(lang, 'dk.nav.expenses') }).click();
      await page.getByLabel(dk(lang, 'dk.exp.f.amount')).fill('30');
      await page.getByRole('button', { name: dk(lang, 'dk.exp.f.submit') }).click();
      await expect(page.locator('.dk-table.exp tbody tr')).toHaveCount(1);

      // The Cash page: 100 + 200 + 100 - 30.
      await page.getByRole('button', { name: dk(lang, 'dk.nav.cash') }).click();
      await expect(page.locator('[data-testid="cash-expected"]')).toContainText('370');
      await expect(page.locator('.dk-cash-lines')).toContainText(dk(lang, 'dk.cash.subs', { n: 1 }));
      await expect(page.locator('.dk-cash-lines')).toContainText(dk(lang, 'dk.cash.collections', { n: 1 }));
      await expect(page.locator('.dk-cash-lines')).toContainText(dk(lang, 'dk.cash.expenses', { n: 1 }));

      // Count 300: 70 short, over the 50 EGP alert; a note is needed.
      await page.getByLabel(dk(lang, 'dk.cash.count.label')).fill('300');
      await expect(page.locator('.dk-diff.short')).toContainText(dk(lang, 'dk.cash.diff.short', { amount: money(lang, '70') }));
      await expect(page.locator('.dk-diff.short')).toContainText(dk(lang, 'dk.cash.diff.alert', { limit: money(lang, '50') }));
      await page.getByRole('button', { name: dk(lang, 'dk.cash.close') }).click();
      await expect(page.getByRole('alert')).toContainText(dk(lang, 'dk.cash.noteRequired'));
      await page.getByLabel(dk(lang, 'dk.cash.note.label')).fill('coins missing');
      await page.getByRole('button', { name: dk(lang, 'dk.cash.close') }).click();

      await page.waitForFunction(() => window.__reports.length === 1);
      const [printed] = await page.evaluate(() => window.__reports);
      expect(printed?.text).toContain('Iron Gym');
      expect(printed?.text).toContain('coins missing');
      expect(printed?.text).toContain('370');
      expect(printed?.text).toContain('300');
      // In print media only the report is shown; it goes away on afterprint.
      await page.emulateMedia({ media: 'print' });
      expect(await page.evaluate(() => Array.from(document.body.children).filter((el) => getComputedStyle(el).display !== 'none').map((el) => el.className))).toEqual(['dk-print-host']);
      await page.emulateMedia({ media: null });
      await page.evaluate(() => window.dispatchEvent(new Event('afterprint')));
      await expect(page.locator('.dk-print')).toHaveCount(0);

      // Closed: no shift again, and the past shifts table has the row with its flag.
      await expect(page.locator('.dk-cash-none')).toBeVisible();
      const row = page.locator('.dk-table.cash tbody tr');
      await expect(row).toHaveCount(1);
      await expect(row.locator('.dk-flag')).toBeVisible();
      await expect(row).toContainText('370');
      await expect(row).toContainText('−70');

      expect(await desk.db.query("SELECT counted, expected, note FROM cash_session_events WHERE kind = 'closed'")).toEqual([{ counted: 30_000, expected: 37_000, note: 'coins missing' }]);
      // Everything of the shift carries its id and day.
      const stamped = await desk.db.query<{ n: number }>("SELECT count(*) AS n FROM payments WHERE cash_session_id IS NOT NULL");
      expect(stamped[0]?.n).toBe(2);
      // A local copy was made at the close.
      expect(desk.backup.copies.size).toBeGreaterThanOrEqual(1);
    });

    test('Esc cancels the open-shift dialog', async ({ page, desk }) => {
      await desk.seed();
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.cash') }).click();
      await page.getByRole('button', { name: dk(lang, 'dk.cash.open'), exact: true }).click();
      const open = page.getByRole('dialog', { name: dk(lang, 'dk.cash.open.title') });
      await expect(open).toBeVisible();
      await page.keyboard.press('Escape');
      await expect(open).toBeHidden();
      expect(await desk.db.query('SELECT id FROM cash_session_events')).toEqual([]);
    });
  });
}
