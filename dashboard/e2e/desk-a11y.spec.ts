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

// ---- W2b-1: Today, Check-in, Members ----

const asOwner = async (page: Page, lang: Lang): Promise<void> => {
  await signInAs(page, 'Owner', OWNER_PIN);
  await expect(page.getByRole('navigation', { name: dk(lang, 'dk.nav.label') })).toBeVisible();
};

const gym = async (desk: DeskFake): Promise<void> => {
  await desk.member('Ahmed Fresh', { start: 0, pay: 20_000, phone: '01000000001' });
  await desk.member('Soon Sara', { start: -25, days: 30, pay: 50_000 });
  await desk.member('Old Omar', { start: -20, days: 10 });
  await desk.member('محمد عبد الرحمن', { start: -2, pay: 50_000 });
  await desk.member('Nobody Nour');
};

const toCheckIn = async (page: Page, lang: Lang): Promise<void> => {
  await asOwner(page, lang);
  await page.keyboard.press('F2');
  await expect(page.getByLabel(dk(lang, 'dk.ci.scan.label'))).toBeFocused();
};

const scanCard = async (page: Page, text: string): Promise<void> => {
  await page.keyboard.type(text);
  await page.keyboard.press('Enter');
  if (/^A\d+$/.test(text)) {
    // A card is done once the result card shows and the field is ready for the next one.
    await expect(page.locator('.dk-result-wrap')).toBeVisible();
    await expect(page.locator('input[data-scan]')).toHaveValue('');
    await expect(page.locator('input[data-scan]')).toBeFocused();
  }
};

const toMembers = async (page: Page, lang: Lang): Promise<void> => {
  await asOwner(page, lang);
  await page.getByRole('button', { name: dk(lang, 'dk.nav.members') }).click();
};

