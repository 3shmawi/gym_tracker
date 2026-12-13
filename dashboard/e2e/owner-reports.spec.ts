import AxeBuilder from '@axe-core/playwright';
import type { Page } from '@playwright/test';
import { GYM_A, expect, seedAlerts, seedHeld, seedReport, test } from './fixtures/supabase';
import { msg, tools, type Lang, type Theme } from './fixtures/helpers';
import { open } from './fixtures/members';

// The owner's Today and Alerts pages (migrations 0035 and 0036): the money and the
// numbers, what needs a look, and the records an old PC made after the desk moved.

const en = (key: Parameters<typeof msg>[1], values?: Record<string, string | number>) => msg('en', key, values);
const TODAY = `/g/${GYM_A.id}/today`;
const ALERTS = `/g/${GYM_A.id}/alerts`;
const TAGS = ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'];
const reportsCaptain = { ...GYM_A, role: 'captain' as const, permissions: ['desk_reports'] };

async function goTo(page: Page, key: 'nav.today' | 'nav.alerts', lang: Lang = 'en') {
  const phone = (page.viewportSize()?.width ?? 1280) <= 720;
  if (phone) await (await tools(page, lang)).getByRole('link', { name: msg(lang, key) }).click();
  else await page.getByRole('navigation', { name: msg(lang, 'app.mainNav') }).getByRole('link', { name: msg(lang, key) }).click();
}

const noSideScroll = (page: Page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth);

