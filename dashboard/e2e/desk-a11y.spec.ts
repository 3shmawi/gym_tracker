import AxeBuilder from '@axe-core/playwright';
import type { Page } from '@playwright/test';
import { ANA_PIN, CODE, dk, expect, openDesk, OWNER_PIN, signInAs, test, type DeskFake, type Lang, type Seed, type Theme } from './fixtures/desk';

const TAGS = ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'];

interface Screen {
  name: string;
  /** Prepares the fake desk before the page opens. */
  setup?: (desk: DeskFake) => Promise<void> | void;
  seed?: Seed;
  /** Gets the screen on show; ends when it is ready to check. */
  open: (page: Page, lang: Lang, desk: DeskFake) => Promise<void>;
}

const heading = (page: Page, lang: Lang, key: Parameters<typeof dk>[1], level?: number) =>
  expect(page.getByRole('heading', { name: dk(lang, key), ...(level === undefined ? {} : { level }) }).first()).toBeVisible();

async function pasteCode(page: Page, lang: Lang): Promise<void> {
  await page.getByLabel(dk(lang, 'dk.pair.char', { n: 1 }), { exact: true }).focus();
  await page.evaluate((value) => {
    const data = new DataTransfer();
    data.setData('text', value);
    document.activeElement?.dispatchEvent(new ClipboardEvent('paste', { clipboardData: data, bubbles: true, cancelable: true }));
  }, CODE);
}

async function toPinStep(page: Page, lang: Lang): Promise<void> {
  await pasteCode(page, lang);
  await page.getByRole('button', { name: dk(lang, 'dk.pair.continue') }).click();
  await heading(page, lang, 'dk.pair.pinTitle', 1);
}

const signedIn = async (page: Page, lang: Lang): Promise<void> => {
  await signInAs(page, 'Ana', ANA_PIN);
  await expect(page.getByRole('navigation', { name: dk(lang, 'dk.nav.label') })).toBeVisible();
};

const backupPage = async (page: Page, lang: Lang): Promise<void> => {
  await signedIn(page, lang);
  await page.getByRole('button', { name: dk(lang, 'dk.nav.backup') }).click();
  await heading(page, lang, 'dk.bk.live.title');
};

