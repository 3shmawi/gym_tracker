import { readFile } from 'node:fs/promises';
import AxeBuilder from '@axe-core/playwright';
import type { Page } from '@playwright/test';
import { GYM_A, expect, test } from './fixtures/supabase';
import { msg, tools, type Lang, type Theme } from './fixtures/helpers';
import { isPhone, open } from './fixtures/members';

// The owner's Money page (migration 0038, docs/designs/money_reports.md): the money of a
// day, week, month or custom range, the comparison, the chart and tables, the CSV.

const en = (key: Parameters<typeof msg>[1], values?: Record<string, string | number>) => msg('en', key, values);
const MONEY = `/g/${GYM_A.id}/money`;
const CUSTOM = `${MONEY}?from=2026-11-02&to=2026-11-30`;
const TAGS = ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'];
const reportsCaptain = { ...GYM_A, role: 'captain' as const, permissions: ['desk_reports'] };
const rangeCalls = (mock: { rpcs: { name: string; body: Record<string, unknown> }[] }) => mock.rpcs.filter((r) => r.name === 'report_range');
const noSideScroll = (page: Page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth);

async function goToMoney(page: Page, lang: Lang = 'en') {
  if (isPhone(page)) await (await tools(page, lang)).getByRole('link', { name: msg(lang, 'nav.money') }).click();
  else await page.getByRole('navigation', { name: msg(lang, 'app.mainNav') }).getByRole('link', { name: msg(lang, 'nav.money') }).click();
}