const newScreens: Screen[] = [
  {
    name: 'today: empty gym',
    seed: {},
    open: async (page, lang) => {
      await asOwner(page, lang);
      await heading(page, lang, 'dk.today.empty.title');
    },
  },
  {
    name: 'today: numbers, latest check-ins, subscriptions',
    seed: {},
    setup: async (desk) => {
      await gym(desk);
    },
    open: async (page, lang) => {
      await toCheckIn(page, lang);
      await scanCard(page, 'A00000001');
      await scanCard(page, 'A00000003');
      await page.getByRole('button', { name: dk(lang, 'dk.nav.today'), exact: true }).click();
      await expect(page.locator('.dk-rows li')).toHaveCount(2);
      await expect(page.locator('.dk-donut svg')).toBeVisible();
    },
  },
  {
    name: 'today: could not load, retry offered',
    seed: {},
    setup: (desk) => {
      desk.failReads = /FROM customers WHERE archived_at IS NULL/;
    },
    open: async (page, lang) => {
      await asOwner(page, lang);
      await expect(page.getByRole('button', { name: dk(lang, 'dk.retry') })).toBeVisible();
    },
  },
  { name: 'check-in: ready', seed: {}, open: toCheckIn },
  {
    name: 'check-in: allowed',
    seed: {},
    setup: gym,
    open: async (page, lang) => {
      await toCheckIn(page, lang);
      await scanCard(page, 'A00000001');
      await expect(page.locator('.dk-result.tone-ok')).toBeVisible();
    },
  },
  {
    name: 'check-in: already in',
    seed: {},
    setup: gym,
    open: async (page, lang) => {
      await toCheckIn(page, lang);
      await scanCard(page, 'A00000001');
      await expect(page.locator('.dk-result.tone-ok')).toBeVisible();
      await scanCard(page, 'A00000001');
      await expect(page.locator('.dk-result.tone-keep')).toBeVisible();
    },
  },
  {
    name: 'check-in: refused, let in offered',
    seed: {},
    setup: gym,
    open: async (page, lang) => {
      await toCheckIn(page, lang);
      await scanCard(page, 'A00000003');
      await expect(page.locator('.dk-result.tone-err')).toBeVisible();
    },
  },
  {
    name: 'check-in: refused, no subscription, and a let-in reason dialog with an error',
    seed: {},
    setup: gym,
    open: async (page, lang) => {
      await toCheckIn(page, lang);
      await scanCard(page, 'A00000005');
      await expect(page.locator('.dk-result.tone-quiet')).toBeVisible();
      await page.keyboard.press('F8');
      await page.keyboard.press('Enter');
      await expect(page.getByRole('dialog').getByRole('alert')).toBeVisible();
    },
  },
  {
    name: 'check-in: unknown card',
    seed: {},
    open: async (page, lang) => {
      await toCheckIn(page, lang);
      await scanCard(page, 'A99999999');
      await expect(page.locator('.dk-result.tone-quiet')).toBeVisible();
    },
  },
  {
    name: 'check-in: pick a member by name',
    seed: {},
    setup: gym,
    open: async (page, lang) => {
      await toCheckIn(page, lang);
      await scanCard(page, 'o');
      await expect(page.locator('.dk-matches li').first()).toBeVisible();
    },
  },
  {
    name: 'check-in: owner PIN needed for a let-in (staff)',
    seed: {},
    setup: gym,
    open: async (page, lang) => {
      await signedIn(page, lang);
      await page.keyboard.press('F2');
      await expect(page.getByLabel(dk(lang, 'dk.ci.scan.label'))).toBeFocused();
      await scanCard(page, 'A00000003');
      await page.keyboard.press('F8');
      await expect(page.getByRole('dialog', { name: dk(lang, 'dk.owner.title') })).toBeVisible();
    },
  },
  {
    name: 'check-in: void reason dialog',
    seed: {},
    setup: gym,
    open: async (page, lang) => {
      await toCheckIn(page, lang);
      await scanCard(page, 'A00000001');
      await page.getByRole('button', { name: dk(lang, 'dk.ci.void.row', { name: 'Ahmed Fresh' }) }).click();
      await expect(page.getByRole('dialog')).toBeVisible();
    },
  },
  {
    name: 'check-in: read-only after the trial',
    seed: { license: 'none', pairedAgo: 30 * 86_400_000 },
    open: async (page, lang) => {
      await signedIn(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.checkin') }).click();
      await expect(page.getByLabel(dk(lang, 'dk.ci.scan.label'))).toBeDisabled();
    },
  },
  {
    name: 'members: list and member panel',
    seed: {},
    setup: gym,
    open: async (page, lang) => {
      await toMembers(page, lang);
      await expect(page.locator('.dk-table tbody tr')).toHaveCount(5);
      await expect(page.locator('.dk-panel h2')).toBeVisible();
    },
  },
  {
    name: 'members: payments tab and a debt',
    seed: {},
    setup: gym,
    open: async (page, lang) => {
      await toMembers(page, lang);
      await page.getByRole('button', { name: new RegExp(dk(lang, 'dk.members.tab.debt')) }).click();
      await page.getByRole('tab', { name: dk(lang, 'dk.mp.tab.payments') }).click();
      await expect(page.locator('#dk-mp-body li')).toHaveCount(1);
    },
  },
  {
    name: 'members: empty',
    seed: {},
    open: async (page, lang) => {
      await toMembers(page, lang);
      await heading(page, lang, 'dk.members.empty.title');
    },
  },
  {
    name: 'members: nothing matches the search',
    seed: {},
    setup: gym,
    open: async (page, lang) => {
      await toMembers(page, lang);
      await page.getByRole('searchbox', { name: dk(lang, 'dk.members.search') }).fill('zzzz');
      await heading(page, lang, 'dk.members.noMatch');
    },
  },
  {
    name: 'members: top-bar search with text',
    seed: {},
    open: async (page, lang) => {
      await asOwner(page, lang);
      await page.keyboard.press('Control+k');
      await page.keyboard.type('mona');
    },
  },
  {
    name: 'members: new member form with an error',
    seed: {},
    open: async (page, lang) => {
      await asOwner(page, lang);
      await page.keyboard.press('F3');
      await page.keyboard.press('Enter');
      await expect(page.getByRole('dialog').getByRole('alert')).toHaveText(dk(lang, 'dk.err.required'));
    },
  },
  {
    name: 'members: delete confirmation',
    seed: {},
    setup: gym,
    open: async (page, lang) => {
      await toMembers(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.mp.delete') }).click();
      await expect(page.getByRole('dialog', { name: dk(lang, 'dk.mp.delete.title') })).toBeVisible();
    },
  },
  {
    name: 'members: read-only after the trial',
    seed: { license: 'none', pairedAgo: 30 * 86_400_000 },
    open: async (page, lang) => {
      await signedIn(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.members') }).click();
      await heading(page, lang, 'dk.members.empty.title');
    },
  },
];
screens.push(...newScreens);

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