const screens: Screen[] = [
  { name: 'pairing: code', open: (page, lang) => heading(page, lang, 'dk.pair.codeTitle', 1) },
  {
    name: 'pairing: code with an error',
    setup: (desk) => {
      desk.pairError = { status: 410, error: 'code_expired' };
    },
    open: async (page, lang) => {
      await toPinStep(page, lang);
      await page.keyboard.type(OWNER_PIN);
      await page.keyboard.press('Enter');
      await page.keyboard.type(OWNER_PIN);
      await page.keyboard.press('Enter');
      await expect(page.getByRole('alert')).toHaveText(dk(lang, 'dk.pair.err.code_expired'));
    },
  },
  {
    name: 'pairing: owner PIN',
    open: async (page, lang) => {
      await toPinStep(page, lang);
      await page.keyboard.type('123');
    },
  },
  {
    name: 'pairing: PINs differ',
    open: async (page, lang) => {
      await toPinStep(page, lang);
      await page.keyboard.type('123456');
      await page.keyboard.press('Enter');
      await page.keyboard.type('123457');
      await page.keyboard.press('Enter');
      await expect(page.getByRole('alert')).toHaveText(dk(lang, 'dk.pair.pinMismatch'));
    },
  },
  {
    name: 'pairing: restore failed, retry offered',
    setup: (desk) => {
      desk.apiDown = true;
    },
    open: async (page, lang) => {
      await toPinStep(page, lang);
      for (let i = 0; i < 2; i += 1) {
        await page.keyboard.type(OWNER_PIN);
        await page.keyboard.press('Enter');
      }
      await expect(page.getByRole('alert')).toHaveText(dk(lang, 'dk.pair.err.offline'));
    },
  },
  { name: 'lock screen', seed: {}, open: (page, lang) => heading(page, lang, 'dk.sw.title', 1) },
  {
    name: 'lock screen: wrong PIN',
    seed: {},
    open: async (page, lang) => {
      await signInAs(page, 'Ana', '222222');
      await expect(page.getByRole('alert')).toHaveText(dk(lang, 'dk.sw.wrong', { n: 4 }));
    },
  },
  {
    name: 'lock screen: locked out with a countdown',
    seed: {},
    open: async (page, lang) => {
      for (let i = 0; i < 5; i += 1) await signInAs(page, 'Ana', '222222');
      await expect(page.getByRole('timer')).toBeVisible();
      await heading(page, lang, 'dk.lock.title');
    },
  },
  {
    name: 'shell: today with a trial, a retired desk, a wrong clock and Cloud ended',
    seed: { license: 'none', pairedAgo: 9 * 86_400_000 },
    setup: (desk) => {
      desk.status = { ...desk.status, desk_state: 'retired', server_time: Date.now() - 3 * 3_600_000, cloud_until: '2020-01-01T00:00:00Z' };
    },
    open: async (page, lang) => {
      await signedIn(page, lang);
      await expect(page.locator('.dk-banner')).toHaveCount(4);
    },
  },
  {
    name: 'shell: offline',
    seed: {},
    setup: (desk) => {
      desk.apiDown = true;
    },
    open: async (page, lang) => {
      await signedIn(page, lang);
      await expect(page.locator('.dk-banner.info')).toContainText(dk(lang, 'dk.banner.offline.title'));
    },
  },
  {
    name: 'shell: sync error chip (refused operations)',
    seed: { refused: 2 },
    open: async (page, lang) => {
      await signedIn(page, lang);
      await expect(page.locator('.dk-chip.error')).toBeVisible();
    },
  },
  {
    name: 'shell: settings placeholder',
    seed: {},
    open: async (page, lang) => {
      await signedIn(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.settings') }).click();
      await heading(page, lang, 'dk.settings.title');
    },
  },
  {
    name: 'shell: switch staff (F12)',
    seed: {},
    open: async (page, lang) => {
      await signedIn(page, lang);
      await page.keyboard.press('F12');
      await expect(page.getByRole('dialog')).toBeVisible();
      await page.keyboard.type('11');
    },
  },
  {
    name: 'shell: locked (revoked) PC',
    seed: { meta: { desk_state: 'revoked' } },
    open: async (page, lang) => {
      await signedIn(page, lang);
      await expect(page.getByRole('heading', { name: dk(lang, 'dk.revoked.title') }).last()).toBeVisible();
    },
  },
  { name: 'backup', seed: { copies: 2, refused: 2, meta: { backup_extra_dir: 'E:\\Azm Backups' } }, open: backupPage },
  { name: 'backup: nothing yet', seed: { meta: { last_local_copy_at: '', last_snapshot_at: '' } }, open: backupPage },
  { name: 'backup: read-only after the trial', seed: { license: 'none', pairedAgo: 30 * 86_400_000, copies: 1 }, open: backupPage },
  {
    name: 'backup: owner PIN dialog',
    seed: { copies: 1 },
    open: async (page, lang) => {
      await backupPage(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.bk.restore.action') }).click();
      const dialog = page.getByRole('dialog', { name: dk(lang, 'dk.owner.title') });
      await dialog.getByLabel(dk(lang, 'dk.owner.label'), { exact: true }).fill('000000');
      await page.keyboard.press('Enter');
      await expect(dialog.getByRole('alert')).toBeVisible();
    },
  },
  {
    name: 'repair mode',
    seed: { copies: 1, integrity: 'corrupt' },
    open: (page, lang) => heading(page, lang, 'dk.repair.title'),
  },
];

for (const lang of ['ar', 'en'] as const) {
  for (const theme of ['light', 'dark'] as const satisfies readonly Theme[]) {
    test.describe(`desk a11y: ${lang}, ${theme}`, () => {
      for (const screen of screens) {
        test(screen.name, async ({ page, desk }) => {
          if (screen.seed !== undefined) await desk.seed(screen.seed);
          await screen.setup?.(desk);
          await openDesk(page, desk, lang, theme);
          await screen.open(page, lang, desk);
          expect(await page.locator('html').getAttribute('dir')).toBe(lang === 'ar' ? 'rtl' : 'ltr');
          expect(await page.locator('html').getAttribute('data-theme')).toBe(theme);
          // Nothing is cut off at the smallest window (1366x768): no sideways scroll.
          expect(await page.evaluate(() => document.documentElement.scrollWidth <= document.documentElement.clientWidth)).toBe(true);
          const results = await new AxeBuilder({ page }).withTags(TAGS).analyze();
          expect(results.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`)).toEqual([]);
        });
      }
    });
  }
}
