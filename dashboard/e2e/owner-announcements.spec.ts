import AxeBuilder from '@axe-core/playwright';
import type { Page } from '@playwright/test';
import { GYM_A, expect, test, type FakeAnnouncement } from './fixtures/supabase';
import { msg, tools, type Lang, type Theme } from './fixtures/helpers';
import { isPhone, open } from './fixtures/members';

// The owner's Announcements page (migration 0044, docs/designs/gym_announcements.md 6.2,
// board 9): write, pick who gets it, see the preview, confirm, send; the sent list; the
// limits. The RPCs are faked in e2e/fixtures/supabase.ts.

const en = (key: Parameters<typeof msg>[1], values?: Record<string, string | number>) => msg('en', key, values);
const PATH = `/g/${GYM_A.id}/announcements`;
const TAGS = ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'];
const calls = (mock: { rpcs: { name: string; body: Record<string, unknown> }[] }, name: string) => mock.rpcs.filter((r) => r.name === name);
const noSideScroll = (page: Page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth);
const reportsCaptain = { ...GYM_A, role: 'captain' as const, permissions: ['templates_exercises', 'members_view', 'members_plans', 'members_manage', 'desk_reports'] };

const past = (n: number, over: Partial<FakeAnnouncement> = {}): FakeAnnouncement => ({
  id: `0b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c${String(10 + n)}`,
  gym_id: GYM_A.id,
  title: `Old news ${n}`,
  body: 'Back on Saturday',
  audience: 'all',
  recipients: 12,
  created_at: new Date(Date.now() - (n + 2) * 24 * 3_600_000).toISOString(),
  push: { state: 'none', sent: null, failed: null },
  ...over,
});

async function goToAnnouncements(page: Page, lang: Lang = 'en') {
  if (isPhone(page)) await (await tools(page, lang)).getByRole('link', { name: msg(lang, 'nav.announcements') }).click();
  else await page.getByRole('navigation', { name: msg(lang, 'app.mainNav') }).getByRole('link', { name: msg(lang, 'nav.announcements') }).click();
}

async function write(page: Page, title = 'Closed Friday', body = 'AC repair.\nBack on Saturday.') {
  await page.getByTestId('ann-title').fill(title);
  await page.getByTestId('ann-body').fill(body);
}

