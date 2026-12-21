import { ANA_PIN, dk, expect, openDesk, OWNER_PIN, signInAs, test } from './fixtures/desk';

for (const lang of ['ar', 'en'] as const) {
  test.describe(`desk help (${lang})`, () => {
    test('F1 opens the help, a typed action is found and Open goes to its page', async ({ page, desk }) => {
      await desk.seed();
      await openDesk(page, desk, lang);
      await signInAs(page, 'Owner', OWNER_PIN);
      await expect(page.locator('.dk-who')).toContainText(dk(lang, 'dk.sw.role.owner'));
      await page.keyboard.press('F1');
      const dialog = page.getByRole('dialog', { name: dk(lang, 'guide.title') });
      await expect(dialog).toBeVisible();
      await expect(dialog.getByLabel(dk(lang, 'guide.search.label'), { exact: true })).toBeFocused();
      await page.keyboard.type(lang === 'ar' ? 'مصروف' : 'expense', { delay: 15 });
      const first = dialog.getByTestId('guide-list').getByRole('listitem').first();
      await expect(first).toContainText(dk(lang, 'guide.d.expenses.title'));
      await first.getByRole('button', { name: new RegExp(dk(lang, 'guide.open')) }).click();
      await expect(dialog).toHaveCount(0);
      await expect(page.getByRole('button', { name: dk(lang, 'dk.nav.expenses') })).toHaveAttribute('aria-current', 'page');
    });

    test('staff see only what their permissions allow', async ({ page, desk }) => {
      await desk.seed();
      await openDesk(page, desk, lang);
      await signInAs(page, 'Ana', ANA_PIN);
      await expect(page.locator('.dk-who')).toContainText('Ana');
      await page.getByRole('button', { name: dk(lang, 'guide.title') }).click();
      const dialog = page.getByRole('dialog', { name: dk(lang, 'guide.title') });
      await page.keyboard.type(lang === 'ar' ? 'تقارير' : 'reports');
      await expect(dialog.getByTestId('guide-item-reports')).toHaveCount(0);
      await page.keyboard.press('Escape');
      await expect(dialog).toHaveCount(0);
    });
  });
}
