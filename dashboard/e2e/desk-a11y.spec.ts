import { join } from 'node:path';
import AxeBuilder from '@axe-core/playwright';
import type { Page } from '@playwright/test';
import { ANA_PIN, CODE, dk, expect, openDesk, OWNER_PIN, signInAs, test, type DeskFake, type Lang, type Seed, type Theme } from './fixtures/desk';

/** Set DESK_SHOTS=<folder> (npm run desk:shots) to also save every screen as a picture for a visual review. */
const SHOTS = process.env.DESK_SHOTS;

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

const importPage = async (page: Page, lang: Lang): Promise<void> => {
  await backupPage(page, lang);
  await page.getByRole('button', { name: dk(lang, 'dk.imp.card.open') }).click();
  const dialog = page.getByRole('dialog', { name: dk(lang, 'dk.owner.title') });
  await dialog.getByLabel(dk(lang, 'dk.owner.label'), { exact: true }).fill(OWNER_PIN);
  await page.keyboard.press('Enter');
  await expect(page.getByTestId('imp-file')).toBeAttached();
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
      await expect(page.locator('.dk-banner')).toHaveCount(5); // the four, and the no-shift one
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
      await expect(page.locator('.dk-banner.info').first()).toContainText(dk(lang, 'dk.banner.offline.title'));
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
    name: 'shell: settings',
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
  { name: 'import: choose the file', seed: {}, open: importPage },
  {
    name: 'import: review',
    seed: {},
    open: async (page, lang) => {
      await importPage(page, lang);
      await page.getByTestId('imp-file').setInputFiles(join(process.cwd(), 'test', 'fixtures', 'import', 'gym_small.accdb'));
      await expect(page.getByTestId('imp-debt-ok')).toBeVisible();
    },
  },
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
  // ---- R2: updates ----
  {
    name: 'update: the chip is ready',
    seed: { update: { version: '1.2.0' } },
    open: async (page, lang) => {
      await signedIn(page, lang);
      await expect(page.getByTestId('dk-update')).toHaveAttribute('aria-disabled', 'false');
    },
  },
  {
    name: 'update: the chip waits for the open shift',
    seed: { update: { version: '1.2.0' } },
    setup: async (desk) => {
      await desk.shift(10_000);
    },
    open: async (page, lang) => {
      await signedIn(page, lang);
      await expect(page.getByTestId('dk-update')).toHaveAttribute('aria-disabled', 'true');
    },
  },
  {
    name: 'update: the restart dialog',
    seed: { update: { version: '1.2.0' } },
    open: async (page, lang) => {
      await signedIn(page, lang);
      await page.getByTestId('dk-update').click();
      await expect(page.getByRole('dialog', { name: dk(lang, 'dk.update.dialog.title', { version: '1.2.0' }) })).toBeVisible();
    },
  },
  {
    name: 'update: the card on Cash after the shift is closed',
    seed: { update: { version: '1.2.0' } },
    open: async (page, lang) => {
      await signedIn(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.cash') }).click();
      await expect(page.getByTestId('dk-update-card')).toBeVisible();
    },
  },
  {
    name: 'settings: updates',
    seed: { update: { version: '1.2.0' } },
    open: async (page, lang) => {
      await signedIn(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.settings') }).click();
      await expect(page.locator('#dk-set-updates')).toBeVisible();
      await expect(page.getByTestId('dk-update-version')).toHaveText('1.0.0');
    },
  },
  {
    name: 'backup: copies made before an update',
    seed: { copies: 1, preUpdate: 2 },
    open: async (page, lang) => {
      await backupPage(page, lang);
      await expect(page.getByTestId('dk-pre-update-copy')).toHaveCount(2);
    },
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
    name: 'check-in: door QR open',
    seed: { meta: { door_code: 'K7QX2MK7QX2MK7QX', door_panel_open: '1', door_code_checked_at: String(Date.now()) } },
    setup: (desk) => {
      desk.doorCode = 'K7QX2MK7QX2MK7QX';
    },
    open: async (page, lang) => {
      await toCheckIn(page, lang);
      await expect(page.locator('#dk-door svg')).toBeVisible();
      await expect(page.locator('.dk-door-cap')).toHaveText(dk(lang, 'dk.door.caption'));
    },
  },
  {
    name: 'check-in: door QR empty state',
    seed: { meta: { door_panel_open: '1' } },
    open: async (page, lang) => {
      await toCheckIn(page, lang);
      await expect(page.locator('#dk-door')).toContainText(dk(lang, 'dk.door.none'));
    },
  },
  {
    name: 'check-in: door QR replaced on the owner website',
    seed: { meta: { door_code: 'K7QX2MK7QX2MK7QX', door_panel_open: '1' } },
    setup: (desk) => {
      desk.doorCode = 'ABCDEFGHJKMNPQRS';
    },
    open: async (page, lang) => {
      await toCheckIn(page, lang);
      await expect(page.locator('#dk-door')).toContainText(dk(lang, 'dk.door.changed'));
    },
  },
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
    name: 'members: print card dialog (slot 3 picked)',
    seed: {},
    setup: gym,
    open: async (page, lang) => {
      await toMembers(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.mp.edit') }).waitFor();
      await page.getByRole('button', { name: dk(lang, 'dk.card.open') }).click();
      await page.getByRole('button', { name: dk(lang, 'dk.card.slot', { n: 3 }) }).click();
      await expect(page.getByRole('dialog', { name: dk(lang, 'dk.card.title') })).toBeVisible();
    },
  },
  {
    name: 'members: photo dialog (camera live, photo taken)',
    seed: {},
    setup: gym,
    open: async (page, lang) => {
      await toMembers(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.mp.edit') }).waitFor();
      await page.getByRole('button', { name: dk(lang, 'dk.ph.open'), exact: true }).click();
      const dialog = page.getByRole('dialog', { name: new RegExp(dk(lang, 'dk.ph.title')) });
      await expect(dialog.locator('video')).toHaveJSProperty('videoWidth', 640);
      await expect(dialog.getByRole('button', { name: new RegExp(dk(lang, 'dk.ph.take')) })).toBeEnabled();
    },
  },
  {
    name: 'members: photo dialog (picture taken, ready to use)',
    seed: {},
    setup: gym,
    open: async (page, lang) => {
      await toMembers(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.mp.edit') }).waitFor();
      await page.getByRole('button', { name: dk(lang, 'dk.ph.open'), exact: true }).click();
      const dialog = page.getByRole('dialog', { name: new RegExp(dk(lang, 'dk.ph.title')) });
      await expect(dialog.locator('video')).toHaveJSProperty('videoWidth', 640);
      await page.keyboard.press('Space');
      await expect(dialog.locator('.dk-ph-thumb')).toBeVisible();
    },
  },
  {
    name: 'members: photo dialog (camera blocked)',
    seed: {},
    setup: async (desk) => {
      desk.camera = 'blocked';
      await gym(desk);
    },
    open: async (page, lang) => {
      await toMembers(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.mp.edit') }).waitFor();
      await page.getByRole('button', { name: dk(lang, 'dk.ph.open'), exact: true }).click();
      await expect(page.getByRole('dialog').getByRole('alert')).toContainText(dk(lang, 'dk.ph.blocked.title'));
    },
  },
  {
    name: 'members: photo dialog (no camera)',
    seed: {},
    setup: async (desk) => {
      desk.camera = 'none';
      await gym(desk);
    },
    open: async (page, lang) => {
      await toMembers(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.mp.edit') }).waitFor();
      await page.getByRole('button', { name: dk(lang, 'dk.ph.open'), exact: true }).click();
      await expect(page.getByRole('dialog').getByRole('alert')).toContainText(dk(lang, 'dk.ph.none.title'));
    },
  },
  {
    name: 'members: rows selected for card printing',
    seed: {},
    setup: gym,
    open: async (page, lang) => {
      await toMembers(page, lang);
      await page.getByRole('checkbox', { name: dk(lang, 'dk.members.selectAll') }).check();
      await expect(page.locator('.dk-selbar')).toBeVisible();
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

// ---- W2b-2: the sale screen and Settings ----

/** Members -> the sale / renew button of the open member (the first row). */
const toSell = async (page: Page, lang: Lang): Promise<void> => {
  await toMembers(page, lang);
  await page.getByRole('searchbox', { name: dk(lang, 'dk.members.search') }).fill('Ahmed');
  await expect(page.locator('.dk-panel h2')).toHaveText('Ahmed Fresh');
  await page.locator('.dk-panel-acts .btn.pri').click();
  await expect(page.locator('.dk-sell h1')).toBeVisible();
  await expect(page.locator('.dk-pkg').first()).toBeVisible();
};

const toSettings = async (page: Page, lang: Lang): Promise<void> => {
  await asOwner(page, lang);
  await page.getByRole('button', { name: dk(lang, 'dk.nav.settings') }).click();
  await expect(page.getByRole('heading', { name: dk(lang, 'dk.settings.title'), level: 1 })).toBeVisible();
};

const withPackages = async (desk: DeskFake): Promise<void> => {
  await gym(desk);
};

const sellScreens: Screen[] = [
  {
    name: 'sale: new subscription, summary',
    seed: {},
    setup: withPackages,
    open: async (page, lang) => {
      await toSell(page, lang);
      await expect(page.locator('.dk-sum')).toBeVisible();
    },
  },
  {
    name: 'sale: a discount over the limit (staff) and a part payment',
    seed: {},
    setup: withPackages,
    open: async (page, lang) => {
      await signedIn(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.members') }).click();
      await page.getByRole('searchbox', { name: dk(lang, 'dk.members.search') }).fill('Ahmed');
      await expect(page.locator('.dk-panel h2')).toHaveText('Ahmed Fresh');
      await page.locator('.dk-panel-acts .btn.pri').click();
      await page.getByLabel(dk(lang, 'dk.sub.discount')).fill('300');
      await expect(page.locator('.dk-warn-strip[role=alert]')).toBeVisible();
      await page.getByLabel(dk(lang, 'dk.sub.paidNow')).fill('50');
      await expect(page.locator('.dk-debt-line')).toBeVisible();
    },
  },
  {
    name: 'sale: wrong amounts marked',
    seed: {},
    setup: withPackages,
    open: async (page, lang) => {
      await toSell(page, lang);
      await page.getByLabel(dk(lang, 'dk.sub.discount')).fill('abc');
      await page.getByLabel(dk(lang, 'dk.sub.paidNow')).fill('x1');
      await expect(page.locator('#dk-sell-discount-err')).toBeVisible();
      await expect(page.locator('#dk-sell-paid-err')).toBeVisible();
    },
  },
  {
    name: 'sale: freeze, extend and void cards',
    seed: {},
    setup: withPackages,
    open: async (page, lang) => {
      await toSell(page, lang);
      await expect(page.locator('.dk-aside-card')).toHaveCount(2);
      await page.locator('#dk-void-reason').fill('x');
      await page.locator('#dk-void-reason').fill('');
      await page.getByRole('button', { name: dk(lang, 'dk.sub.void.button'), exact: true }).click();
      await expect(page.locator('#dk-void-err')).toBeVisible();
    },
  },
  {
    name: 'sale: freeze confirmation, extend dialog with an error',
    seed: {},
    setup: withPackages,
    open: async (page, lang) => {
      await toSell(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.sub.extend') }).click();
      await page.keyboard.press('Enter');
      await expect(page.getByRole('dialog').getByRole('alert')).toBeVisible();
    },
  },
  {
    name: 'sale: no packages yet (owner)',
    seed: {},
    open: async (page, lang) => {
      await asOwner(page, lang);
      await page.keyboard.press('F3');
      await page.getByLabel(dk(lang, 'dk.mf.name')).fill('Zed Zaki');
      await page.keyboard.press('Enter');
      await expect(page.locator('.dk-panel h2')).toHaveText('Zed Zaki');
      await page.locator('.dk-panel-acts .btn.pri').click();
      await heading(page, lang, 'dk.sub.noPackages.title');
    },
  },
  {
    name: 'settings: packages, staff, discount, receipt, appearance',
    seed: {},
    setup: withPackages,
    open: async (page, lang) => {
      await toSettings(page, lang);
      await expect(page.locator('#dk-set-packages tbody tr')).not.toHaveCount(0);
      await expect(page.locator('.dk-staff-card')).toHaveCount(2);
    },
  },
  {
    name: 'settings: check-in QR, with the code form open',
    seed: {},
    open: async (page, lang) => {
      await toSettings(page, lang);
      await page.locator('#dk-set-door').getByRole('button', { name: dk(lang, 'dk.set.door.have') }).click();
      await page.getByLabel(dk(lang, 'dk.set.door.code.label')).fill('short');
      await page.keyboard.press('Enter');
      await expect(page.locator('#dk-set-door-code-err')).toHaveText(dk(lang, 'dk.door.err.invalid'));
    },
  },
  {
    name: 'settings: make a new check-in code dialog',
    seed: {},
    open: async (page, lang) => {
      await toSettings(page, lang);
      await page.locator('#dk-set-door').getByRole('button', { name: dk(lang, 'dk.set.door.make') }).click();
      await expect(page.getByRole('dialog', { name: dk(lang, 'dk.set.door.confirm.title') })).toBeVisible();
    },
  },
  {
    name: 'settings: no packages yet',
    seed: {},
    open: async (page, lang) => {
      await toSettings(page, lang);
      await expect(page.locator('#dk-set-packages')).toContainText(dk(lang, 'dk.set.pkg.empty'));
    },
  },
  {
    name: 'settings: wrong values under their fields',
    seed: {},
    open: async (page, lang) => {
      await toSettings(page, lang);
      await page.getByLabel(dk(lang, 'dk.set.disc.max')).fill('300');
      await page.getByLabel(dk(lang, 'dk.set.disc.cash')).fill('x');
      await page.locator('#dk-set-discount').getByRole('button', { name: dk(lang, 'dk.set.save') }).click();
      await expect(page.locator('#dk-set-cash-err')).toBeVisible();
    },
  },
  {
    name: 'settings: new package dialog with errors',
    seed: {},
    open: async (page, lang) => {
      await toSettings(page, lang);
      await page.locator('#dk-set-packages').getByRole('button', { name: dk(lang, 'dk.set.pkg.add') }).click();
      await page.keyboard.press('Enter');
      await expect(page.getByRole('dialog').getByRole('alert').first()).toBeVisible();
    },
  },
  {
    name: 'settings: edit package dialog',
    seed: {},
    setup: withPackages,
    open: async (page, lang) => {
      await toSettings(page, lang);
      await page.locator('#dk-set-packages tbody .dk-name-btn').first().click();
      await expect(page.getByRole('dialog', { name: dk(lang, 'dk.set.pkg.edit') })).toBeVisible();
    },
  },
  {
    name: 'settings: new staff dialog with a PIN mismatch',
    seed: {},
    open: async (page, lang) => {
      await toSettings(page, lang);
      await page.locator('#dk-set-staff').getByRole('button', { name: dk(lang, 'dk.set.staff.add') }).click();
      const form = page.getByRole('dialog', { name: dk(lang, 'dk.set.staff.new') });
      await form.getByLabel(dk(lang, 'dk.set.staff.name'), { exact: true }).fill('Nora');
      await form.getByLabel(dk(lang, 'dk.set.pin.new'), { exact: true }).fill('123456');
      await form.getByLabel(dk(lang, 'dk.set.pin.repeat'), { exact: true }).fill('123457');
      await form.getByLabel(dk(lang, 'dk.set.pin.ownerOwn'), { exact: true }).fill(OWNER_PIN);
      await page.keyboard.press('Enter');
      await expect(form.getByRole('alert')).toHaveText(dk(lang, 'dk.set.pin.mismatch'));
    },
  },
  {
    name: 'settings: change PIN dialog',
    seed: {},
    open: async (page, lang) => {
      await toSettings(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.set.staff.changePinFor', { name: 'Ana' }) }).click();
      await expect(page.getByRole('dialog')).toBeVisible();
    },
  },
  {
    name: 'settings: owner PIN needed to save (staff)',
    seed: {},
    open: async (page, lang) => {
      await signedIn(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.settings') }).click();
      await page.locator('#dk-set-packages').getByRole('button', { name: dk(lang, 'dk.set.pkg.add') }).click();
      await page.getByLabel(dk(lang, 'dk.set.pkg.name'), { exact: true }).fill('Weekly');
      await page.getByLabel(dk(lang, 'dk.set.pkg.priceField')).fill('100');
      await page.keyboard.press('Enter');
      await expect(page.getByRole('dialog', { name: dk(lang, 'dk.owner.title') })).toBeVisible();
    },
  },
];
screens.push(...sellScreens);

// ---- W3a: cash, expenses, debts ----

const toCash = async (page: Page, lang: Lang): Promise<void> => {
  await asOwner(page, lang);
  await page.getByRole('button', { name: dk(lang, 'dk.nav.cash') }).click();
};

const toExpenses = async (page: Page, lang: Lang): Promise<void> => {
  await asOwner(page, lang);
  await page.getByRole('button', { name: dk(lang, 'dk.nav.expenses') }).click();
};

const cashScreens: Screen[] = [
  {
    name: 'cash: no shift open',
    seed: {},
    open: async (page, lang) => {
      await toCash(page, lang);
      await expect(page.getByRole('button', { name: dk(lang, 'dk.cash.open'), exact: true })).toBeVisible();
    },
  },
  {
    name: 'cash: open-shift dialog',
    seed: {},
    open: async (page, lang) => {
      await toCash(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.cash.open'), exact: true }).click();
      await expect(page.getByRole('dialog', { name: dk(lang, 'dk.cash.open.title') })).toBeVisible();
    },
  },
  {
    name: 'cash: open shift, a short count over the alert, past shifts',
    seed: {},
    setup: async (desk) => {
      await desk.shift(50_000);
      await desk.expense('cleaning', 6_000);
    },
    open: async (page, lang) => {
      await toCash(page, lang);
      await page.getByLabel(dk(lang, 'dk.cash.count.label')).fill('400');
      await expect(page.locator('.dk-diff.short')).toBeVisible();
      await expect(page.locator('.dk-table.cash')).toHaveCount(0);
    },
  },
  {
    name: 'cash: a matching count and the note field',
    seed: {},
    setup: async (desk) => {
      await desk.shift(50_000);
    },
    open: async (page, lang) => {
      await toCash(page, lang);
      await page.getByLabel(dk(lang, 'dk.cash.count.label')).fill('500');
      await expect(page.locator('.dk-diff.ok')).toBeVisible();
    },
  },
  {
    name: 'cash: could not load, retry offered',
    seed: {},
    setup: (desk) => {
      desk.failReads = /c\.session_id, c\.created_at AS closed_at/;
    },
    open: async (page, lang) => {
      await toCash(page, lang);
      await expect(page.getByRole('button', { name: dk(lang, 'dk.retry') })).toBeVisible();
    },
  },
  {
    name: 'expenses: the list with a voided row and a stock-free total',
    seed: {},
    setup: async (desk) => {
      await desk.expense('rent', 800_000, { note: 'December rent', fromDrawer: false });
      await desk.expense('cleaning', 6_000, { note: 'Soap' });
      await desk.expense('maintenance', 40_000, { note: 'Belt', voided: true });
    },
    open: async (page, lang) => {
      await toExpenses(page, lang);
      await expect(page.locator('.dk-table.exp tbody tr')).toHaveCount(3);
    },
  },
  {
    name: 'expenses: empty period',
    seed: {},
    open: async (page, lang) => {
      await toExpenses(page, lang);
      await expect(page.getByText(dk(lang, 'dk.exp.none.title'))).toBeVisible();
    },
  },
  {
    name: 'expenses: the form with an error',
    seed: {},
    open: async (page, lang) => {
      await toExpenses(page, lang);
      await page.getByLabel(dk(lang, 'dk.exp.f.amount')).fill('abc');
      await page.getByRole('button', { name: dk(lang, 'dk.exp.f.submit') }).click();
      await expect(page.locator('#dk-exp-amount-err')).toBeVisible();
    },
  },
  {
    name: 'expenses: void dialog with an error',
    seed: {},
    setup: async (desk) => {
      await desk.expense('cleaning', 6_000, { note: 'Soap' });
    },
    open: async (page, lang) => {
      await toExpenses(page, lang);
      await page.getByRole('button', { name: `${dk(lang, 'dk.exp.void')}: Soap` }).click();
      await page.keyboard.press('Enter');
      await expect(page.getByRole('dialog').getByRole('alert')).toBeVisible();
    },
  },
  {
    name: 'members: collect dialog',
    seed: {},
    setup: gym,
    open: async (page, lang) => {
      await toMembers(page, lang);
      await page.getByRole('button', { name: new RegExp(dk(lang, 'dk.members.tab.debt')) }).click();
      await page.getByRole('tab', { name: dk(lang, 'dk.mp.tab.payments') }).click();
      await page.getByRole('button', { name: dk(lang, 'dk.mp.collect'), exact: true }).click();
      await expect(page.getByRole('dialog', { name: dk(lang, 'dk.collect.title') })).toBeVisible();
    },
  },
  {
    name: 'members: refund dialog with a missing reason',
    seed: {},
    setup: gym,
    open: async (page, lang) => {
      await toMembers(page, lang);
      await page.getByRole('button', { name: new RegExp(dk(lang, 'dk.members.tab.debt')) }).click();
      await page.getByRole('tab', { name: dk(lang, 'dk.mp.tab.payments') }).click();
      await page.locator('#dk-mp-body li').getByRole('button').click();
      const dialog = page.getByRole('dialog', { name: dk(lang, 'dk.refund.title') });
      await expect(dialog).toBeVisible();
      await page.keyboard.press('Enter');
      await expect(dialog.getByRole('alert')).toBeVisible();
    },
  },
];
screens.push(...cashScreens);

// ---- W3b: the cashier, products and the stock purchase ----

const shop = async (desk: DeskFake): Promise<void> => {
  await desk.member('Mona Said');
  const water = await desk.product('Water 1.5 L', 1_000, { barcode: '6221', low: 5 });
  const creatine = await desk.product('Creatine 300 g', 85_000, { barcode: '6222' });
  await desk.product('Protein Bar', 4_500);
  await desk.stock(water, 4);
  await desk.stock(creatine, 12);
};

const toSales = async (page: Page, lang: Lang): Promise<void> => {
  await asOwner(page, lang);
  await page.getByRole('button', { name: dk(lang, 'dk.nav.sales') }).click();
  await expect(page.getByRole('heading', { name: dk(lang, 'dk.sale.title'), level: 1 })).toBeVisible();
};

const productScreens: Screen[] = [
  { name: 'sales: empty basket', seed: {}, setup: shop, open: async (page, lang) => { await toSales(page, lang); await expect(page.locator('.dk-tile')).toHaveCount(3); } },
  {
    name: 'sales: basket with lines, a discount and a customer',
    seed: {},
    setup: shop,
    open: async (page, lang) => {
      await toSales(page, lang);
      await page.locator('input[data-scan]').fill('6221');
      await page.keyboard.press('Enter');
      await page.locator('.dk-tile', { hasText: 'Creatine 300 g' }).click();
      await page.getByLabel(dk(lang, 'dk.sale.discount')).fill('20');
      await expect(page.locator('.dk-bill-lines li')).toHaveCount(2);
    },
  },
  {
    name: 'sales: credit without a customer, the customer picker',
    seed: {},
    setup: shop,
    open: async (page, lang) => {
      await toSales(page, lang);
      await page.locator('.dk-tile').first().click();
      await page.getByRole('button', { name: dk(lang, 'dk.sale.pay.credit') }).click();
      await expect(page.getByRole('dialog', { name: dk(lang, 'dk.sale.picker.title') })).toBeVisible();
      await expect(page.getByRole('dialog').getByRole('button', { name: /Mona Said/ })).toBeVisible();
    },
  },
  {
    name: 'sales: no products yet (owner)',
    seed: {},
    open: async (page, lang) => {
      await toSales(page, lang);
      await expect(page.getByRole('heading', { name: dk(lang, 'dk.sale.empty.title') })).toBeVisible();
    },
  },
  {
    name: 'settings: products table',
    seed: {},
    setup: shop,
    open: async (page, lang) => {
      await toSettings(page, lang);
      await expect(page.locator('#dk-set-products tbody tr')).toHaveCount(3);
    },
  },
  {
    name: 'settings: new product dialog with errors',
    seed: {},
    setup: shop,
    open: async (page, lang) => {
      await toSettings(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.set.prod.add') }).click();
      const dialog = page.getByRole('dialog', { name: dk(lang, 'dk.set.prod.new') });
      await expect(dialog).toBeVisible();
      await dialog.getByLabel(dk(lang, 'dk.set.prod.name'), { exact: true }).fill('water 1.5 l');
      await page.keyboard.press('Enter');
      await expect(dialog.getByRole('alert').first()).toBeVisible();
    },
  },
  {
    name: 'settings: stock count dialog',
    seed: {},
    setup: shop,
    open: async (page, lang) => {
      await toSettings(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.set.prod.countFor', { name: 'Water 1.5 L' }) }).click();
      await expect(page.getByRole('dialog', { name: dk(lang, 'dk.set.prod.count.title', { name: 'Water 1.5 L' }) })).toBeVisible();
    },
  },
  {
    name: 'expenses: buy stock card and a purchase row',
    seed: {},
    setup: shop,
    open: async (page, lang) => {
      await toExpenses(page, lang);
      await page.getByLabel(dk(lang, 'dk.pur.product')).selectOption({ label: 'Water 1.5 L' });
      await page.getByLabel(dk(lang, 'dk.pur.qty')).fill('24');
      await page.getByLabel(dk(lang, 'dk.pur.unit')).fill('4');
      await page.getByRole('button', { name: dk(lang, 'dk.pur.submit') }).click();
      await expect(page.locator('.dk-table.exp tbody tr')).toHaveCount(1);
      await page.getByRole('button', { name: dk(lang, 'dk.pur.submit') }).click();
      await expect(page.locator('.dk-pur [role="alert"]')).toBeVisible();
    },
  },
];
screens.push(...productScreens);
screens.push(
  {
    name: 'help: suggestions',
    seed: {},
    open: async (page, lang) => {
      await asOwner(page, lang);
      await page.keyboard.press('F1');
      await expect(page.getByRole('dialog', { name: dk(lang, 'guide.title') })).toBeVisible();
    },
  },
  {
    name: 'help: results',
    seed: {},
    open: async (page, lang) => {
      await asOwner(page, lang);
      await page.getByRole('button', { name: dk(lang, 'guide.title') }).click();
      await page.getByLabel(dk(lang, 'guide.search.label'), { exact: true }).fill(lang === 'ar' ? 'اشتراك' : 'subscription');
      await expect(page.getByTestId('guide-list').getByRole('listitem').first()).toBeVisible();
    },
  },
  {
    name: 'follow-up: lists with a contacted member',
    seed: { anaRemind: true },
    setup: async (desk) => {
      await desk.member('Sara Ali', { phone: '01012345678', start: -27, days: 30, pay: 50_000 });
      await desk.member('Omar Nabil', { start: -28, days: 30, pay: 50_000 });
    },
    open: async (page, lang) => {
      await asOwner(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.followup') }).click();
      await expect(page.locator('.dk-table tbody tr')).toHaveCount(2);
      await page.getByRole('button', { name: dk(lang, 'dk.fu.mark.for', { name: 'Omar Nabil' }) }).click();
      await expect(page.locator('.dk-table tbody tr')).toHaveCount(1);
    },
  },
  {
    name: 'follow-up: empty list',
    seed: {},
    open: async (page, lang) => {
      await asOwner(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.followup') }).click();
      await expect(page.getByText(dk(lang, 'dk.fu.empty.expiring.title'))).toBeVisible();
    },
  },
  {
    name: 'reports: a month with money',
    seed: {},
    setup: async (desk) => {
      await desk.member('Sara Ali', { start: 0, days: 30, pay: 50_000 });
      await desk.expense('rent', 20_000, { fromDrawer: false, note: 'Rent' });
    },
    open: async (page, lang) => {
      await asOwner(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.reports') }).click();
      await expect(page.getByTestId('money-table')).toBeVisible();
    },
  },
  {
    name: 'reports: an empty range',
    seed: {},
    open: async (page, lang) => {
      await asOwner(page, lang);
      await page.getByRole('button', { name: dk(lang, 'dk.nav.reports') }).click();
      await expect(page.getByTestId('money-empty')).toBeVisible();
    },
  },
  {
    name: 'settings: WhatsApp messages',
    seed: {},
    open: async (page, lang) => {
      await toSettings(page, lang);
      await page.locator('#dk-set-wa-debt').fill('Hi {name}, {amount}');
      await expect(page.getByTestId('dk-wa-preview-debt')).toBeVisible();
    },
  },
);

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
          if (SHOTS) {
            const file = `${String(screens.indexOf(screen) + 1).padStart(3, '0')}-${screen.name.replace(/[^a-z0-9]+/gi, '-').replace(/^-|-$/g, '').toLowerCase()}.png`;
            await page.screenshot({ path: join(SHOTS, `${lang}-${theme}`, file), fullPage: true, animations: 'disabled' });
          }
          const results = await new AxeBuilder({ page }).withTags(TAGS).analyze();
          expect(results.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`)).toEqual([]);
        });
      }
    });
  }
}
