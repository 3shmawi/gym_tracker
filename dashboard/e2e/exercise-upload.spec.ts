import { readFileSync } from 'node:fs';
import type { Page } from '@playwright/test';
import { translate } from '../src/i18n';
import { CLOUD_PATH, GYM_A, expect, test } from './fixtures/supabase';
import { msg, openPictureLibrary, searchLibrary } from './fixtures/helpers';
import { isPhone, open, type OpenOptions } from './fixtures/members';

const en = (key: Parameters<typeof msg>[1], values?: Record<string, string | number>) => msg('en', key, values);
const PATH = `/g/${GYM_A.id}/exercises/flat_db_press`;
const PNG = readFileSync(new URL('../public/logo-96.png', import.meta.url));
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const ID_1 = '0b8c2f3e-5d1a-4c7b-9e60-1a2b3c4d5e6f';
const ID_2 = '11111111-2222-4333-8444-555555555555';
const shelfRow = (id: string, created_at: string) => ({ id, gym_id: GYM_A.id, created_at });

const cards = (page: Page) => page.locator('ol.pic-grid .pic-card');
const shelfCards = (page: Page) => page.locator('.shelf .pic-card');
const fileInput = (page: Page) => page.locator('input[type="file"]');
const pickPng = (page: Page) => fileInput(page).setInputFiles({ name: 'IMG_0001.png', mimeType: 'image/png', buffer: PNG });
const alertOf = (page: Page) => page.locator('.up').getByRole('alert');

async function openUpload(page: Page, options: OpenOptions = {}) {
  return open(page, { path: PATH, ...options });
}

