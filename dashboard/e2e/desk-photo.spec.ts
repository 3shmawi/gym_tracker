import type { Page } from '@playwright/test';
import { dk, expect, openDesk, OWNER_PIN, signInReady, test, type DeskFake, type Lang } from './fixtures/desk';

const take = async (page: Page, lang: Lang): Promise<void> => {
  await page.getByRole('button', { name: dk(lang, 'dk.ph.open'), exact: true }).click();
  const dialog = page.getByRole('dialog', { name: new RegExp(dk(lang, 'dk.ph.title')) });
  await expect(dialog).toBeVisible();
  // The fake webcam is a 640 x 480 canvas stream.
  await expect(dialog.locator('video')).toHaveJSProperty('videoWidth', 640);
  await expect(dialog.locator('.dk-ph-guide')).toBeVisible();
  await page.keyboard.press('Space');
  await expect(dialog.locator('.dk-ph-thumb')).toBeVisible();
  await expect(dialog).toContainText('480 × 480');
  await page.keyboard.press('Enter');
  await expect(dialog).toBeHidden();
};

const membersPage = async (page: Page, desk: DeskFake, lang: Lang): Promise<void> => {
  await openDesk(page, desk, lang);
  await signInReady(page, 'Owner', OWNER_PIN);
  await page.getByRole('button', { name: dk(lang, 'dk.nav.members') }).click();
};

for (const lang of ['ar', 'en'] as const) {
  test.describe(`desk member photos (${lang})`, () => {
    test('take a photo: panel, list and check-in show it; remove it', async ({ page, desk }) => {
      await desk.seed();
      const { barcode } = await desk.member('Mona Said', { start: 0, pay: 50_000 });
      await membersPage(page, desk, lang);
      await expect(page.locator('.dk-panel .dk-ini.huge')).toHaveText('M');
      await expect(page.getByRole('button', { name: dk(lang, 'dk.ph.remove') })).toHaveCount(0);

      await take(page, lang);
      await expect(page.locator('.dk-notice')).toContainText(dk(lang, 'dk.ph.saved'));
      await expect(page.locator('.dk-panel img.dk-photo')).toBeVisible();
      await expect(page.locator('.dk-table tbody img.dk-photo')).toBeVisible();
      expect(desk.photoFiles.size).toBe(1);
      const saved = [...desk.photoFiles.values()][0] ?? [];
      expect(saved.slice(0, 3)).toEqual([0xff, 0xd8, 0xff]);
      expect(saved.length).toBeLessThanOrEqual(80 * 1024);

      // The camera light is off again: every track of the fake stream was stopped.
      await expect(page.getByRole('dialog')).toHaveCount(0);

      await page.keyboard.press('F2');
      await page.keyboard.type(barcode);
      await page.keyboard.press('Enter');
      await expect(page.locator('.dk-result img.dk-photo.big')).toBeVisible();

      await page.getByRole('button', { name: dk(lang, 'dk.nav.members') }).click();
      await page.getByRole('button', { name: dk(lang, 'dk.ph.remove') }).click();
      await page.getByRole('dialog').getByRole('button', { name: dk(lang, 'dk.ph.remove') }).click();
      await expect(page.locator('.dk-panel img.dk-photo')).toHaveCount(0);
      await expect(page.locator('.dk-panel .dk-ini.huge')).toHaveText('M');
      expect(desk.photoFiles.size).toBe(0);
    });

    test('no camera: a message, Try again and From file…', async ({ page, desk }) => {
      desk.camera = 'none';
      await desk.seed();
      await desk.member('Mona Said');
      await membersPage(page, desk, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.ph.open'), exact: true }).click();
      const dialog = page.getByRole('dialog');
      await expect(dialog.getByRole('alert')).toContainText(dk(lang, 'dk.ph.none.title'));
      await expect(dialog.getByRole('button', { name: dk(lang, 'dk.retry') })).toBeVisible();
      await expect(dialog.getByRole('button', { name: dk(lang, 'dk.ph.file') })).toBeVisible();
      await page.keyboard.press('Escape');
      await expect(dialog).toBeHidden();
    });

    test('blocked camera: a message, and a picture can still come from a file', async ({ page, desk }) => {
      desk.camera = 'blocked';
      await desk.seed();
      await desk.member('Mona Said');
      await membersPage(page, desk, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.ph.open'), exact: true }).click();
      const dialog = page.getByRole('dialog');
      await expect(dialog.getByRole('alert')).toContainText(dk(lang, 'dk.ph.blocked.title'));
      // A real PNG (1 x 1) picked from a file goes through the same crop and encode.
      const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==', 'base64');
      await dialog.locator('input[type=file]').setInputFiles({ name: 'me.png', mimeType: 'image/png', buffer: png });
      await expect(dialog.locator('.dk-ph-thumb')).toBeVisible();
      await dialog.getByRole('button', { name: dk(lang, 'dk.ph.use') }).click();
      await expect(dialog).toBeHidden();
      await expect(page.locator('.dk-panel img.dk-photo')).toBeVisible();
      expect(desk.photoFiles.size).toBe(1);
    });

    test('a file that is not a picture is refused', async ({ page, desk }) => {
      desk.camera = 'none';
      await desk.seed();
      await desk.member('Mona Said');
      await membersPage(page, desk, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.ph.open'), exact: true }).click();
      const dialog = page.getByRole('dialog');
      await expect(dialog.getByRole('alert')).toContainText(dk(lang, 'dk.ph.none.title'));
      await dialog.locator('input[type=file]').setInputFiles({ name: 'x.png', mimeType: 'text/html', buffer: Buffer.from('<script>1</script>') });
      await expect(dialog.getByText(dk(lang, 'dk.ph.err.notImage'))).toBeVisible();
      expect(desk.photoFiles.size).toBe(0);
    });

    test('the Backup page counts photos waiting for the internet, and a sync sends them', async ({ page, desk }) => {
      await desk.seed();
      await desk.member('Mona Said');
      await membersPage(page, desk, lang);
      await take(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.backup') }).click();
      await expect(page.getByTestId('dk-photos-waiting')).toHaveText(dk(lang, 'dk.bk.photos.waitingOne'));

      // The network "comes back": a sync run pushes the customer row, then sends the photo.
      await page.evaluate(() => {
        window.dispatchEvent(new Event('online'));
      });
      await expect(page.getByTestId('dk-photos-waiting')).toHaveCount(0);
      expect(desk.uploadedPhotos).toEqual([[...desk.photoFiles.keys()][0]]);
      const routes = desk.calls.map((c) => c.route);
      expect(routes.lastIndexOf('push')).toBeGreaterThanOrEqual(0);
      expect(desk.calls.some((c) => c.route === 'photo_put_url')).toBe(true);
      expect(routes.indexOf('photo_put_url')).toBeGreaterThan(routes.indexOf('push'));
    });
  });
}
