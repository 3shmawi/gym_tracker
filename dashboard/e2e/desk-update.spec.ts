import { dk, expect, openDesk, OWNER_PIN, ANA_PIN, signInAs, test } from './fixtures/desk';

for (const lang of ['ar', 'en'] as const) {
  test.describe(`desk updates (${lang})`, () => {
    test('no chip without an update', async ({ page, desk }) => {
      await desk.seed();
      await openDesk(page, desk, lang);
      await signInAs(page, 'Ana', ANA_PIN);
      await expect(page.getByRole('navigation', { name: dk(lang, 'dk.nav.label') })).toBeVisible();
      await expect(page.getByTestId('dk-update')).toHaveCount(0);
    });

    test('the chip waits while a cash shift is open and says why, then restarts', async ({ page, desk }) => {
      await desk.seed({ update: { version: '1.2.0' } });
      await desk.shift(10_000);
      await openDesk(page, desk, lang);
      await signInAs(page, 'Owner', OWNER_PIN);
      const chip = page.getByTestId('dk-update');
      await expect(chip).toHaveText(dk(lang, 'dk.update.chip'));
      await expect(chip).toHaveAttribute('aria-disabled', 'true');
      await expect(chip).toHaveAttribute('title', dk(lang, 'dk.update.wait.shift'));
      expect((await chip.boundingBox())?.height).toBeGreaterThanOrEqual(48);
      await chip.click({ force: true });
      await expect(page.getByTestId('dk-update-dialog')).toHaveCount(0);
      expect(desk.updates.calls.install).toBe(0);
    });

    test('opens the dialog, installs, and a failed start is shown without changing anything', async ({ page, desk }) => {
      await desk.seed({ update: { version: '1.2.0' } });
      desk.updates.installError = 'backup';
      await openDesk(page, desk, lang);
      await signInAs(page, 'Owner', OWNER_PIN);
      await page.getByTestId('dk-update').click();
      const dialog = page.getByRole('dialog', { name: dk(lang, 'dk.update.dialog.title', { version: '1.2.0' }) });
      await expect(dialog).toBeVisible();
      await dialog.getByTestId('dk-update-restart').click();
      await expect(dialog.getByRole('alert')).toHaveText(dk(lang, 'dk.update.err.backup'));
      expect(desk.updates.calls.install).toBe(1);
      await dialog.getByRole('button', { name: dk(lang, 'dk.update.dialog.later') }).click();
      await expect(dialog).toHaveCount(0);
    });

    test('the Cash page offers the restart once no shift is open', async ({ page, desk }) => {
      await desk.seed({ update: { version: '1.2.0' } });
      await openDesk(page, desk, lang);
      await signInAs(page, 'Owner', OWNER_PIN);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.cash') }).click();
      const card = page.getByTestId('dk-update-card');
      await expect(card).toBeVisible();
      await card.getByRole('button').click();
      await expect(page.getByTestId('dk-update-dialog')).toBeVisible();
    });

    test('Settings: the owner checks now; paused by Azm is said', async ({ page, desk }) => {
      await desk.seed();
      desk.updates.checkAnswer = { state: 'paused' };
      await openDesk(page, desk, lang);
      await signInAs(page, 'Owner', OWNER_PIN);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.settings') }).click();
      await expect(page.getByTestId('dk-update-last')).toHaveText(dk(lang, 'dk.update.set.never'));
      await page.getByTestId('dk-update-check').click();
      await expect(page.getByTestId('dk-update-state')).toHaveText(dk(lang, 'dk.update.state.paused'));
      expect(desk.updates.calls.check).toBe(1);
    });

    test('Settings: staff cannot check, and are told why', async ({ page, desk }) => {
      await desk.seed();
      await openDesk(page, desk, lang);
      await signInAs(page, 'Ana', ANA_PIN);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.settings') }).click();
      await expect(page.getByTestId('dk-update-check')).toBeDisabled();
      await expect(page.getByText(dk(lang, 'dk.update.set.ownerOnly'))).toBeVisible();
    });

    test('Backup lists the copies made before an update', async ({ page, desk }) => {
      await desk.seed({ preUpdate: 2 });
      await openDesk(page, desk, lang);
      await signInAs(page, 'Ana', ANA_PIN);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.backup') }).click();
      const rows = page.getByTestId('dk-pre-update-copy');
      await expect(rows).toHaveCount(2);
      await expect(rows.first()).toContainText(dk(lang, 'dk.update.beforeUpdate', { version: '1.1.0' }));
    });
  });
}