test.describe('upload your own picture', () => {
  test('pick, rotate, upload: the picture joins the list, Save keeps it, the shelf shows it', async ({ page }) => {
    const mock = await openUpload(page);
    await expect(page.getByRole('heading', { level: 3, name: en('up.title') })).toBeVisible();
    await pickPng(page);
    // Compressed in the browser, shown on a canvas (the CSP has no blob: or data: images).
    const preview = page.getByRole('img', { name: en('up.previewLabel') });
    await expect(preview).toBeVisible();
    expect(await preview.evaluate((c) => c.tagName)).toBe('CANVAS');
    await page.getByRole('button', { name: en('up.rotate') }).click();
    await expect(page.getByRole('button', { name: en('up.upload') })).toBeEnabled();
    await page.getByRole('button', { name: en('up.upload') }).click();

    await expect(page.getByText(en('up.added'))).toBeVisible();
    await expect(cards(page)).toHaveCount(1);
    await expect(cards(page).first().locator('.pic-badge')).toHaveText(en('pic.cover'));
    // Only gym_id and the compressed picture were sent: WebP (or JPEG), never the original file's type or name.
    expect(mock.shelfUploads).toHaveLength(1);
    expect(mock.shelfUploads[0]?.gym_id).toBe(GYM_A.id);
    expect(mock.shelfUploads[0]?.fileType).toMatch(/^image\/(webp|jpeg)$/);
    const request = mock.requests.filter((r) => r.path === '/functions/v1/gym_pictures/upload');
    expect(request).toHaveLength(1);
    expect(String(request[0]?.body)).not.toContain('IMG_0001');

    // Nothing is saved until Save, as for every other change.
    expect(mock.rpcs.some((r) => r.name === 'set_gym_exercise_pictures')).toBe(false);
    await page.getByRole('button', { name: en('pic.save') }).click();
    await expect(page.getByText(en('pic.saved'))).toBeVisible();
    const id = mock.shelf[0]?.id ?? '';
    expect(id).toMatch(UUID);
    expect(mock.rpcs.at(-1)).toEqual({ name: 'set_gym_exercise_pictures', body: { p_gym_id: GYM_A.id, p_exercise_id: 'flat_db_press', p_public_ids: [`gym-pictures/${id}`] } });

    // The shelf lists it, used by this exercise.
    await page.getByRole('tab', { name: en('pic.tabShelf') }).click();
    await expect(shelfCards(page)).toHaveCount(1);
    await expect(shelfCards(page).first()).toContainText(translate('en', 'up.usedBy', { n: 1 }));
    await expect(page.getByText(en('up.shelfCount', { count: 1, max: 100 }))).toBeVisible();

    // After a reload the picture comes back from the server, from the one cloud path, without an extension.
    await page.reload();
    await expect(cards(page)).toHaveCount(1);
    expect(mock.cdn.length).toBeGreaterThan(0);
    const shelfUrls = mock.cdn.filter((u) => u.includes('gym-pictures'));
    expect(shelfUrls.length).toBeGreaterThan(0);
    for (const u of shelfUrls) expect(u).toMatch(new RegExp(`^${CLOUD_PATH}c_limit,w_(160|640),f_webp,q_auto/gym-pictures/${id}$`));
  });

  test('a pasted image starts the upload from anywhere on the page', async ({ page }) => {
    const mock = await openUpload(page);
    await expect(page.locator('.up-tile')).toBeVisible();
    await page.evaluate((base64) => {
      const bytes = Uint8Array.from(atob(base64), (c) => c.charCodeAt(0));
      const data = new DataTransfer();
      data.items.add(new File([bytes], 'image.png', { type: 'image/png' }));
      document.body.dispatchEvent(new ClipboardEvent('paste', { clipboardData: data, bubbles: true, cancelable: true }));
    }, PNG.toString('base64'));
    await expect(page.getByRole('img', { name: en('up.previewLabel') })).toBeVisible();
    await page.getByRole('button', { name: en('up.upload') }).click();
    await expect(cards(page)).toHaveCount(1);
    expect(mock.shelfUploads).toHaveLength(1);
  });

  test('a dropped image starts the upload', async ({ page }) => {
    await openUpload(page);
    await expect(page.locator('.up-tile')).toBeVisible();
    await page.evaluate((base64) => {
      const bytes = Uint8Array.from(atob(base64), (c) => c.charCodeAt(0));
      const data = new DataTransfer();
      data.items.add(new File([bytes], 'drop.png', { type: 'image/png' }));
      const tile = document.querySelector('.up-tile');
      tile?.dispatchEvent(new DragEvent('drop', { dataTransfer: data, bubbles: true, cancelable: true }));
    }, PNG.toString('base64'));
    await expect(page.getByRole('img', { name: en('up.previewLabel') })).toBeVisible();
  });

  test('cancel sends nothing; the tile comes back', async ({ page }) => {
    const mock = await openUpload(page);
    await pickPng(page);
    await page.getByRole('button', { name: en('up.cancel') }).click();
    await expect(page.locator('.up-tile')).toBeVisible();
    expect(mock.shelfUploads).toHaveLength(0);
  });

  test('a file that is not a picture (SVG, text) is refused in the browser, before any request', async ({ page }) => {
    const mock = await openUpload(page);
    await fileInput(page).setInputFiles({ name: 'logo.svg', mimeType: 'image/svg+xml', buffer: Buffer.from('<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>') });
    await expect(alertOf(page)).toContainText(en('up.errType'));
    await fileInput(page).setInputFiles({ name: 'photo.png', mimeType: 'image/png', buffer: Buffer.from('<html>not a png</html>') });
    await expect(alertOf(page)).toContainText(en('up.errType'));
    // A real PNG that is cut short cannot be decoded: "Save it as JPEG".
    await fileInput(page).setInputFiles({ name: 'cut.png', mimeType: 'image/png', buffer: PNG.subarray(0, 40) });
    await expect(alertOf(page)).toContainText(en('up.errDecode'));
    expect(mock.shelfUploads).toHaveLength(0);
    await expect(page.getByRole('img', { name: en('up.previewLabel') })).toHaveCount(0);
  });

  const refusals = [
    ['shelf_full', 'up.errShelfFull', { max: 100 }],
    ['too_many_uploads', 'up.errToday', { max: 50 }],
    ['too_large', 'up.errTooLarge', {}],
    ['unsupported_type', 'up.errType', {}],
    ['upload_failed', 'up.errFailed', {}],
    ['forbidden', 'media.errForbidden', {}],
    ['bad_request', 'media.errInvalid', {}],
  ] as const;
  for (const [code, key, values] of refusals) {
    test(`the function's ${code} shows its own message and keeps the preview`, async ({ page }) => {
      const mock = await openUpload(page, { pictureFunction: { upload: code } });
      await pickPng(page);
      await page.getByRole('button', { name: en('up.upload') }).click();
      await expect(alertOf(page)).toContainText(en(key, values));
      await expect(page.getByRole('img', { name: en('up.previewLabel') })).toBeVisible();
      await expect(cards(page)).toHaveCount(0);
      // The server's own words never reach the page.
      expect(await page.locator('.up').innerText()).not.toContain(code);
      // Trying again works once the server does.
      mock.set({ pictureFunction: { upload: 'ok' } });
      await page.getByRole('button', { name: en('up.upload') }).click();
      await expect(cards(page)).toHaveCount(1);
    });
  }

  test('a network failure says offline and keeps the preview', async ({ page }) => {
    await openUpload(page, { pictureFunction: { upload: 'unreachable' } });
    await pickPng(page);
    await page.getByRole('button', { name: en('up.upload') }).click();
    await expect(alertOf(page)).toContainText(en('up.errOffline'));
    await expect(page.getByRole('img', { name: en('up.previewLabel') })).toBeVisible();
  });

  test('uploads off: the tile goes away quietly', async ({ page }) => {
    await openUpload(page, { pictureFunction: { upload: 'uploads_off' } });
    await pickPng(page);
    await page.getByRole('button', { name: en('up.upload') }).click();
    await expect(page.locator('.up-tile')).toHaveCount(0);
    await expect(page.locator('.up').getByRole('alert')).toHaveCount(0);
    await expect(page.locator('.up')).toContainText(en('up.off'));
    // The rest of the page still works.
    await expect(page.getByRole('tab', { name: en('pic.tabShelf') })).toBeVisible();
  });

  test('a busy state shows while it uploads', async ({ page }) => {
    await openUpload(page, { pictureFunction: { delayMs: 600 } });
    await pickPng(page);
    await page.getByRole('button', { name: en('up.upload') }).click();
    await expect(page.getByRole('button', { name: en('up.uploading') })).toBeDisabled();
    await expect(cards(page)).toHaveCount(1);
  });

  test('with 6 pictures the upload stays on the shelf only, and says so', async ({ page }) => {
    const six = ['ek-0055', 'ek-0056', 'ek-0101'].flatMap((k) => [`exercises/${k}-tension`, `exercises/${k}-relaxation`]).map((id, i) => ({ gym_id: GYM_A.id, exercise_id: 'flat_db_press', public_id: id, position: i + 1 }));
    const mock = await openUpload(page, { pictures: six });
    await pickPng(page);
    await page.getByRole('button', { name: en('up.upload') }).click();
    await expect(page.getByText(en('up.addedShelfOnly'))).toBeVisible();
    await expect(cards(page)).toHaveCount(6);
    expect(mock.shelf).toHaveLength(1);
  });

  test('offline: the tile is disabled with the reason', async ({ page, context }) => {
    await openUpload(page);
    await expect(page.locator('.up-tile')).toBeEnabled();
    await context.setOffline(true);
    await expect(page.locator('.up-tile')).toBeDisabled();
    await expect(page.locator('.up')).toContainText(en('up.offline'));
    await context.setOffline(false);
    await expect(page.locator('.up-tile')).toBeEnabled();
  });

  test('a forbidden shelf read shows the error with a retry', async ({ page }) => {
    await openUpload(page, { pictureFunction: { list: 'forbidden' } });
    await page.getByRole('tab', { name: en('pic.tabShelf') }).click();
    await expect(page.getByRole('button', { name: en('state.retry') })).toBeVisible();
  });
});