test.describe('owner: Announcements', () => {
  test('opens from the nav and asks for the counts and the list', async ({ page }) => {
    const mock = await open(page, { path: `/g/${GYM_A.id}/alerts`, announcements: { items: [past(1), past(2)] } });
    await goToAnnouncements(page);
    await expect(page).toHaveURL(new RegExp(`/g/${GYM_A.id}/announcements$`));
    await expect(page.getByRole('heading', { level: 1, name: en('ann.title') })).toBeVisible();
    await expect(page.getByTestId('ann-aud-all')).toBeChecked();
    await expect(page.getByTestId('ann-audience')).toContainText('All members · 12');
    await expect(page.getByTestId('ann-audience')).toContainText('Subscription running · 8');
    await expect(page.getByTestId('ann-audience')).toContainText('Ended in the last 30 days · 2');
    await expect(page.getByTestId('ann-items').getByRole('listitem')).toHaveCount(2);
    expect(calls(mock, 'announce_reach')[0]?.body).toEqual({ p_gym_id: GYM_A.id });
    expect(calls(mock, 'gym_announcements_list')[0]?.body).toEqual({ p_gym_id: GYM_A.id, p_before_at: null, p_before_id: null });
    await expect(page.getByTestId('ann-send')).toBeDisabled();
  });

  test('writes, previews, asks first, then sends the text as written to the chosen group', async ({ page }) => {
    const mock = await open(page, { path: PATH });
    await expect(page.getByTestId('ann-empty')).toBeVisible();
    await write(page);
    await page.getByTestId('ann-aud-running').check();
    await expect(page.getByTestId('ann-preview-title')).toHaveText('Closed Friday');
    await expect(page.getByTestId('ann-preview-body')).toHaveText('AC repair.…');
    await expect(page.getByTestId('ann-reach')).toContainText('(8 members)');
    await expect(page.getByTestId('ann-reach')).toContainText('5 of all members have notifications on.');
    await expect(page.getByTestId('ann-title-count')).toHaveText('13 of 60');
    await page.getByTestId('ann-send').click();
    const dialog = page.getByRole('dialog');
    await expect(dialog).toContainText('Send to 8 members?');
    await expect(dialog).toContainText(en('ann.confirmBody'));
    await page.getByTestId('ann-cancel').click();
    await expect(dialog).toHaveCount(0);
    expect(calls(mock, 'gym_announce')).toHaveLength(0);
    await page.getByTestId('ann-send').click();
    await page.getByTestId('ann-confirm').click();
    await expect(page.getByTestId('ann-sent')).toHaveText('Sent to 8 members.');
    expect(calls(mock, 'gym_announce')).toHaveLength(1);
    expect(calls(mock, 'gym_announce')[0]?.body).toEqual({ p_gym_id: GYM_A.id, p_title: 'Closed Friday', p_body: 'AC repair.\nBack on Saturday.', p_audience: 'running' });
    // the push is asked for once, after the save, with the new announcement's id only
    await expect.poll(() => mock.requests.filter((r) => r.path === '/functions/v1/notify_members').length).toBe(1);
    const asked = mock.requests.find((r) => r.path === '/functions/v1/notify_members');
    expect(asked?.body).toEqual({ announcement_id: mock.announcements[0]?.id });
    // the form is clear and the list has the new one first
    await expect(page.getByTestId('ann-title')).toHaveValue('');
    await expect(page.getByTestId('ann-body')).toHaveValue('');
    await expect(page.getByTestId('ann-items').getByRole('listitem').first()).toContainText('Closed Friday');
    await expect(page.getByTestId('ann-items').getByRole('listitem').first()).toContainText('Subscription running');
    await expect(page.getByTestId('ann-items').getByRole('listitem').first()).toContainText('8 members');
    expect(calls(mock, 'gym_announcements_list').length).toBeGreaterThanOrEqual(2);
  });

  test('a failing push request is never shown to the owner', async ({ page }) => {
    const mock = await open(page, { path: PATH, announcements: { pushFails: true } });
    await write(page);
    await page.getByTestId('ann-send').click();
    await page.getByTestId('ann-confirm').click();
    await expect(page.getByTestId('ann-sent')).toBeVisible();
    await expect.poll(() => mock.requests.filter((r) => r.path === '/functions/v1/notify_members').length).toBe(1);
    await expect(page.getByTestId('ann-error')).toHaveCount(0);
  });

  test('"too many" says when the owner can send again, in the gym\'s time', async ({ page }) => {
    // Always in the future (a fixed date expired and enabled Send again), and in
    // December, when Cairo is UTC+2.
    const retryAt = `${new Date().getUTCFullYear() + 1}-12-16T07:30:00Z`;
    await open(page, { path: PATH, announcements: { sendError: 'too_many', retryAt } });
    await write(page);
    await page.getByTestId('ann-send').click();
    await page.getByTestId('ann-confirm').click();
    // 07:30 UTC is 9:30 in Cairo in December
    await expect(page.getByTestId('ann-error')).toContainText('You can send again at 9:30');
    await expect(page.getByTestId('ann-send')).toBeDisabled();
    await expect(page.getByTestId('ann-title')).toHaveValue('Closed Friday');
  });

  test('knows the limit from the list before the owner tries: five in the last day', async ({ page }) => {
    const hoursAgo = (h: number) => new Date(Date.now() - h * 3_600_000).toISOString();
    const four = [1, 2, 3, 4].map((h) => past(h, { created_at: hoursAgo(h) }));
    await open(page, { path: PATH, announcements: { items: four } });
    await write(page);
    await expect(page.getByTestId('ann-limit')).toHaveCount(0);
    await expect(page.getByTestId('ann-send')).toBeEnabled();
    await open(page, { path: PATH, announcements: { items: [...four, past(5, { created_at: hoursAgo(5) })] } });
    await write(page);
    await expect(page.getByTestId('ann-limit')).toBeVisible();
    await expect(page.getByTestId('ann-send')).toBeDisabled();
    // the test send is not an announcement: it still works
    await expect(page.getByTestId('ann-test')).toBeEnabled();
  });

  test('a test send goes to the owner\'s own phone: no announcement, no daily limit used', async ({ page }) => {
    const mock = await open(page, { path: PATH, announcements: { items: [past(1)] } });
    await expect(page.getByTestId('ann-test')).toBeDisabled();
    await write(page);
    await expect(page.getByTestId('ann-test')).toBeEnabled();
    await page.getByTestId('ann-test').click();
    await expect(page.getByTestId('ann-test-ok')).toContainText('devices: 2');
    const asked = mock.requests.filter((r) => r.path === '/functions/v1/notify_members');
    expect(asked).toHaveLength(1);
    expect(asked[0]?.body).toEqual({ test: { gym_id: GYM_A.id, title: 'Closed Friday', body: 'AC repair.\nBack on Saturday.' } });
    expect(calls(mock, 'gym_announce')).toHaveLength(0);
    await expect(page.getByTestId('ann-items').getByRole('listitem')).toHaveCount(1);
    await expect(page.getByTestId('ann-sent')).toHaveCount(0);
    await expect(page.getByTestId('ann-title')).toHaveValue('Closed Friday');
    await expect(page.getByTestId('ann-send')).toBeEnabled();
  });

  test('a test send with no phone says so', async ({ page }) => {
    await open(page, { path: PATH, announcements: { testSend: 'no_devices' } });
    await write(page);
    await page.getByTestId('ann-test').click();
    await expect(page.getByTestId('ann-test-error')).toHaveText(en('ann.testNoDevices'));
  });

  test('a test send that fails or is throttled says what to do', async ({ page }) => {
    await open(page, { path: PATH, announcements: { testSend: 'fails' } });
    await write(page);
    await page.getByTestId('ann-test').click();
    await expect(page.getByTestId('ann-test-error')).toHaveText(en('ann.testError'));
    await open(page, { path: PATH, announcements: { testSend: 'throttled' } });
    await write(page);
    await page.getByTestId('ann-test').click();
    await expect(page.getByTestId('ann-test-error')).toContainText('You can try again at');
  });

  test('a group with no one in it cannot be sent to', async ({ page }) => {
    await open(page, { path: PATH, announcements: { reach: { ended: 0 } } });
    await write(page);
    await page.getByTestId('ann-aud-ended').check();
    await expect(page.getByTestId('ann-noone')).toHaveText(en('ann.noOne'));
    await expect(page.getByTestId('ann-send')).toBeDisabled();
  });

  test('a send that fails keeps the text and says nothing was sent', async ({ page }) => {
    await open(page, { path: PATH, announcements: { sendFails: true } });
    await write(page);
    await page.getByTestId('ann-send').click();
    await page.getByTestId('ann-confirm').click();
    await expect(page.getByTestId('ann-error')).toHaveText(en('ann.errServer'));
    await expect(page.getByTestId('ann-title')).toHaveValue('Closed Friday');
    await expect(page.getByTestId('ann-send')).toBeEnabled();
  });

  test('a title or message that is too long shows an error and cannot be sent', async ({ page }) => {
    await open(page, { path: PATH });
    await write(page, 'x'.repeat(61), 'y'.repeat(501));
    await expect(page.getByTestId('ann-title-count')).toContainText('1 to 60');
    await expect(page.getByTestId('ann-body-count')).toContainText('1 to 500');
    await expect(page.getByTestId('ann-send')).toBeDisabled();
  });

  test('texts from the server are shown as text, never as markup', async ({ page }) => {
    await open(page, { path: PATH, announcements: { items: [past(1, { title: '<img src=x onerror=alert(1)>', body: '<script>alert(1)</script>\nhttps://example.test/x' })] } });
    await expect(page.getByTestId('ann-items')).toContainText('<img src=x onerror=alert(1)>');
    await expect(page.getByTestId('ann-items')).toContainText('<script>alert(1)</script>');
    await expect(page.locator('main img, main script')).toHaveCount(0);
    await expect(page.getByTestId('ann-items').getByRole('link')).toHaveCount(0);
  });

  test('"More" loads the next page', async ({ page }) => {
    const items = Array.from({ length: 25 }, (_, i) => past(i, { created_at: new Date(Date.now() - (i + 1) * 3_600_000 * 30).toISOString(), title: `News ${String(i).padStart(2, '0')}` }));
    const mock = await open(page, { path: PATH, announcements: { items } });
    await expect(page.getByTestId('ann-items').getByRole('listitem')).toHaveCount(20);
    await page.getByTestId('ann-more').click();
    await expect(page.getByTestId('ann-items').getByRole('listitem')).toHaveCount(25);
    await expect(page.getByTestId('ann-more')).toHaveCount(0);
    expect(calls(mock, 'gym_announcements_list')[1]?.body.p_before_id).toBe(items[19]?.id);
  });

  test('empty, error with retry, and not set up', async ({ page }) => {
    await open(page, { path: PATH, announcements: { fails: true } });
    await expect(page.getByRole('button', { name: /retry|try again/i }).first()).toBeVisible();
    const missing = await page.context().newPage();
    await open(missing, { path: PATH, announcements: { missing: true } });
    await expect(missing.getByTestId('ann-not-deployed')).toBeVisible();
  });
});

