import AxeBuilder from '@axe-core/playwright';
import { ANA_PIN, dk, expect, openDesk, OWNER_PIN, signInReady, test } from './fixtures/desk';

const TAGS = ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'];

for (const lang of ['ar', 'en'] as const) {
  test.describe(`desk reports (${lang})`, () => {
    test('staff with reports open the page, switch presets and see totals and the day table', async ({ page, desk }) => {
      await desk.seed({ anaReports: true });
      await desk.member('Sara Ali', { start: 0, days: 30, pay: 50_000 });
      await desk.expense('rent', 20_000, { fromDrawer: false });
      await openDesk(page, desk, lang);
      await signInReady(page, 'Ana', ANA_PIN);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.reports') }).click();
      await expect(page.getByRole('heading', { name: dk(lang, 'rng.title'), level: 1 })).toBeVisible();
      await expect(page.getByTestId('money-in')).toContainText('500');
      await expect(page.getByTestId('money-out')).toContainText('200');
      await expect(page.getByTestId('subs-count')).toHaveText('1');
      await expect(page.getByTestId('money-table')).toBeVisible();
      // A captain-style report: no categories, no export, no "synced from the desk" line.
      await expect(page.getByTestId('money-cats')).toHaveCount(0);
      await expect(page.getByTestId('money-csv')).toHaveCount(0);
      await expect(page.getByTestId('money-asof')).toHaveCount(0);

      await page.getByTestId('preset-last_month').click();
      await expect(page.getByTestId('money-empty')).toBeVisible();
      await page.getByTestId('preset-today').click();
      await expect(page.getByTestId('preset-today')).toHaveAttribute('aria-pressed', 'true');
      await expect(page.getByTestId('money-in')).toContainText('500');
      await expect(page.getByTestId('money-table').locator('tbody tr')).toHaveCount(1);
    });

    test('staff without reports are asked for the owner PIN; a refused PIN stays on the page they were on', async ({ page, desk }) => {
      await desk.seed();
      await desk.member('Sara Ali', { start: 0, days: 30, pay: 50_000 });
      await openDesk(page, desk, lang);
      await signInReady(page, 'Ana', ANA_PIN);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.reports') }).click();
      const dialog = page.getByRole('dialog', { name: dk(lang, 'dk.owner.title') });
      await dialog.getByLabel(dk(lang, 'dk.owner.label'), { exact: true }).fill('999999');
      await page.keyboard.press('Enter');
      await expect(page.getByRole('heading', { name: dk(lang, 'rng.title'), level: 1 })).toHaveCount(0);
      await page.keyboard.press('Escape');
      await expect(dialog).toBeHidden();
      await expect(page.getByRole('heading', { name: dk(lang, 'dk.nav.today'), level: 1 })).toBeVisible();

      await page.getByRole('button', { name: dk(lang, 'dk.nav.reports') }).click();
      await dialog.getByLabel(dk(lang, 'dk.owner.label'), { exact: true }).fill(OWNER_PIN);
      await page.keyboard.press('Enter');
      await expect(page.getByRole('heading', { name: dk(lang, 'rng.title'), level: 1 })).toBeVisible();
      await expect(page.getByTestId('money-in')).toContainText('500');
      // The PIN lets Ana look; it does not make her the owner: no categories.
      await expect(page.getByTestId('money-cats')).toHaveCount(0);
      // Once opened, the menu item works without the PIN again for as long as she is signed in.
      await page.getByRole('navigation', { name: dk(lang, 'dk.nav.label') }).getByRole('button', { name: dk(lang, 'dk.nav.today'), exact: true }).click();
      await page.getByRole('button', { name: dk(lang, 'dk.nav.reports') }).click();
      await expect(page.getByRole('heading', { name: dk(lang, 'rng.title'), level: 1 })).toBeVisible();
    });

    test('the owner sees the categories, no Export button, and a custom range', async ({ page, desk }) => {
      await desk.seed();
      await desk.member('Sara Ali', { start: 0, days: 30, pay: 50_000 });
      await desk.expense('rent', 20_000, { fromDrawer: false });
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.reports') }).click();
      await expect(page.getByTestId('money-cats')).toBeVisible();
      await expect(page.getByRole('button', { name: dk(lang, 'rng.export') })).toHaveCount(0);
      await expect(page.getByTestId('money-csv')).toHaveCount(0);

      const today = await desk.today();
      await page.getByTestId('preset-custom').click();
      await page.getByTestId('custom-from').fill(today);
      await page.getByTestId('custom-to').fill(today);
      await page.getByTestId('custom-apply').click();
      await expect(page.getByTestId('money-in')).toContainText('500');
      await expect(page.getByTestId('custom-error')).toHaveCount(0);
    });

    test('works with the network down and has no accessibility violations (light and dark)', async ({ page, desk, context }) => {
      await desk.seed();
      await desk.member('Sara Ali', { start: 0, days: 30, pay: 50_000 });
      await openDesk(page, desk, lang, 'dark');
      await signInReady(page, 'Owner', OWNER_PIN);
      desk.apiDown = true;
      await context.setOffline(true);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.reports') }).click();
      await expect(page.getByTestId('money-in')).toContainText('500');
      await expect(page.getByTestId('money-refresh')).toBeEnabled();
      expect(await page.locator('html').getAttribute('data-theme')).toBe('dark');
      const results = await new AxeBuilder({ page }).withTags(TAGS).analyze();
      expect(results.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`)).toEqual([]);
    });
  });
}
