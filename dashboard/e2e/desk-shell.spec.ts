import { ANA_PIN, dk, expect, openDesk, OWNER_PIN, signInAs, test } from './fixtures/desk';

for (const lang of ['ar', 'en'] as const) {
  test.describe(`desk shell (${lang})`, () => {
    test('opens at the lock screen, signs in with the keyboard and shows the window', async ({ page, desk }) => {
      await desk.seed();
      await openDesk(page, desk, lang);
      await expect(page.getByRole('heading', { level: 1, name: dk(lang, 'dk.sw.title') })).toBeVisible();
      await expect(page.getByRole('radio')).toHaveCount(2);
      await signInAs(page, 'Ana', ANA_PIN);
      const rail = page.getByRole('navigation', { name: dk(lang, 'dk.nav.label') });
      // Today, Check-in, Sales, Members, Cash, Expenses, Reports, Backup, Settings, Help, the staff avatar.
      await expect(rail.getByRole('button')).toHaveCount(11);
      await expect(page.getByText('Iron Gym')).toBeVisible();
      // The sync chip (the "no shift" banner is a status with a button too).
      await expect(page.locator('.dk-chip-wrap[role=status]')).toContainText(dk(lang, 'dk.chip.syncedNow').split(' ')[0] ?? '');
      await expect(page.getByRole('heading', { name: dk(lang, 'dk.today.title') })).toBeVisible();
    });

    test('F12 switches staff: Esc closes it, the owner PIN opens as the owner', async ({ page, desk }) => {
      await desk.seed();
      await openDesk(page, desk, lang);
      await signInAs(page, 'Ana', ANA_PIN);
      // The PIN check is async: F12 works once Ana is signed in.
      await expect(page.locator('.dk-who')).toContainText('Ana');
      await page.keyboard.press('F12');
      await expect(page.getByRole('dialog')).toBeVisible();
      await page.keyboard.press('Escape');
      await expect(page.getByRole('dialog')).toHaveCount(0);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.switch', { name: 'Ana' }) }).click();
      await signInAs(page, 'Owner', OWNER_PIN);
      await expect(page.getByRole('dialog')).toHaveCount(0);
      await expect(page.locator('.dk-who')).toContainText(dk(lang, 'dk.sw.role.owner'));
    });

    test('a wrong PIN says how many tries are left; the fifth locks with a countdown', async ({ page, desk }) => {
      await desk.seed();
      await openDesk(page, desk, lang);
      await signInAs(page, 'Ana', '222222');
      await expect(page.getByRole('alert')).toHaveText(dk(lang, 'dk.sw.wrong', { n: 4 }));
      for (let i = 0; i < 4; i += 1) await signInAs(page, 'Ana', '222222');
      const timer = page.getByRole('timer');
      await expect(timer).toBeVisible();
      await expect(timer).toHaveText(/^0:[0-5]\d$|^1:00$/);
      await expect(page.getByRole('heading', { name: dk(lang, 'dk.lock.title') })).toBeVisible();
      await page.getByRole('button', { name: dk(lang, 'dk.lock.other') }).click();
      await expect(page.getByRole('timer')).toHaveCount(0);
      // the owner was told: a synced event is queued
      const events = await desk.db.query<{ n: number }>("SELECT count(*) AS n FROM staff_events WHERE kind = 'pin_lockout'");
      expect(events[0]?.n).toBe(1);
    });

    test('the owner PIN dialog: wrong PIN refused, Esc cancels, the right PIN approves once', async ({ page, desk }) => {
      await desk.seed({ copies: 1 });
      await openDesk(page, desk, lang);
      await signInAs(page, 'Ana', ANA_PIN);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.backup') }).click();
      const restore = page.getByRole('button', { name: dk(lang, 'dk.bk.restore.action') });
      await restore.click();
      const dialog = page.getByRole('dialog', { name: dk(lang, 'dk.owner.title') });
      await expect(dialog).toBeVisible();
      await page.keyboard.press('Escape');
      await expect(dialog).toHaveCount(0);
      await restore.click();
      await dialog.getByLabel(dk(lang, 'dk.owner.label'), { exact: true }).fill('000000');
      await page.keyboard.press('Enter');
      await expect(dialog.getByRole('alert')).toHaveText(dk(lang, 'dk.owner.wrong'));
      await dialog.getByLabel(dk(lang, 'dk.owner.label'), { exact: true }).fill(OWNER_PIN);
      await page.keyboard.press('Enter');
      await expect(dialog).toHaveCount(0);
      await expect(page.getByText(dk(lang, 'dk.bk.restore.done'))).toBeVisible();
    });

    test('banners in order: trial info, then the server says retired and the clock is off', async ({ page, desk }) => {
      await desk.seed({ license: 'none', pairedAgo: 9 * 86_400_000 });
      desk.status = { ...desk.status, desk_state: 'retired' };
      // A shift is open, so the "no shift" info banner stays out of this check.
      await desk.shift(0);
      await openDesk(page, desk, lang);
      await signInAs(page, 'Ana', ANA_PIN);
      const banners = page.locator('.dk-banner');
      await expect(banners).toHaveCount(2);
      await expect(banners.nth(0)).toContainText(dk(lang, 'dk.banner.retired.title'));
      await expect(banners.nth(0)).toHaveAttribute('role', 'alert');
      await expect(banners.nth(1)).toContainText(dk(lang, 'dk.banner.trial.title', { n: 5 }));
      await expect(banners.nth(1)).toHaveAttribute('role', 'status');
    });

    test('read-only after the trial: the alert banner and the restore is off', async ({ page, desk }) => {
      await desk.seed({ license: 'none', pairedAgo: 30 * 86_400_000, copies: 1 });
      await openDesk(page, desk, lang);
      await signInAs(page, 'Ana', ANA_PIN);
      await expect(page.locator('.dk-banner.err')).toContainText(dk(lang, 'dk.banner.trialOver.title'));
      await page.getByRole('button', { name: dk(lang, 'dk.nav.backup') }).click();
      await expect(page.getByRole('button', { name: dk(lang, 'dk.bk.restore.action') })).toBeDisabled();
    });

    test('repair mode when the daily check fails, then the desk opens after the owner PIN', async ({ page, desk }) => {
      await desk.seed({ copies: 1, integrity: 'corrupt' });
      await openDesk(page, desk, lang);
      await expect(page.getByRole('heading', { name: dk(lang, 'dk.repair.title') })).toBeVisible();
      desk.pin.integrityResult = 'ok';
      await page.getByRole('button', { name: dk(lang, 'dk.repair.action') }).click();
      await page.getByLabel(dk(lang, 'dk.owner.label'), { exact: true }).fill(OWNER_PIN);
      await page.keyboard.press('Enter');
      await expect(page.getByRole('heading', { level: 1, name: dk(lang, 'dk.sw.title') })).toBeVisible();
    });

    test('a locked (revoked) PC says so on the Today page', async ({ page, desk }) => {
      await desk.seed({ meta: { desk_state: 'revoked' } });
      await openDesk(page, desk, lang);
      await signInAs(page, 'Ana', ANA_PIN);
      await expect(page.getByRole('heading', { name: dk(lang, 'dk.revoked.title') }).last()).toBeVisible();
    });
  });
}

test('the shipped desk has no debug screen even with #debug', async ({ page, desk }) => {
  await desk.seed();
  await openDesk(page, desk, 'en');
  await page.goto('/#debug');
  await expect(page.getByRole('heading', { level: 1, name: dk('en', 'dk.sw.title') })).toBeVisible();
  await expect(page.getByText(dk('en', 'desk.writeTest'))).toHaveCount(0);
});
