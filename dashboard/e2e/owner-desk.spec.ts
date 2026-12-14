import AxeBuilder from '@axe-core/playwright';
import type { Page } from '@playwright/test';
import { CHECKIN_CODES, DESK_ID, GYM_A, M, PAIRING_CODES, expect, seedDesk, test } from './fixtures/supabase';
import { msg, tools, type Lang, type Theme } from './fixtures/helpers';
import { memberPath, open } from './fixtures/members';

// The owner's Desk page (migrations 0035 and 0036): the front desk PC, a code for a
// new PC, and "stolen or lost". Not named desk-*.spec.ts: those run in the Azm Desk project.

const en = (key: Parameters<typeof msg>[1], values?: Record<string, string | number>) => msg('en', key, values);
const DESK_PATH = `/g/${GYM_A.id}/desk`;
const TAGS = ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'];
const formatted = (code: string) => `${code.slice(0, 4)}-${code.slice(4)}`;

async function toDesk(page: Page, lang: Lang = 'en') {
  const panel = await tools(page, lang);
  const phone = (page.viewportSize()?.width ?? 1280) <= 720;
  if (phone) await panel.getByRole('link', { name: msg(lang, 'nav.desk') }).click();
  else await page.getByRole('navigation', { name: msg(lang, 'app.mainNav') }).getByRole('link', { name: msg(lang, 'nav.desk') }).click();
}