test.describe('your pictures (the shelf)', () => {
  // A fresh copy per test: the fake server changes the rows it is given.
  const seedShelf = () => [shelfRow(ID_2, '2026-12-19T10:00:00Z'), shelfRow(ID_1, '2026-12-20T10:00:00Z')];

  test('newest first; add to the list; delete asks and says how many exercises use it', async ({ page }) => {
    const mock = await open(page, {
      path: PATH,
      shelf: seedShelf(),
      pictures: [
        { gym_id: GYM_A.id, exercise_id: 'flat_db_press', public_id: `gym-pictures/${ID_1}`, position: 1 },
        { gym_id: GYM_A.id, exercise_id: 'leg_press', public_id: `gym-pictures/${ID_1}`, position: 1 },
      ],
    });
    await expect(cards(page)).toHaveCount(1);
    await page.getByRole('tab', { name: en('pic.tabShelf') }).click();
    await expect(shelfCards(page)).toHaveCount(2);
    await expect(shelfCards(page).first()).toHaveAttribute('data-shelf', ID_1);
    await expect(shelfCards(page).first()).toContainText(translate('en', 'up.usedBy', { n: 2 }));
    await expect(shelfCards(page).nth(1)).toContainText(en('up.unused'));

    await page.getByRole('button', { name: en('up.addToListLabel', { n: 2 }) }).click();
    await expect(cards(page)).toHaveCount(2);
    await expect(page.getByText(en('pic.unsaved'))).toBeVisible();

    await page.getByRole('button', { name: en('up.delete', { n: 1 }) }).click();
    const dialog = page.getByRole('dialog');
    await expect(dialog).toContainText(en('up.deleteTitle'));
    await expect(dialog).toContainText(translate('en', 'up.deleteBodyUsed', { n: 2 }));
    await dialog.getByRole('button', { name: en('up.deleteAction') }).click();
    await expect(shelfCards(page)).toHaveCount(1);
    await expect(page.getByText(en('up.deleted'))).toBeVisible();
    expect(mock.shelf.map((r) => r.id)).toEqual([ID_2]);
    // It left this exercise's list too (the picture added from the shelf is still there, unsaved).
    await expect(cards(page)).toHaveCount(1);
    expect(mock.pictures.some((p) => p.public_id === `gym-pictures/${ID_1}`)).toBe(false);
  });

  test('empty shelf', async ({ page }) => {
    await open(page, { path: PATH });
    await page.getByRole('tab', { name: en('pic.tabShelf') }).click();
    await expect(page.getByText(en('up.shelfEmptyTitle'))).toBeVisible();
    await expect(page.getByText(en('up.shelfCount', { count: 0, max: 100 }))).toBeVisible();
  });

  test('a refused delete keeps the picture', async ({ page }) => {
    const mock = await open(page, { path: PATH, shelf: seedShelf(), pictureFunction: { delete: 'forbidden' } });
    await page.getByRole('tab', { name: en('pic.tabShelf') }).click();
    await page.getByRole('button', { name: en('up.delete', { n: 1 }) }).click();
    await page.getByRole('dialog').getByRole('button', { name: en('up.deleteAction') }).click();
    await expect(page.locator('.shelf').getByRole('alert')).toContainText(en('media.errForbidden'));
    await expect(shelfCards(page)).toHaveCount(2);
    expect(mock.shelf).toHaveLength(2);
  });

  test('the shelf can fail to load and be retried', async ({ page }) => {
    const mock = await open(page, { path: PATH, shelf: seedShelf(), pictureFunction: { list: 'fails' } });
    await page.getByRole('tab', { name: en('pic.tabShelf') }).click();
    await expect(page.getByRole('button', { name: en('state.retry') })).toBeVisible();
    mock.set({ pictureFunction: {} });
    await page.getByRole('button', { name: en('state.retry') }).click();
    await expect(shelfCards(page)).toHaveCount(2);
  });

  test('a save the server asks to reload shows the reload message', async ({ page }) => {
    await open(page, { path: PATH, savePictures: 'reload_needed' });
    await openPictureLibrary(page);
    await searchLibrary(page, 'dumbbell press');
    await page.getByRole('button', { name: en('pic.addBothLabel', { name: 'Dumbbell Bench Press' }) }).click();
    await page.getByRole('button', { name: en('piclib.done') }).click();
    await page.getByRole('button', { name: en('pic.save') }).click();
    await expect(page.getByRole('alert').filter({ hasText: en('pic.reloadNeeded') })).toBeVisible();
  });

  test('Arabic: right to left, Arabic labels and plural "used by"', async ({ page }) => {
    await open(page, { path: PATH, lang: 'ar', shelf: [shelfRow(ID_1, '2026-12-20T10:00:00Z')], pictures: [{ gym_id: GYM_A.id, exercise_id: 'leg_press', public_id: `gym-pictures/${ID_1}`, position: 1 }] });
    await expect(page.locator('html')).toHaveAttribute('dir', 'rtl');
    await expect(page.locator('.up-tile')).toContainText(msg('ar', 'up.tile'));
    await page.getByRole('tab', { name: msg('ar', 'pic.tabShelf') }).click();
    await expect(shelfCards(page).first()).toContainText('مستخدمة في تمرين واحد');
  });

  test('no horizontal scrolling with the preview and the shelf (phone and desktop)', async ({ page }) => {
    await open(page, { path: PATH, shelf: seedShelf() });
    await pickPng(page);
    await expect(page.getByRole('img', { name: en('up.previewLabel') })).toBeVisible();
    const overflow = () => page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
    expect(await overflow()).toBeLessThanOrEqual(0);
    await page.getByRole('button', { name: en('up.cancel') }).click();
    await page.getByRole('tab', { name: en('pic.tabShelf') }).click();
    await expect(shelfCards(page)).toHaveCount(2);
    expect(await overflow()).toBeLessThanOrEqual(0);
    if (isPhone(page)) {
      const box = await page.locator('.up-tile').boundingBox();
      expect(box?.height ?? 0).toBeGreaterThanOrEqual(44);
    }
  });

  test('a phone-sized screen (390 px) works the same', async ({ page }) => {
    await page.setViewportSize({ width: 390, height: 844 });
    await open(page, { path: PATH });
    await pickPng(page);
    await page.getByRole('button', { name: en('up.upload') }).click();
    await expect(cards(page)).toHaveCount(1);
    expect(await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth)).toBeLessThanOrEqual(0);
  });
});
