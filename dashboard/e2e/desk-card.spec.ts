import AxeBuilder from '@axe-core/playwright';
import type { Page } from '@playwright/test';
import { dk, expect, openDesk, OWNER_PIN, signInReady, test, type Lang } from './fixtures/desk';

interface Printed {
  sheets: number;
  slots: { blank: boolean; name: string | null; code: string | null }[];
  /** The body's children that are shown (display not none) at the moment of printing. */
  shown: string[];
  /** Whether the .dk-print sheet itself is displayed. */
  sheetShown: boolean;
}

declare global {
  interface Window {
    __prints: Printed[];
  }
}

/** Replaces window.print: it records what the page holds while "printing", then fires `afterprint` like a real print window. */
async function stubPrint(page: Page): Promise<void> {
  await page.addInitScript(() => {
    window.__prints = [];
    window.print = () => {
      const sheet = document.querySelector('.dk-print');
      window.__prints.push({
        sheets: document.querySelectorAll('.dk-print .dk-sheet').length,
        slots: Array.from(document.querySelectorAll('.dk-print .dk-slot')).map((slot) => ({
          blank: slot.classList.contains('blank'),
          name: slot.querySelector('.dk-mcard-name')?.textContent ?? null,
          code: slot.querySelector('.dk-mcard-code')?.textContent ?? null,
        })),
        shown: Array.from(document.body.children)
          .filter((el) => getComputedStyle(el).display !== 'none')
          .map((el) => el.className),
        sheetShown: sheet !== null && getComputedStyle(sheet).display !== 'none',
      });
      setTimeout(() => window.dispatchEvent(new Event('afterprint')), 0);
    };
  });
}

const toMembers = async (page: Page, lang: Lang): Promise<void> => {
  await signInReady(page, 'Owner', OWNER_PIN);
  await page.getByRole('button', { name: dk(lang, 'dk.nav.members') }).click();
};

for (const lang of ['ar', 'en'] as const) {
  test.describe(`desk member cards (${lang})`, () => {
    test('print one card from slot 3: two blanks, then the card', async ({ page, desk }) => {
      await desk.seed();
      const made = await desk.member('Mona Said', { start: 0, pay: 50_000 });
      await stubPrint(page);
      await openDesk(page, desk, lang);
      await toMembers(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.card.open') }).click();
      const dialog = page.getByRole('dialog', { name: dk(lang, 'dk.card.title') });
      await expect(dialog).toBeVisible();
      await dialog.getByRole('button', { name: dk(lang, 'dk.card.slot', { n: 3 }) }).click();
      await expect(dialog.getByRole('button', { name: dk(lang, 'dk.card.slot', { n: 3 }) })).toHaveAttribute('aria-pressed', 'true');

      // Print media hides the dialog itself, so Print is pressed with the keyboard (Ctrl+P).
      await page.emulateMedia({ media: 'print' });
      await page.keyboard.press('Control+p');
      await page.waitForFunction(() => window.__prints.length === 1);
      await page.emulateMedia({ media: null });

      const [printed] = await page.evaluate(() => window.__prints);
      expect(printed?.sheets).toBe(1);
      expect(printed?.slots).toHaveLength(8);
      expect(printed?.slots.slice(0, 2).every((s) => s.blank)).toBe(true);
      expect(printed?.slots[2]).toEqual({ blank: false, name: 'Mona Said', code: made.barcode });
      expect(printed?.slots.slice(3).every((s) => s.blank)).toBe(true);
      // In print media only the sheet is shown.
      expect(printed?.shown).toEqual(['dk-print-host']);
      expect(printed?.sheetShown).toBe(true);

      // Afterwards the sheet is gone, the dialog closed, and the next dialog opens on slot 4.
      await expect(page.locator('.dk-print')).toHaveCount(0);
      await expect(dialog).toBeHidden();
      await page.getByRole('button', { name: dk(lang, 'dk.card.open') }).click();
      await expect(page.getByRole('button', { name: dk(lang, 'dk.card.slot', { n: 4 }) })).toHaveAttribute('aria-pressed', 'true');
    });

    test('Ctrl+P in the dialog prints; Esc does not', async ({ page, desk }) => {
      await desk.seed();
      await desk.member('Mona Said', { start: 0 });
      await stubPrint(page);
      await openDesk(page, desk, lang);
      await toMembers(page, lang);
      const dialog = page.getByRole('dialog', { name: dk(lang, 'dk.card.title') });
      await page.getByRole('button', { name: dk(lang, 'dk.card.open') }).click();
      await expect(dialog).toBeVisible();
      await page.keyboard.press('Escape');
      await expect(page.getByRole('dialog')).toBeHidden();
      expect(await page.evaluate(() => window.__prints.length)).toBe(0);
      await page.getByRole('button', { name: dk(lang, 'dk.card.open') }).click();
      // The dialog's key handler is attached once it is shown.
      await expect(dialog).toBeVisible();
      await page.keyboard.press('Control+p');
      await page.waitForFunction(() => window.__prints.length === 1);
    });

    test('save as picture draws a real PNG and the dialog has no a11y violations with the new buttons', async ({ page, desk }) => {
      await desk.seed();
      const made = await desk.member('Mona Said', { start: 0, phone: '01012345678' });
      await openDesk(page, desk, lang);
      await toMembers(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.card.open') }).click();
      const dialog = page.getByRole('dialog', { name: dk(lang, 'dk.card.title') });
      await expect(dialog.getByRole('button', { name: dk(lang, 'dk.card.whatsapp') })).toBeEnabled();
      const axe = await new AxeBuilder({ page }).include('[role=dialog]').analyze();
      expect(axe.violations).toEqual([]);
      await dialog.getByRole('button', { name: dk(lang, 'dk.card.saveImage') }).click();
      await expect(page.getByText(dk(lang, 'dk.card.saved', { file: `azm-card-${made.barcode}.png` }))).toBeVisible();
      expect(desk.savedCards).toHaveLength(1);
      expect(desk.savedCards[0]?.barcode).toBe(made.barcode);
      expect(desk.savedCards[0]?.length).toBeGreaterThan(2000);
    });

    test('batch: 9 selected members print on 2 sheets, in list order', async ({ page, desk }) => {
      await desk.seed();
      for (let i = 1; i <= 9; i += 1) await desk.member(`Member ${String(i).padStart(2, '0')}`);
      await stubPrint(page);
      await openDesk(page, desk, lang);
      await toMembers(page, lang);
      await expect(page.locator('.dk-table tbody tr')).toHaveCount(9);
      await page.getByRole('checkbox', { name: dk(lang, 'dk.members.selectAll') }).check();
      await expect(page.locator('.dk-selbar')).toContainText(dk(lang, 'dk.members.selected', { n: 9, m: 2 }));
      const listed = await page.locator('.dk-table tbody th b').allTextContents();

      await page.getByRole('button', { name: dk(lang, 'dk.members.printN', { n: 9 }) }).click();
      await page.waitForFunction(() => window.__prints.length === 1);
      const [printed] = await page.evaluate(() => window.__prints);
      expect(printed?.sheets).toBe(2);
      expect(printed?.slots).toHaveLength(16);
      expect(printed?.slots.slice(0, 9).map((s) => s.name)).toEqual(listed);
      expect(printed?.slots.slice(9).every((s) => s.blank)).toBe(true);
      await expect(page.locator('.dk-print')).toHaveCount(0);
    });
  });
}