test.describe('owner: Today and Alerts', () => {
  test('the owner opens Today from the nav, sees the money and the numbers, and follows the link to the alerts', async ({ page }) => {
    const mock = await open(page, { alerts: seedAlerts() });
    await goTo(page, 'nav.today');
    await expect(page).toHaveURL(new RegExp(`/g/${GYM_A.id}/today$`));
    await expect(page.getByRole('heading', { level: 1, name: en('owt.title') })).toBeVisible();
    await expect(page.getByTestId('today-total')).toHaveText('7,450 EGP');
    await expect(page.getByTestId('today-desk')).toContainText('Front desk connected · 2 minutes ago');
    await expect(page.getByTestId('kpi-checkins')).toContainText('86');
    await expect(page.getByTestId('kpi-checkins')).toContainText('+12 vs yesterday');
    await expect(page.getByTestId('kpi-subs')).toContainText('3 renewals · 4 new');
    await expect(page.getByTestId('kpi-expiring')).toContainText('14');
    await expect(page.getByTestId('kpi-debts')).toContainText('2,300 EGP');
    await expect(page.getByTestId('today-cash-expected')).toHaveText('1,234 EGP');
    await expect(page.getByRole('img', { name: 'Check-ins by hour. Busiest: 18:00 with 20.' })).toBeVisible();
    await expect(page.getByTestId('today-attention')).toContainText('Drawer is short');
    expect(mock.rpcs.filter((r) => r.name === 'report_today')).toEqual([{ name: 'report_today', body: { p_gym_id: GYM_A.id } }]);
    await page.getByTestId('today-alerts-link').click();
    await expect(page).toHaveURL(new RegExp(`/g/${GYM_A.id}/alerts$`));
    await expect(page.getByRole('heading', { level: 1, name: en('owa.title') })).toBeVisible();
  });

  test('refresh asks the server again', async ({ page }) => {
    const mock = await open(page, { path: TODAY });
    await expect(page.getByTestId('today-total')).toBeVisible();
    await page.getByTestId('today-refresh').click();
    await expect(page.getByTestId('today-total')).toBeVisible();
    await expect.poll(() => mock.rpcs.filter((r) => r.name === 'report_today').length).toBe(2);
  });

  test('a day with no desk and no money shows zeros and the set-up link to the owner', async ({ page }) => {
    await open(page, {
      path: TODAY,
      report: seedReport({
        as_of: null,
        desk: { state: 'none', device_name: null, last_seen_at: null },
        money_in: { total: 0, subscriptions: 0, sales: 0, collections: 0, by_method: { cash: 0, card: 0, wallet: 0, transfer: 0 } },
        money_out: 0,
        cash: { open: false, expected: null, opened_at: null, staff_name: null },
        check_ins: { today: 0, yesterday: 0, by_hour: Array.from({ length: 24 }, () => 0) },
        attention: [],
      }),
    });
    await expect(page.getByTestId('today-total')).toHaveText('0 EGP');
    await expect(page.getByTestId('today-cash-none')).toHaveText(en('owt.cashNone'));
    await expect(page.getByTestId('today-hours-empty')).toBeVisible();
    await expect(page.getByTestId('today-attention')).toHaveCount(0);
    await page.getByTestId('today-desk-link').click();
    await expect(page).toHaveURL(new RegExp(`/g/${GYM_A.id}/desk$`));
  });

  test('marks one alert seen, and all of them', async ({ page }) => {
    const mock = await open(page, { path: ALERTS, alerts: seedAlerts() });
    await expect(page.getByTestId('alerts-needs')).toHaveText('Needs a decision · 3');
    await expect(page.getByTestId('alert-card')).toHaveCount(3);
    await page.getByTestId('alert-card').filter({ hasText: 'Drawer is short' }).getByTestId('alert-seen').click();
    await expect(page.getByTestId('alert-card')).toHaveCount(2);
    expect(mock.rpcs.filter((r) => r.name === 'gym_alert_seen')).toEqual([{ name: 'gym_alert_seen', body: { p_gym_id: GYM_A.id, p_ids: [3] } }]);
    expect(mock.alerts.find((a) => a.id === 3)?.seen).toBe(true);
    await page.getByTestId('filter-all').click();
    await expect(page.getByTestId('alert-card')).toHaveCount(4);
    await page.getByTestId('alerts-mark-all').click();
    await expect(page.getByTestId('alerts-needs')).toHaveText('Needs a decision · 0');
    expect(mock.alerts.every((a) => a.seen)).toBe(true);
    await page.getByTestId('filter-unseen').click();
    await expect(page.getByTestId('alerts-empty')).toContainText(en('owa.emptyUnseenTitle'));
  });

  test('a refused mark seen says so and keeps the alert unseen', async ({ page }) => {
    const mock = await open(page, { path: ALERTS, alerts: seedAlerts(), reports: { markSeenFails: true } });
    await page.getByTestId('alert-card').first().getByTestId('alert-seen').click();
    await expect(page.getByRole('status').filter({ hasText: en('owa.seenFailed') })).toBeVisible();
    await expect(page.getByTestId('alert-card')).toHaveCount(3);
    expect(mock.alerts.filter((a) => a.seen)).toHaveLength(1);
  });

  test('accepts the held records: asks first, then the card goes away', async ({ page }) => {
    const mock = await open(page, { path: ALERTS, alerts: seedAlerts(), held: seedHeld() });
    await expect(page.getByTestId('held-summary')).toHaveText('7 records made after the desk moved · 750 EGP');
    await expect(page.getByTestId('alerts-needs')).toHaveText('Needs a decision · 4');
    await page.getByTestId('held-add').click();
    await expect(page.getByRole('dialog')).toContainText('Add 7 records worth 750 EGP');
    expect(mock.decisions).toEqual([]);
    await page.getByTestId('held-confirm').click();
    await expect(page.getByTestId('held')).toHaveCount(0);
    await expect(page.getByRole('status').filter({ hasText: 'Added 7 records.' })).toBeVisible();
    expect(mock.decisions).toEqual([{ txId: 'held-tx-1', accept: true }, { txId: 'held-tx-2', accept: true }]);
    await expect(page.getByTestId('alerts-needs')).toHaveText('Needs a decision · 3');
  });

  test('rejects the held records', async ({ page }) => {
    const mock = await open(page, { path: ALERTS, held: seedHeld() });
    await page.getByTestId('held-reject').click();
    await page.getByTestId('held-confirm').click();
    await expect(page.getByTestId('held')).toHaveCount(0);
    expect(mock.decisions.map((d) => d.accept)).toEqual([false, false]);
  });

  test('a failure part-way stops and says how many were done', async ({ page }) => {
    const mock = await open(page, { path: ALERTS, held: seedHeld(), reports: { decideFailsAt: 1 } });
    await page.getByTestId('held-add').click();
    await page.getByTestId('held-confirm').click();
    await expect(page.getByRole('status').filter({ hasText: 'Stopped after 1 of 2 batches' })).toBeVisible();
    expect(mock.decisions).toHaveLength(1);
    await expect(page.getByTestId('held-summary')).toHaveText('3 records made after the desk moved · 250 EGP');
  });

  test('Review on the old-PC alert moves focus to the held records', async ({ page }) => {
    await open(page, { path: ALERTS, alerts: seedAlerts(), held: seedHeld() });
    await page.getByTestId('alert-review').click();
    await expect(page.getByTestId('held')).toBeFocused();
  });

  test('a captain with only money and reports lands on Today, has no Desk link and no held records, and the Desk page is not found', async ({ page }) => {
    const mock = await open(page, { path: '/', gyms: [reportsCaptain], alerts: seedAlerts(), held: seedHeld() });
    await expect(page).toHaveURL(new RegExp(`/g/${GYM_A.id}/today$`));
    await expect(page.getByTestId('today-total')).toHaveText('7,450 EGP');
    const phone = (page.viewportSize()?.width ?? 1280) <= 720;
    const nav = phone ? await tools(page) : page.getByRole('navigation', { name: en('app.mainNav') });
    await expect(nav.getByRole('link', { name: en('nav.today') })).toBeVisible();
    await expect(nav.getByRole('link', { name: en('nav.alerts') })).toBeVisible();
    await expect(nav.getByRole('link', { name: en('nav.desk') })).toHaveCount(0);
    await expect(nav.getByRole('link', { name: en('nav.members') })).toHaveCount(0);
    await page.goto(ALERTS);
    await expect(page.getByTestId('alert-card')).toHaveCount(3);
    await expect(page.getByTestId('held')).toHaveCount(0);
    expect(mock.rpcs.filter((r) => r.name === 'desk_held_txs')).toEqual([]);
    await page.goto(`/g/${GYM_A.id}/desk`);
    await expect(page.getByRole('heading', { name: en('state.notFoundTitle') })).toBeVisible();
  });

  test('a captain without money and reports gets not found for both pages and no nav items', async ({ page }) => {
    const mock = await open(page, { path: TODAY, gyms: [{ ...GYM_A, role: 'captain' }] });
    await expect(page.getByRole('heading', { name: en('state.notFoundTitle') })).toBeVisible();
    await page.goto(ALERTS);
    await expect(page.getByRole('heading', { name: en('state.notFoundTitle') })).toBeVisible();
    expect(mock.rpcs.filter((r) => r.name === 'report_today' || r.name === 'gym_alerts_list')).toEqual([]);
    await page.goto(`/g/${GYM_A.id}/members`);
    await expect(page.getByRole('link', { name: en('nav.today') })).toHaveCount(0);
  });

  test('on a phone nothing scrolls sideways', async ({ page }) => {
    await page.setViewportSize({ width: 390, height: 844 });
    await open(page, { path: TODAY, alerts: seedAlerts(), held: seedHeld() });
    await expect(page.getByTestId('today-total')).toBeVisible();
    expect(await noSideScroll(page)).toBe(true);
    await page.goto(ALERTS);
    await expect(page.getByTestId('held')).toBeVisible();
    expect(await noSideScroll(page)).toBe(true);
    await page.goto(TODAY);
    await expect(page.getByTestId('today-total')).toBeVisible();
  });

  test('both pages in Arabic, right to left', async ({ page }) => {
    await open(page, { path: TODAY, lang: 'ar', alerts: seedAlerts(), held: seedHeld() });
    await expect(page.locator('html')).toHaveAttribute('dir', 'rtl');
    await expect(page.getByRole('heading', { level: 1, name: msg('ar', 'owt.title') })).toBeVisible();
    await expect(page.getByTestId('today-total')).toHaveText('7,450 ج.م');
    await expect(page.getByTestId('today-attention')).toContainText('الدرج ناقص');
    await page.getByTestId('today-alerts-link').click();
    await expect(page.getByRole('heading', { level: 1, name: msg('ar', 'owa.title') })).toBeVisible();
    await expect(page.getByTestId('held-add')).toHaveText('ضيفهم');
    await expect(page.getByTestId('held-reject')).toHaveText('ارفضهم');
    await expect(page.getByTestId('alert-card').filter({ hasText: 'سجلات من الجهاز القديم' })).toBeVisible();
    expect(await noSideScroll(page)).toBe(true);
  });
});

const looks: { lang: Lang; theme: Theme }[] = [
  { lang: 'en', theme: 'light' },
  { lang: 'ar', theme: 'dark' },
];
for (const { lang, theme } of looks) {
  test(`axe: Today, Alerts with held records and the confirm dialog (${lang} ${theme})`, async ({ page }) => {
    const check = async () => {
      const results = await new AxeBuilder({ page }).withTags(TAGS).analyze();
      expect(results.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`)).toEqual([]);
    };
    await open(page, { path: TODAY, lang, theme, alerts: seedAlerts(), held: seedHeld() });
    await expect(page.getByTestId('today-total')).toBeVisible();
    await check();
    await page.getByTestId('today-alerts-link').click();
    await expect(page.getByTestId('held')).toBeVisible();
    await check();
    await page.getByTestId('filter-all').click();
    await check();
    await page.getByTestId('held-add').click();
    await expect(page.getByRole('dialog')).toBeVisible();
    await check();
  });
}