test.describe('owner: Money by date range', () => {
  test('opens Money from the nav on "This month" and compares it with the month before', async ({ page }) => {
    const mock = await open(page, { path: `/g/${GYM_A.id}/today` });
    await goToMoney(page);
    await expect(page).toHaveURL(new RegExp(`/g/${GYM_A.id}/money`));
    await expect(page.getByRole('heading', { level: 1, name: en('rng.title') })).toBeVisible();
    await expect(page.getByTestId('preset-this_month')).toHaveAttribute('aria-pressed', 'true');
    await expect(page.getByTestId('money-net')).toBeVisible();
    await expect(page.getByTestId('money-compare')).toContainText('Compared with');
    const call = rangeCalls(mock)[0]?.body;
    expect(call?.p_gym_id).toBe(GYM_A.id);
    expect(String(call?.p_from)).toMatch(/^\d{4}-\d{2}-01$/);
    expect(call?.p_prev_from).toMatch(/^\d{4}-\d{2}-01$/);
    expect(String(call?.p_prev_to) < String(call?.p_from)).toBe(true);
  });

  test('switches presets and asks the server for each range', async ({ page }) => {
    const mock = await open(page, { path: MONEY });
    await expect(page.getByTestId('money-net')).toBeVisible();
    // Near midnight the gym's date differs from the browser's: the page asks once more on the
    // gym's date after the first reply. Start counting once that is done.
    await page.waitForLoadState('networkidle');
    // On the first day of a week "This week" has Today's dates: that range is answered from
    // memory, with no new request (the chip tapped still shows as on).
    const seen = new Set<string>();
    for (const preset of ['today', 'yesterday', 'this_week', 'last_week', 'last_month'] as const) {
      const before = rangeCalls(mock).length;
      await page.getByTestId(`preset-${preset}`).click();
      await expect(page.getByTestId(`preset-${preset}`)).toHaveAttribute('aria-pressed', 'true');
      await expect(page).toHaveURL(/\?from=\d{4}-\d{2}-\d{2}&to=\d{4}-\d{2}-\d{2}$/);
      const key = new URL(page.url()).search;
      const asked = seen.has(key) ? 0 : 1;
      seen.add(key);
      await expect.poll(() => rangeCalls(mock).length).toBe(before + asked);
      await expect(page.getByTestId('money-net')).toBeVisible();
    }
    await expect(page).toHaveURL(/\?from=\d{4}-\d{2}-\d{2}&to=\d{4}-\d{2}-\d{2}$/);
    const count = rangeCalls(mock).length;
    await page.getByTestId('preset-today').click();
    await expect(page.getByTestId('preset-today')).toHaveAttribute('aria-pressed', 'true');
    expect(rangeCalls(mock)).toHaveLength(count); // answered from memory
  });

  test('a custom range: the table, the total row, the chart label and the comparison dates', async ({ page }) => {
    const mock = await open(page, { path: CUSTOM });
    await expect(page.getByTestId('preset-custom')).toHaveAttribute('aria-pressed', 'true');
    await expect(page.getByTestId('money-net')).toBeVisible();
    expect(rangeCalls(mock)[0]?.body).toMatchObject({ p_from: '2026-11-02', p_to: '2026-11-30', p_prev_from: '2026-10-04', p_prev_to: '2026-11-01' });
    await expect(page.getByTestId('money-compare')).toContainText('Oct');
    const chart = page.getByTestId('money-chart');
    await expect(chart).toHaveAttribute('role', 'img');
    await expect(chart).toHaveAttribute('aria-label', /Best day: .*3,000 EGP/);
    const wide = !isPhone(page);
    if (wide) {
      await expect(page.getByTestId('money-table').locator('tbody tr')).toHaveCount(29);
      await expect(page.getByTestId('money-table-total')).toContainText('Total');
    } else {
      await expect(page.getByTestId('money-daylist').locator('li')).toHaveCount(30);
    }
    await expect(page.getByTestId('money-sessions')).toContainText('Sara');
    await expect(page.getByTestId('money-products')).toContainText('Protein bar');
    await expect(page.getByTestId('subs-count')).toHaveText('5');
    await expect(page.getByTestId('money-cats')).toContainText('Rent');
    await expect(page.getByTestId('session-note').first()).toHaveText('forgot to close');
  });

  test('typing a custom range, with a clear message for a bad one', async ({ page }) => {
    const mock = await open(page, { path: MONEY });
    await expect(page.getByTestId('money-net')).toBeVisible();
    await page.getByTestId('preset-custom').click();
    await page.getByTestId('custom-from').fill('2026-10-10');
    await page.getByTestId('custom-to').fill('2026-10-01');
    await page.getByTestId('custom-apply').click();
    await expect(page.getByTestId('custom-error')).toHaveText(en('rng.err.order'));
    await page.getByTestId('custom-from').fill('2024-01-01');
    await page.getByTestId('custom-to').fill('2026-10-01');
    await page.getByTestId('custom-apply').click();
    await expect(page.getByTestId('custom-error')).toHaveText(en('rng.err.tooLong'));
    const before = rangeCalls(mock).length;
    await page.getByTestId('custom-from').fill('2026-10-01');
    await page.getByTestId('custom-to').fill('2026-10-10');
    await page.getByTestId('custom-apply').click();
    await expect(page).toHaveURL(/from=2026-10-01&to=2026-10-10/);
    await expect.poll(() => rangeCalls(mock).length).toBe(before + 1);
    expect(rangeCalls(mock).at(-1)?.body).toMatchObject({ p_from: '2026-10-01', p_to: '2026-10-10', p_prev_from: '2026-09-21', p_prev_to: '2026-09-30' });
  });

  test('a bad or too long range in the address falls back to this month', async ({ page }) => {
    const mock = await open(page, { path: `${MONEY}?from=2020-01-01&to=2026-11-30` });
    await expect(page.getByTestId('preset-this_month')).toHaveAttribute('aria-pressed', 'true');
    await expect(page.getByTestId('money-net')).toBeVisible();
    expect(String(rangeCalls(mock)[0]?.body.p_from)).toMatch(/-01$/);
    await page.goto(`${MONEY}?from=<script>&to=x`);
    await expect(page.getByTestId('preset-this_month')).toHaveAttribute('aria-pressed', 'true');
  });

  test('the export menu gives one CSV per table, with a BOM, safe cells and no notes', async ({ page }) => {
    await open(page, { path: CUSTOM });
    await expect(page.getByTestId('money-net')).toBeVisible();
    await page.getByTestId('money-csv').click();
    await expect(page.locator('#rng-csv-menu button')).toHaveCount(5);
    const [download] = await Promise.all([page.waitForEvent('download'), page.getByTestId('csv-days').click()]);
    expect(download.suggestedFilename()).toBe('azm-money-days-2026-11-02-2026-11-30.csv');
    const text = await readFile(await download.path(), 'utf8');
    expect(text.charCodeAt(0)).toBe(0xfeff);
    expect(text).toContain('Date,Money in,Refunds,Money out,Net');
    expect(text).toContain('2026-11-02,3000.00,0.00,1000.00,2000.00');
    expect(text.trim().split('\r\n').at(-1)).toMatch(/^Total,/);
    await page.getByTestId('money-csv').click();
    const [sessions] = await Promise.all([page.waitForEvent('download'), page.getByTestId('csv-sessions').click()]);
    const sessionsText = await readFile(await sessions.path(), 'utf8');
    expect(sessionsText).toContain('Sara');
    expect(sessionsText).not.toContain('forgot to close');
  });

  test('a formula in a category, product or staff name is made safe in the file', async ({ page }) => {
    await open(page, {
      path: CUSTOM,
      range: {
        reply: (from, to) => ({
          from,
          to,
          as_of: null,
          time_zone: 'Africa/Cairo',
          money_in: { total: 1000, subscriptions: 1000, sales: 0, collections: 0, by_method: { cash: 1000, card: 0, wallet: 0, transfer: 0 } },
          refunds: { total: 0, by_method: { cash: 0, card: 0, wallet: 0, transfer: 0 } },
          money_out: { total: 500, stock_purchases: 0, by_category: [{ category: '=HYPERLINK("http://evil")', amount: 500 }] },
          net: 500,
          days: [{ date: from, in: 1000, refunds: 0, out: 500, net: 500 }],
          subscriptions: { count: 1, new: 1, renewals: 0, value: 1000, by_package: [{ package: '+evil', count: 1, value: 1000 }] },
          products: [{ name: '@evil', qty: 1, revenue: 1000 }],
          cash_sessions: [{ opened_at: '2026-11-05T06:00:00+00:00', closed_at: '2026-11-05T18:00:00+00:00', business_date: '2026-11-05', staff_name: '-evil', expected: 1, counted: 1, difference: 0, flagged: false, note: '<b>x</b>' }],
          cash_sessions_truncated: false,
          previous: null,
        }),
      },
    });
    await expect(page.getByTestId('money-cats')).toContainText('=HYPERLINK("http://evil")');
    await expect(page.locator('b', { hasText: 'x' })).toHaveCount(0);
    const files: Record<string, string> = {};
    for (const table of ['categories', 'packages', 'products', 'sessions']) {
      await page.getByTestId('money-csv').click();
      const [download] = await Promise.all([page.waitForEvent('download'), page.getByTestId(`csv-${table}`).click()]);
      files[table] = await readFile(await download.path(), 'utf8');
    }
    expect(files.categories).toContain(`"'=HYPERLINK(""http://evil"")"`);
    expect(files.packages).toContain("'+evil,1,10.00");
    expect(files.products).toContain("'@evil,1,10.00");
    expect(files.sessions).toContain("'-evil");
    await expect(page.getByTestId('money-compare')).toHaveText(en('rng.noCompare'));
  });

  test('a period with no money shows the empty state', async ({ page }) => {
    await open(page, {
      path: CUSTOM,
      range: {
        reply: (from, to) => ({
          from,
          to,
          as_of: null,
          time_zone: 'Africa/Cairo',
          money_in: { total: 0, subscriptions: 0, sales: 0, collections: 0, by_method: { cash: 0, card: 0, wallet: 0, transfer: 0 } },
          refunds: { total: 0, by_method: { cash: 0, card: 0, wallet: 0, transfer: 0 } },
          money_out: { total: 0, stock_purchases: 0, by_category: [] },
          net: 0,
          days: [{ date: from, in: 0, refunds: 0, out: 0, net: 0 }],
          subscriptions: { count: 0, new: 0, renewals: 0, value: 0, by_package: [] },
          products: [],
          cash_sessions: [],
          cash_sessions_truncated: false,
          previous: null,
        }),
      },
    });
    await expect(page.getByTestId('money-empty')).toContainText(en('rng.emptyTitle'));
  });

  test('an error shows a retry', async ({ page }) => {
    const mock = await open(page, { path: CUSTOM, range: { fails: true } });
    await page.getByRole('button', { name: en('state.retry') }).click();
    await expect.poll(() => rangeCalls(mock).length).toBe(2);
  });

  test('a server without the report says it is not set up yet', async ({ page }) => {
    await open(page, { path: CUSTOM, range: { missing: true } });
    await expect(page.getByTestId('money-not-deployed')).toBeVisible();
  });

  test('offline: the report stays and refresh is off', async ({ page }) => {
    await open(page, { path: CUSTOM });
    await expect(page.getByTestId('money-net')).toBeVisible();
    await page.context().setOffline(true);
    await expect(page.getByTestId('money-refresh')).toBeDisabled();
    await expect(page.getByTestId('money-net')).toBeVisible();
    await page.context().setOffline(false);
  });
});