test.describe('owner: Desk', () => {
  test('opens from the nav and shows the PC, that it works and the last sync', async ({ page }) => {
    const mock = await open(page, { desks: [seedDesk()] });
    await toDesk(page);
    await expect(page).toHaveURL(new RegExp(`/g/${GYM_A.id}/desk$`));
    await expect(page.getByRole('heading', { level: 1, name: en('owd.title') })).toBeVisible();
    await expect(page.getByTestId('desk-state')).toContainText(en('owd.stateWorking'));
    await expect(page.getByTestId('desk-sync')).toHaveText(/Last sync 2 minutes ago/);
    await expect(page.getByTestId('desk-device-name')).toHaveText('Reception PC');
    expect(mock.rpcs.filter((r) => r.name === 'gym_desk_status')).toEqual([{ name: 'gym_desk_status', body: { p_gym_id: GYM_A.id } }]);
  });

  test('makes a code, shows it as XXXX-XXXX with a live countdown, then says it expired and makes another', async ({ page }) => {
    await page.clock.install();
    const mock = await open(page, { path: DESK_PATH, desks: [seedDesk()] });
    await page.getByTestId('desk-move').click();
    await expect(page.getByTestId('pairing-code-text')).toHaveText(formatted(PAIRING_CODES[0] as string));
    await expect(page.getByTestId('pairing-code-hint')).toContainText('10:00 left');
    await page.clock.runFor(19_000);
    await expect(page.getByTestId('pairing-code-hint')).toContainText('9:41 left');
    expect(mock.rpcs.filter((r) => r.name === 'desk_pairing_create')).toEqual([{ name: 'desk_pairing_create', body: { p_gym_id: GYM_A.id } }]);
    await page.clock.runFor(600_000);
    await expect(page.getByTestId('pairing-expired')).toContainText(en('owd.codeExpiredTitle'));
    await expect(page.getByTestId('pairing-code-text')).toHaveCount(0);
    await page.getByTestId('pairing-expired').getByRole('button', { name: en('owd.codeNew') }).click();
    await expect(page.getByTestId('pairing-code-text')).toHaveText(formatted(PAIRING_CODES[1] as string));
    await expect(page.getByTestId('pairing-code-hint')).toContainText('10:00 left');
  });

  test('copies the code', async ({ page, context }) => {
    await context.grantPermissions(['clipboard-read', 'clipboard-write']);
    await open(page, { path: DESK_PATH, desks: [seedDesk()] });
    await page.getByTestId('desk-move').click();
    await page.getByRole('button', { name: en('owd.codeCopy') }).click();
    await expect(page.getByText(en('owd.codeCopied'))).toBeVisible();
    expect(await page.evaluate(() => navigator.clipboard.readText())).toBe(formatted(PAIRING_CODES[0] as string));
  });

  test('locks the PC only after the owner confirms, then shows no desk', async ({ page }) => {
    const mock = await open(page, { path: DESK_PATH, desks: [seedDesk()] });
    await page.getByTestId('desk-lock').click();
    const dialog = page.getByRole('dialog');
    await expect(dialog).toContainText(en('owd.lockBody'));
    await dialog.getByRole('button', { name: en('owd.lockCancel') }).click();
    await expect(dialog).toHaveCount(0);
    expect(mock.rpcs.filter((r) => r.name === 'desk_revoke')).toEqual([]);
    await page.getByTestId('desk-lock').click();
    await page.getByTestId('lock-confirm').click();
    await expect(page.getByText(en('owd.locked'))).toBeVisible();
    await expect(page.getByTestId('desk-none')).toBeVisible();
    expect(mock.rpcs.filter((r) => r.name === 'desk_revoke')).toEqual([{ name: 'desk_revoke', body: { p_gym_id: GYM_A.id, p_desk_id: DESK_ID } }]);
    expect(mock.desks[0]?.status).toBe('revoked');
  });

  test('a refused lock says why and changes nothing', async ({ page }) => {
    const mock = await open(page, { path: DESK_PATH, desks: [seedDesk()], deskOwner: { revoke: 'server_error' } });
    await page.getByTestId('desk-lock').click();
    await page.getByTestId('lock-confirm').click();
    await expect(page.getByRole('dialog').getByRole('alert')).toContainText(en('owd.errServer'));
    expect(mock.desks[0]?.status).toBe('active');
  });

  test('no desk: says so and the set-up button makes a code', async ({ page }) => {
    await open(page, { path: DESK_PATH, desks: [] });
    await expect(page.getByRole('heading', { name: en('owd.noneTitle') })).toBeVisible();
    await page.getByTestId('desk-setup').click();
    await expect(page.getByTestId('pairing-code-text')).toHaveText(formatted(PAIRING_CODES[0] as string));
  });

  test('a code of the wrong shape is refused: no code is shown', async ({ page }) => {
    await open(page, { path: DESK_PATH, desks: [seedDesk()], deskOwner: { pairing: 'bad_code' } });
    await page.getByTestId('desk-move').click();
    await expect(page.getByRole('alert')).toContainText(en('owd.errServer'));
    await expect(page.getByTestId('pairing-code-text')).toHaveCount(0);
  });

  test('an error loading the PC shows a retry that works', async ({ page }) => {
    const mock = await open(page, { path: DESK_PATH, desks: [seedDesk()], restFails: true });
    await expect(page.getByRole('heading', { name: en('state.errorTitle') })).toBeVisible();
    mock.recover();
    await page.getByRole('button', { name: en('state.retry') }).click();
    await expect(page.getByTestId('desk-status')).toBeVisible();
  });

  test('offline: the buttons are disabled', async ({ page, context }) => {
    await open(page, { path: DESK_PATH, desks: [seedDesk()] });
    await expect(page.getByTestId('desk-move')).toBeEnabled();
    await context.setOffline(true);
    await expect(page.getByTestId('desk-move')).toBeDisabled();
    await expect(page.getByTestId('desk-lock')).toBeDisabled();
  });

  test('a captain, even one with every permission, gets "not found" and no Desk link', async ({ page }) => {
    const mock = await open(page, {
      path: DESK_PATH,
      gyms: [{ ...GYM_A, role: 'captain', permissions: ['templates_exercises', 'members_view', 'members_plans', 'members_manage', 'desk_reports'] }],
      desks: [seedDesk()],
    });
    await expect(page.getByRole('heading', { name: en('state.notFoundTitle') })).toBeVisible();
    await expect(page.getByTestId('desk-status')).toHaveCount(0);
    expect(mock.rpcs.filter((r) => r.name === 'gym_desk_status')).toEqual([]);
    await page.goto(`/g/${GYM_A.id}/members`);
    await expect(page.getByRole('link', { name: en('nav.desk') })).toHaveCount(0);
  });

  test('the same page in Arabic, right to left', async ({ page }) => {
    await page.clock.install();
    await open(page, { path: DESK_PATH, lang: 'ar', desks: [seedDesk()] });
    await expect(page.locator('html')).toHaveAttribute('dir', 'rtl');
    await expect(page.getByRole('heading', { level: 1, name: msg('ar', 'owd.title') })).toBeVisible();
    await expect(page.getByTestId('desk-state')).toContainText('شغال');
    await page.getByRole('button', { name: 'نقل لجهاز جديد' }).click();
    await expect(page.getByTestId('pairing-code-text')).toHaveText(formatted(PAIRING_CODES[0] as string));
    await page.clock.runFor(19_000);
    await expect(page.getByTestId('pairing-code-hint')).toHaveText('اكتبه في البرنامج على الكمبيوتر الجديد · باقي 9:41');
    await page.getByRole('button', { name: 'اقفل الجهاز ده (اتسرق / ضاع)' }).click();
    await expect(page.getByRole('dialog')).toContainText(msg('ar', 'owd.lockTitle'));
  });
});

