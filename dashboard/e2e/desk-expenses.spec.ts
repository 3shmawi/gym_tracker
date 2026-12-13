import { dk, expect, openDesk, OWNER_PIN, signInReady, test } from './fixtures/desk';

for (const lang of ['ar', 'en'] as const) {
  test.describe(`desk expenses (${lang})`, () => {
    test('record an expense, then void it with a reason', async ({ page, desk }) => {
      await desk.seed();
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.expenses') }).click();
      await expect(page.getByText(dk(lang, 'dk.exp.none.title'))).toBeVisible();

      await page.getByLabel(dk(lang, 'dk.exp.f.category')).selectOption('rent');
      await page.getByLabel(dk(lang, 'dk.exp.f.amount')).fill('8000');
      await page.getByLabel(dk(lang, 'dk.exp.f.note')).fill('December rent');
      await page.getByRole('button', { name: dk(lang, 'dk.exp.f.submit') }).click();
      const rows = page.locator('.dk-table.exp tbody tr');
      await expect(rows).toHaveCount(1);
      await expect(rows.first()).toContainText('December rent');
      await expect(rows.first()).toContainText(dk(lang, 'dk.exp.cat.rent'));
      await expect(page.locator('.dk-kpis')).toContainText(dk(lang, 'dk.money', { amount: '8,000' }));

      await page.getByRole('button', { name: `${dk(lang, 'dk.exp.void')}: December rent` }).click();
      const dialog = page.getByRole('dialog', { name: dk(lang, 'dk.exp.void.title') });
      await expect(dialog).toBeVisible();
      await dialog.getByLabel(dk(lang, 'dk.exp.void.reason')).fill('entered twice');
      await page.keyboard.press('Enter');
      await expect(dialog).toBeHidden();
      await expect(rows.first()).toContainText(dk(lang, 'dk.exp.voided'));
      await expect(rows.first().getByRole('button')).toHaveCount(0);
      await expect(page.locator('.dk-kpis')).toContainText(dk(lang, 'dk.money', { amount: '0' }));
      expect(await desk.db.query("SELECT kind, amount, note FROM expenses ORDER BY created_at, id")).toEqual([
        { kind: 'expense', amount: 800_000, note: 'December rent' },
        { kind: 'expense_void', amount: 800_000, note: 'entered twice' },
      ]);
    });

    test('the tabs and the empty state', async ({ page, desk }) => {
      await desk.seed();
      await desk.expense('cleaning', 6_000, { note: 'Soap' });
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.expenses') }).click();
      const today = page.locator('.seg').getByRole('button', { name: dk(lang, 'dk.exp.tab.today'), exact: true });
      await expect(today).toHaveAttribute('aria-pressed', 'true');
      await expect(page.locator('.dk-table.exp tbody tr')).toHaveCount(1);
      await page.locator('.seg').getByRole('button', { name: dk(lang, 'dk.exp.tab.week'), exact: true }).click();
      await expect(page.locator('.seg').getByRole('button', { name: dk(lang, 'dk.exp.tab.week'), exact: true })).toHaveAttribute('aria-pressed', 'true');
      await expect(page.locator('.dk-table.exp tbody tr')).toHaveCount(1);
      await page.locator('.seg').getByRole('button', { name: dk(lang, 'dk.exp.tab.month'), exact: true }).click();
      await expect(page.locator('.dk-table.exp tbody tr')).toHaveCount(1);
    });
  });
}