test.describe('captain with desk_reports', () => {
  test('sees the money but no categories, no notes and no export', async ({ page }) => {
    await open(page, { path: CUSTOM, gyms: [reportsCaptain] });
    await expect(page.getByTestId('money-net')).toBeVisible();
    await expect(page.getByTestId('money-cats')).toHaveCount(0);
    await expect(page.getByTestId('session-note')).toHaveCount(0);
    await expect(page.getByTestId('money-csv')).toHaveCount(0);
    await expect(page.getByText('forgot to close')).toHaveCount(0);
  });

  test('a captain without it gets not found and no request', async ({ page }) => {
    const mock = await open(page, { path: CUSTOM, gyms: [{ ...GYM_A, role: 'captain' }] });
    await expect(page.getByRole('heading', { name: en('state.notFoundTitle') })).toBeVisible();
    expect(rangeCalls(mock)).toEqual([]);
  });
});

test.describe('layout and languages', () => {
  test('nothing scrolls sideways in English', async ({ page }) => {
    await open(page, { path: CUSTOM });
    await expect(page.getByTestId('money-net')).toBeVisible();
    expect(await noSideScroll(page)).toBe(true);
  });

  test('Arabic is right to left, with the chart kept left to right', async ({ page }) => {
    await open(page, { path: CUSTOM, lang: 'ar' });
    await expect(page.locator('html')).toHaveAttribute('dir', 'rtl');
    await expect(page.getByRole('heading', { level: 1, name: msg('ar', 'rng.title') })).toBeVisible();
    await expect(page.getByTestId('money-net')).toContainText('ج.م');
    await expect(page.getByTestId('money-chart')).toHaveAttribute('dir', 'ltr');
    expect(await noSideScroll(page)).toBe(true);
  });
});

const looks: { lang: Lang; theme: Theme }[] = [
  { lang: 'en', theme: 'light' },
  { lang: 'ar', theme: 'dark' },
];
for (const { lang, theme } of looks) {
  test(`axe: Money, the custom form and the export menu (${lang} ${theme})`, async ({ page }) => {
    const check = async () => {
      const results = await new AxeBuilder({ page }).withTags(TAGS).analyze();
      expect(results.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`)).toEqual([]);
    };
    await open(page, { path: CUSTOM, lang, theme });
    await expect(page.getByTestId('money-net')).toBeVisible();
    await check();
    await page.getByTestId('money-csv').click();
    await expect(page.locator('#rng-csv-menu')).toBeVisible();
    await check();
    await page.getByTestId('preset-custom').click();
    await expect(page.getByTestId('money-custom')).toBeVisible();
    await check();
  });
}