const looks: { lang: Lang; theme: Theme }[] = [
  { lang: 'en', theme: 'light' },
  { lang: 'ar', theme: 'dark' },
];
for (const { lang, theme } of looks) {
  test(`axe: the Desk page with the code card, no desk and the lock dialog (${lang} ${theme})`, async ({ page }) => {
    const check = async () => {
      const results = await new AxeBuilder({ page }).withTags(TAGS).analyze();
      expect(results.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`)).toEqual([]);
    };
    await open(page, { path: DESK_PATH, lang, theme, desks: [seedDesk({ held: 2 })] });
    await expect(page.getByTestId('desk-status')).toBeVisible();
    await check();
    await page.getByTestId('desk-move').click();
    await expect(page.getByTestId('pairing-code-text')).toBeVisible();
    await check();
    await page.getByTestId('desk-lock').click();
    await expect(page.getByRole('dialog')).toBeVisible();
    await check();
    await page.getByRole('dialog').getByRole('button', { name: msg(lang, 'owd.lockCancel') }).click();
    await open(page, { path: DESK_PATH, lang, theme, desks: [] });
    await expect(page.getByTestId('desk-none')).toBeVisible();
    await check();
  });
}

test.describe('owner: self check-in QR and desk card link', () => {
  test('asks first, then shows the QR once and prints it; the code is never in the page text', async ({ page }) => {
    const mock = await open(page, { path: DESK_PATH, desks: [seedDesk()], checkinQr: { exists: true, rotatedAt: '2026-12-01T09:00:00+00:00' } });
    await expect(page.getByTestId('qr-state')).toContainText('2026');
    await page.getByTestId('qr-print').click();
    await expect(page.getByRole('dialog')).toContainText(en('owd.qr.confirmChange'));
    expect(mock.rpcs.filter((r) => r.name === 'checkin_code_rotate')).toEqual([]);
    await page.getByTestId('qr-confirm').click();
    await expect(page.getByTestId('qr-sheet').locator('svg')).toBeVisible();
    expect(mock.rpcs.filter((r) => r.name === 'checkin_code_rotate')).toEqual([{ name: 'checkin_code_rotate', body: { p_gym_id: GYM_A.id } }]);
    expect(await page.content()).not.toContain(CHECKIN_CODES[0] as string);
    await page.getByTestId('qr-do-print').click();
    await expect.poll(() => page.evaluate(() => (window as unknown as { __printCalls?: number }).__printCalls ?? 0)).toBe(1);
    await expect(page.locator('.print-sheet svg')).toHaveCount(1);
    await expect(page.locator('.print-sheet')).toContainText(GYM_A.name);
  });

  test('the far-alert switch saves, and a refused rotation shows an error and no QR', async ({ page }) => {
    const mock = await open(page, { path: DESK_PATH, desks: [seedDesk()], checkinQr: { rotate: 'forbidden' } });
    await page.getByTestId('far-alert').uncheck();
    await expect.poll(() => mock.rpcs.filter((r) => r.name === 'checkin_far_alert_set').length).toBe(1);
    await page.getByTestId('qr-print').click();
    await page.getByTestId('qr-confirm').click();
    await expect(page.getByRole('dialog').getByRole('alert')).toContainText(en('owd.errForbidden'));
    await expect(page.getByTestId('qr-sheet')).toHaveCount(0);
  });

  test('a linked member shows the link; unlinking asks first and calls unlink_gym_card', async ({ page }) => {
    const customer = '99999999-0000-4000-8000-000000000001';
    const mock = await open(page, { path: memberPath(M.ahmed), deskLinks: [{ membership_id: M.ahmed, customer_id: customer, linked_at: '2026-12-01T10:00:00+00:00' }] });
    await expect(page.getByTestId('desk-link')).toBeVisible();
    await page.getByTestId('desk-unlink').click();
    expect(mock.rpcs.filter((r) => r.name === 'unlink_gym_card')).toEqual([]);
    await page.getByTestId('desk-unlink-confirm').click();
    await expect(page.getByTestId('desk-link')).toContainText(en('member.deskLink.done'));
    expect(mock.rpcs.filter((r) => r.name === 'unlink_gym_card')).toEqual([{ name: 'unlink_gym_card', body: { p_gym_id: GYM_A.id, p_customer_id: customer } }]);
  });

  test('a member with no link shows no desk card section', async ({ page }) => {
    await open(page, { path: memberPath(M.ahmed) });
    await expect(page.getByRole('heading', { name: en('member.sectionPlan') })).toBeVisible();
    await expect(page.getByTestId('desk-link')).toHaveCount(0);
  });

  test('the QR card passes the accessibility check in Arabic', async ({ page }) => {
    await open(page, { path: DESK_PATH, lang: 'ar', desks: [seedDesk()] });
    await expect(page.getByTestId('checkin-qr')).toBeVisible();
    const results = await new AxeBuilder({ page }).withTags(TAGS).include('[data-testid=checkin-qr]').analyze();
    expect(results.violations).toEqual([]);
  });
});