test.describe('who can open it', () => {
  test('a captain, even with every permission, gets "not found" and has no menu item', async ({ page }) => {
    const mock = await open(page, { path: PATH, gyms: [reportsCaptain] });
    await expect(page.getByTestId('announcements')).toHaveCount(0);
    await expect(page.getByRole('heading', { name: en('state.notFoundTitle') })).toBeVisible();
    expect(calls(mock, 'announce_reach')).toHaveLength(0);
    expect(calls(mock, 'gym_announcements_list')).toHaveLength(0);
    const other = await page.context().newPage();
    await open(other, { path: `/g/${GYM_A.id}/alerts`, gyms: [reportsCaptain] });
    await expect(other.getByRole('link', { name: en('nav.announcements') })).toHaveCount(0);
  });
});

const looks: { lang: Lang; theme: Theme }[] = [
  { lang: 'en', theme: 'light' },
  { lang: 'ar', theme: 'dark' },
];
for (const { lang, theme } of looks) {
  test(`axe and layout: Announcements, the confirmation and the states (${lang} ${theme})`, async ({ page }) => {
    const check = async () => {
      const results = await new AxeBuilder({ page }).withTags(TAGS).analyze();
      expect(results.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`)).toEqual([]);
    };
    await open(page, { path: PATH, lang, theme, announcements: { items: [past(1), past(2, { audience: 'ended', push: { state: 'sent', sent: 5, failed: 0 } })] } });
    await expect(page.getByTestId('ann-items')).toBeVisible();
    expect(await noSideScroll(page)).toBe(true);
    await check();
    await write(page, lang === 'ar' ? 'الجيم مقفول الجمعة' : 'Closed Friday', lang === 'ar' ? 'صيانة التكييف. بنرجع السبت.' : 'AC repair. Back on Saturday.');
    await page.getByTestId('ann-aud-ended').check();
    expect(await noSideScroll(page)).toBe(true);
    await check();
    await page.getByTestId('ann-send').click();
    await expect(page.getByRole('dialog')).toBeVisible();
    await check();
    await page.getByTestId('ann-confirm').click();
    await expect(page.getByTestId('ann-sent')).toBeVisible();
    expect(await noSideScroll(page)).toBe(true);
    await check();
    const empty = await page.context().newPage();
    await open(empty, { path: PATH, lang, theme });
    await expect(empty.getByTestId('ann-empty')).toBeVisible();
    const results = await new AxeBuilder({ page: empty }).withTags(TAGS).analyze();
    expect(results.violations.map((v) => v.id)).toEqual([]);
  });
}
