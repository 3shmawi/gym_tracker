import { createHash } from 'node:crypto';
import type { Page } from '@playwright/test';
import { CODE, dk, expect, openDesk, OWNER_PIN, signInAs, test, type Lang } from './fixtures/desk';

async function pasteCode(page: Page, lang: Lang, text: string): Promise<void> {
  await page.getByLabel(dk(lang, 'dk.pair.char', { n: 1 }), { exact: true }).focus();
  await page.evaluate((value) => {
    const data = new DataTransfer();
    data.setData('text', value);
    document.activeElement?.dispatchEvent(new ClipboardEvent('paste', { clipboardData: data, bubbles: true, cancelable: true }));
  }, text);
}

async function enterPin(page: Page, pin: string): Promise<void> {
  await page.keyboard.type(pin);
  await page.keyboard.press('Enter');
}

for (const lang of ['ar', 'en'] as const) {
  test.describe(`pairing (${lang})`, () => {
    test('code → owner PIN → restore → the lock screen, then the shell', async ({ page, desk }) => {
      await openDesk(page, desk, lang);
      await expect(page.locator('html')).toHaveAttribute('dir', lang === 'ar' ? 'rtl' : 'ltr');
      await expect(page.getByRole('heading', { level: 1, name: dk(lang, 'dk.pair.codeTitle') })).toBeVisible();
      await expect(page.getByRole('button', { name: dk(lang, 'dk.pair.continue') })).toBeDisabled();

      await pasteCode(page, lang, 'k7q-mr 2x9');
      for (const [i, char] of Array.from(CODE).entries()) await expect(page.getByLabel(dk(lang, 'dk.pair.char', { n: i + 1 }), { exact: true })).toHaveValue(char);
      await page.getByRole('button', { name: dk(lang, 'dk.pair.continue') }).click();

      await expect(page.getByRole('heading', { level: 1, name: dk(lang, 'dk.pair.pinTitle') })).toBeVisible();
      await enterPin(page, OWNER_PIN);
      await expect(page.getByRole('heading', { level: 1, name: dk(lang, 'dk.pair.pinAgain') })).toBeVisible();
      await enterPin(page, OWNER_PIN);

      await expect(page.getByRole('heading', { level: 1, name: dk(lang, 'dk.sw.title') })).toBeVisible();
      const pair = desk.calls.find((c) => c.route === 'pair');
      // The desk made its own key, saved it first, and sent only its SHA-256 (docs/designs/desk_safe_pairing.md).
      const key = desk.secrets.get('desk_key') ?? '';
      expect(key).toMatch(/^[A-Za-z0-9_-]{43}$/);
      expect(pair?.body).toEqual({ code: CODE, device_name: dk(lang, 'dk.pair.deviceDefault'), key_hash: createHash('sha256').update(key).digest('hex') });

      await signInAs(page, dk(lang, 'dk.sw.role.owner'), OWNER_PIN);
      await expect(page.getByRole('navigation', { name: dk(lang, 'dk.nav.label') })).toBeVisible();
      await expect(page.getByRole('heading', { name: dk(lang, 'dk.today.title') })).toBeVisible();
      // the PIN and the code are nowhere in the page
      expect(await page.content()).not.toContain(OWNER_PIN);
      expect(await page.content()).not.toContain(CODE);
    });

    test('two different PINs start again and nothing is sent to the server', async ({ page, desk }) => {
      await openDesk(page, desk, lang);
      await pasteCode(page, lang, CODE);
      await page.getByRole('button', { name: dk(lang, 'dk.pair.continue') }).click();
      await enterPin(page, '123456');
      await enterPin(page, '123457');
      await expect(page.getByRole('alert')).toHaveText(dk(lang, 'dk.pair.pinMismatch'));
      expect(desk.calls.filter((c) => c.route === 'pair')).toHaveLength(0);
    });

    for (const [status, error, key] of [
      [404, 'code_unknown', 'dk.pair.err.code_unknown'],
      [410, 'code_expired', 'dk.pair.err.code_expired'],
      [409, 'code_used', 'dk.pair.err.code_used'],
    ] as const) {
      test(`a ${error} code sends the person back to the code with the message`, async ({ page, desk }) => {
        desk.pairError = { status, error };
        await openDesk(page, desk, lang);
        await pasteCode(page, lang, CODE);
        await page.getByRole('button', { name: dk(lang, 'dk.pair.continue') }).click();
        await enterPin(page, OWNER_PIN);
        await enterPin(page, OWNER_PIN);
        await expect(page.getByRole('heading', { level: 1, name: dk(lang, 'dk.pair.codeTitle') })).toBeVisible();
        await expect(page.getByRole('alert')).toHaveText(dk(lang, key));
      });
    }

    test('no internet while pairing: the message and a retry that goes through', async ({ page, desk }) => {
      desk.apiDown = true;
      await openDesk(page, desk, lang);
      await pasteCode(page, lang, CODE);
      await page.getByRole('button', { name: dk(lang, 'dk.pair.continue') }).click();
      await enterPin(page, OWNER_PIN);
      await enterPin(page, OWNER_PIN);
      await expect(page.getByRole('alert')).toHaveText(dk(lang, 'dk.pair.err.offline'));
      desk.apiDown = false;
      await page.getByRole('button', { name: dk(lang, 'dk.retry') }).click();
      await expect(page.getByRole('heading', { level: 1, name: dk(lang, 'dk.sw.title') })).toBeVisible();
    });
  });
}
