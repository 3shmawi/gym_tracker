import type { Page } from '@playwright/test';
import { dk, expect, openDesk, OWNER_PIN, signInReady, test, type Lang } from './fixtures/desk';

const ownerPin = async (page: Page, lang: Lang): Promise<void> => {
  const dialog = page.getByRole('dialog', { name: dk(lang, 'dk.owner.title') });
  await dialog.getByLabel(dk(lang, 'dk.owner.label'), { exact: true }).fill(OWNER_PIN);
  await page.keyboard.press('Enter');
};

const toSettings = async (page: Page, lang: Lang): Promise<void> => {
  await page.getByRole('button', { name: dk(lang, 'dk.nav.settings') }).click();
  await expect(page.getByRole('heading', { name: dk(lang, 'dk.settings.title'), level: 1 })).toBeVisible();
};

for (const lang of ['ar', 'en'] as const) {
  test.describe(`desk settings (${lang})`, () => {
    test('staff adds a package with the owner PIN; it shows in the table and on the sale screen', async ({ page, desk }) => {
      await desk.seed();
      await desk.member('Mona Said');
      await openDesk(page, desk, lang);
      await signInReady(page, 'Ana', '111111');
      await toSettings(page, lang);
      await expect(page.locator('#dk-set-packages')).toContainText(dk(lang, 'dk.set.pkg.empty'));

      await page.locator('#dk-set-packages').getByRole('button', { name: dk(lang, 'dk.set.pkg.add') }).click();
      const form = page.getByRole('dialog', { name: dk(lang, 'dk.set.pkg.new') });
      await form.getByLabel(dk(lang, 'dk.set.pkg.name'), { exact: true }).fill('Weekly');
      await form.getByLabel(dk(lang, 'dk.set.pkg.days'), { exact: true }).fill('7');
      await form.getByLabel(dk(lang, 'dk.set.pkg.priceField')).fill('150');
      await page.keyboard.press('Enter');
      await ownerPin(page, lang);
      await expect(page.locator('#dk-set-packages tbody tr')).toHaveCount(1);
      await expect(page.locator('#dk-set-packages tbody tr')).toContainText('Weekly');
      await expect(page.locator('#dk-set-packages tbody tr')).toContainText(dk(lang, 'dk.set.open'));
      expect(await desk.db.query<{ n: number }>("SELECT count(*) AS n FROM staff_events WHERE kind = 'owner_pin_used'")).toEqual([{ n: 1 }]);

      await page.getByRole('button', { name: dk(lang, 'dk.nav.members') }).click();
      await page.getByRole('button', { name: new RegExp(dk(lang, 'dk.mp.sell.new')) }).click();
      await expect(page.locator('.dk-pkg')).toHaveCount(1);
      await expect(page.locator('.dk-pkg')).toContainText('Weekly');
    });

    test('the owner adds staff with a PIN and that person signs in with it (F12)', async ({ page, desk }) => {
      await desk.seed();
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      await toSettings(page, lang);
      await page.locator('#dk-set-staff').getByRole('button', { name: dk(lang, 'dk.set.staff.add') }).click();
      const form = page.getByRole('dialog', { name: dk(lang, 'dk.set.staff.new') });
      await form.getByLabel(dk(lang, 'dk.set.staff.name'), { exact: true }).fill('Nora Desk');
      await form.locator('label.chk', { has: page.locator('b', { hasText: new RegExp(`^${dk(lang, 'dk.perm.sell')}$`) }) }).getByRole('checkbox').check();
      await form.getByLabel(dk(lang, 'dk.set.pin.new'), { exact: true }).fill('654321');
      await form.getByLabel(dk(lang, 'dk.set.pin.repeat'), { exact: true }).fill('654321');
      await form.getByLabel(dk(lang, 'dk.set.pin.ownerOwn'), { exact: true }).fill(OWNER_PIN);
      await page.keyboard.press('Enter');
      await expect(page.locator('#dk-set-staff .dk-staff-card')).toHaveCount(3);
      await expect(page.locator('#dk-set-staff')).toContainText('Nora Desk');

      await page.keyboard.press('F12');
      await signInReady(page, 'Nora Desk', '654321');
      await expect(page.locator('.dk-who')).toContainText('Nora Desk');
    });

    test('changing the discount limit moves the alert threshold of the sale screen', async ({ page, desk }) => {
      await desk.seed();
      await desk.member('Mona Said', { start: -31, days: 30, pay: 50_000 });
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      await toSettings(page, lang);
      await page.getByLabel(dk(lang, 'dk.set.disc.max')).fill('30');
      await page.locator('#dk-set-discount').getByRole('button', { name: dk(lang, 'dk.set.save') }).click();
      await expect(page.locator('.dk-notice')).toContainText(dk(lang, 'dk.set.saved'));

      await page.getByRole('button', { name: dk(lang, 'dk.nav.members') }).click();
      await page.getByRole('button', { name: new RegExp(dk(lang, 'dk.mp.sell.renew')) }).click();
      await page.getByLabel(dk(lang, 'dk.sub.discount')).fill('100');
      await expect(page.locator('.dk-warn-strip')).toHaveCount(0);
      await page.getByLabel(dk(lang, 'dk.sub.discount')).fill('200');
      await expect(page.locator('.dk-warn-strip')).toContainText('30%');
    });

    test('Reduce effects persists across a reload', async ({ page, desk }) => {
      await desk.seed();
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      await toSettings(page, lang);
      await page.getByLabel(dk(lang, 'dk.set.app.reduce')).check();
      await expect(page.locator('html')).toHaveClass(/dk-reduce/);
      await page.reload();
      await signInReady(page, 'Owner', OWNER_PIN);
      await expect(page.locator('html')).toHaveClass(/dk-reduce/);
      await expect(page.locator('.dk-app')).toHaveClass(/dk-reduce/);
      expect(await page.evaluate(() => window.localStorage.getItem('azm.desk.reduceEffects'))).toBe('1');
      await toSettings(page, lang);
      await expect(page.getByLabel(dk(lang, 'dk.set.app.reduce'))).toBeChecked();
    });

    test('the owner makes a new check-in code; the check-in screen shows its QR and Escape closes it', async ({ page, desk }) => {
      await desk.seed();
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      await toSettings(page, lang);
      const door = page.locator('#dk-set-door');
      await expect(door).toContainText(dk(lang, 'dk.set.door.hasNot'));
      await door.getByRole('button', { name: dk(lang, 'dk.set.door.make') }).click();
      const confirm = page.getByRole('dialog', { name: dk(lang, 'dk.set.door.confirm.title') });
      await expect(confirm).toContainText(dk(lang, 'dk.set.door.confirm.body'));
      await confirm.getByRole('button', { name: new RegExp(dk(lang, 'dk.set.door.confirm.ok')) }).click();
      await expect(door).toContainText(dk(lang, 'dk.set.door.has'));
      expect(desk.calls.filter((c) => c.route === 'door_code_rotate')).toHaveLength(1);

      await page.keyboard.press('F2');
      await page.getByRole('button', { name: dk(lang, 'dk.door.button') }).click();
      await expect(page.locator('#dk-door svg')).toBeVisible();
      // no sideways scroll at 1366x768
      expect(await page.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth)).toBe(true);
      await page.keyboard.press('Escape');
      await expect(page.locator('#dk-door')).toHaveCount(0);
    });

    test('the owner types the printed code; a wrong one is refused', async ({ page, desk }) => {
      await desk.seed();
      desk.doorCode = 'K7QX2MK7QX2MK7QX';
      await openDesk(page, desk, lang);
      await signInReady(page, 'Owner', OWNER_PIN);
      await toSettings(page, lang);
      const door = page.locator('#dk-set-door');
      await door.getByRole('button', { name: dk(lang, 'dk.set.door.have') }).click();
      await page.getByLabel(dk(lang, 'dk.set.door.code.label')).fill('ABCDEFGHJKMNPQRS');
      await page.keyboard.press('Enter');
      await expect(page.locator('#dk-set-door-code-err')).toHaveText(dk(lang, 'dk.door.err.mismatch'));
      await page.getByLabel(dk(lang, 'dk.set.door.code.label')).fill('azm-checkin:k7qx2mk7qx2mk7qx');
      await page.keyboard.press('Enter');
      await expect(door).toContainText(dk(lang, 'dk.set.door.has'));
      expect(await desk.db.query<{ value: string }>("SELECT value FROM desk_meta WHERE key = 'door_code'")).toEqual([{ value: 'K7QX2MK7QX2MK7QX' }]);
    });
  });
}
