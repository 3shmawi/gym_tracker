import { ANA_PIN, dk, expect, openDesk, signInAs, test } from './fixtures/desk';

for (const lang of ['ar', 'en'] as const) {
  test.describe(`backup page (${lang})`, () => {
    test('the three layers, an empty restore list and an unset extra folder', async ({ page, desk }) => {
      await desk.seed();
      await openDesk(page, desk, lang);
      await signInAs(page, 'Ana', ANA_PIN);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.backup') }).click();
      await expect(page.getByRole('heading', { level: 1 })).toContainText(dk(lang, 'dk.bk.title2'));
      for (const key of ['dk.bk.live.title', 'dk.bk.snap.title', 'dk.bk.local.title'] as const) await expect(page.getByRole('heading', { name: dk(lang, key), exact: true })).toBeVisible();
      await expect(page.getByText(dk(lang, 'dk.bk.restore.none'))).toBeVisible();
      await expect(page.getByText(dk(lang, 'dk.bk.extra.none'))).toBeVisible();
      await expect(page.getByRole('link')).toHaveCount(0);
    });

    test('makes a copy now and lists it', async ({ page, desk }) => {
      await desk.seed();
      await openDesk(page, desk, lang);
      await signInAs(page, 'Ana', ANA_PIN);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.backup') }).click();
      await page.getByRole('button', { name: dk(lang, 'dk.bk.local.make') }).click();
      await expect(page.getByText(dk(lang, 'dk.bk.local.made'))).toBeVisible();
      await expect(page.getByRole('radio')).toHaveCount(1);
      await expect(page.getByRole('radio')).toBeChecked();
    });

    test('shows the extra folder from the settings value', async ({ page, desk }) => {
      await desk.seed({ meta: { backup_extra_dir: 'E:\\Azm Backups' } });
      await openDesk(page, desk, lang);
      await signInAs(page, 'Ana', ANA_PIN);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.backup') }).click();
      await expect(page.locator('.dk-path bdi')).toHaveText('E:\\Azm Backups');
      await expect(page.locator('.dk-path bdi')).toHaveAttribute('dir', 'ltr');
    });

    test('refused operations: the card and a report with counts and codes, no names', async ({ page, desk }) => {
      await desk.seed({ refused: 2 });
      await openDesk(page, desk, lang);
      await signInAs(page, 'Ana', ANA_PIN);
      // the chip turns red: open the details from it
      await page.locator('.dk-chip.error').click();
      await expect(page.getByRole('heading', { name: dk(lang, 'dk.bk.refused.title', { n: 2 }) })).toBeVisible();
      await expect(page.getByText(dk(lang, 'dk.bk.refused.privacy'))).toBeVisible();
      await page.getByRole('button', { name: dk(lang, 'dk.bk.refused.send') }).click();
      await expect(page.getByText(dk(lang, 'dk.bk.refused.copied'))).toBeVisible();
      const report = await page.evaluate(() => navigator.clipboard.readText());
      expect(report).toContain('rejected: 2 x amount_over_limit');
      expect(report).toContain('app version: 0.1.0-e2e');
      expect(report).not.toMatch(/Secret Person|Iron Gym|aaaa|k{10}/);
    });

    test('restores a copy only with the owner PIN, in the page flow', async ({ page, desk }) => {
      await desk.seed({ copies: 2 });
      await openDesk(page, desk, lang);
      await signInAs(page, 'Ana', ANA_PIN);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.backup') }).click();
      await expect(page.getByRole('radio')).toHaveCount(2);
      await page.getByRole('radio').nth(1).check();
      await page.getByRole('button', { name: dk(lang, 'dk.bk.restore.action') }).click();
      await expect(page.getByRole('dialog')).toContainText(dk(lang, 'dk.owner.restoreWarn'));
      await page.keyboard.press('Escape');
      expect(desk.backup.copies.size).toBe(2);
    });
  });
}
