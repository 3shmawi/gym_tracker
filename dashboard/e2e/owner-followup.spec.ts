import { readFile } from 'node:fs/promises';
import AxeBuilder from '@axe-core/playwright';
import type { Page } from '@playwright/test';
import { GYM_A, expect, test } from './fixtures/supabase';
import { msg, tools, type Lang, type Theme } from './fixtures/helpers';
import { isPhone, open } from './fixtures/members';

// The owner's Follow-up page (migration 0042, docs/designs/renewals_followup.md 6.5): the
// four lists read only with a WhatsApp button, the CSV, and the counts a captain sees.

const en = (key: Parameters<typeof msg>[1], values?: Record<string, string | number>) => msg('en', key, values);
const PATH = `/g/${GYM_A.id}/followup`;
const TAGS = ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'];
const reportsCaptain = { ...GYM_A, role: 'captain' as const, permissions: ['desk_reports'] };
/** The visible one: a wide screen shows the table, a phone the cards (both are in the page). */
const wa = (page: Page, id: string) => page.locator(`[data-testid=wa-${id}]:visible`);
/** Text that is on screen (the table or the cards, whichever the width shows). */
const see = (page: Page, text: string) => page.getByText(text).locator('visible=true').first();
const calls = (mock: { rpcs: { name: string; body: Record<string, unknown> }[] }) => mock.rpcs.filter((r) => r.name === 'followup_list');
const noSideScroll = (page: Page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth);

async function goToFollowup(page: Page, lang: Lang = 'en') {
  if (isPhone(page)) await (await tools(page, lang)).getByRole('link', { name: msg(lang, 'nav.followup') }).click();
  else await page.getByRole('navigation', { name: msg(lang, 'app.mainNav') }).getByRole('link', { name: msg(lang, 'nav.followup') }).click();
}

/** Stops window.open from opening a tab and records what it was asked. */
async function trapOpen(page: Page) {
  await page.addInitScript(() => {
    (window as unknown as { __opened: unknown[][] }).__opened = [];
    window.open = (...args: unknown[]) => {
      (window as unknown as { __opened: unknown[][] }).__opened.push(args);
      return null;
    };
  });
}
const opened = (page: Page) => page.evaluate(() => (window as unknown as { __opened: unknown[][] }).__opened);

test.describe('owner: Follow-up lists', () => {
  test('opens from the nav after Today and asks for the first list', async ({ page }) => {
    const mock = await open(page, { path: `/g/${GYM_A.id}/today` });
    await goToFollowup(page);
    await expect(page).toHaveURL(new RegExp(`/g/${GYM_A.id}/followup$`));
    await expect(page.getByRole('heading', { level: 1, name: en('fw.title') })).toBeVisible();
    await expect(see(page, 'Mona Adel')).toBeVisible();
    expect(calls(mock)[0]?.body).toEqual({ p_gym_id: GYM_A.id, p_list: 'expiring' });
    await expect(page.getByTestId('followup-note')).toHaveText(en('fw.noteWeb'));
    await expect(page.getByTestId('followup-contacted')).toHaveText('1 of 3 contacted');
  });

  test('the Today tile links to the page', async ({ page }) => {
    await open(page, { path: `/g/${GYM_A.id}/today` });
    await page.getByTestId('today-followup-link').click();
    await expect(page).toHaveURL(new RegExp(`/g/${GYM_A.id}/followup$`));
  });

  test('switches lists and filters by contacted', async ({ page }) => {
    const mock = await open(page, { path: PATH });
    await expect(page.getByTestId('list-expiring')).toHaveAttribute('aria-pressed', 'true');
    await page.getByTestId('show-todo').click();
    await expect(page.getByText('Mona Adel').locator('visible=true')).toHaveCount(0);
    await expect(see(page, 'Landline Lee')).toBeVisible();
    await page.getByTestId('show-done').click();
    await expect(see(page, 'Mona Adel')).toBeVisible();
    await expect(see(page, 'Sara')).toBeVisible();
    await page.getByTestId('list-debt').click();
    await expect(page.getByTestId('list-debt')).toHaveAttribute('aria-pressed', 'true');
    await expect.poll(() => calls(mock).length).toBe(2);
    expect(calls(mock)[1]?.body.p_list).toBe('debt');
    await page.getByTestId('show-all').click();
    await expect(see(page, en('fw.deleted'))).toBeVisible();
    await expect(see(page, en('fw.archived'))).toBeVisible();
    await page.getByTestId('list-expired').click();
    await expect(see(page, 'Omar Hassan')).toBeVisible();
  });

  test('the Stopped coming list shows the days since the last visit, a WhatsApp button and the CSV', async ({ page }) => {
    await trapOpen(page);
    const mock = await open(page, { path: PATH });
    await page.getByTestId('list-inactive').click();
    await expect(page.getByTestId('list-inactive')).toHaveAttribute('aria-pressed', 'true');
    await expect.poll(() => calls(mock).length).toBe(2);
    expect(calls(mock)[1]?.body).toEqual({ p_gym_id: GYM_A.id, p_list: 'inactive' });
    await expect(see(page, 'Nour Samir')).toBeVisible();
    await expect(see(page, en('dk.fu.away.since', { n: 21 }))).toBeVisible();
    await wa(page, 'c6').click();
    expect(new URL(String((await opened(page))[0]?.[0])).pathname).toBe('/201234567890');
    await page.getByTestId('followup-csv').click();
    const [download] = await Promise.all([page.waitForEvent('download'), page.getByTestId('followup-download').click()]);
    expect(download.suggestedFilename()).toBe('azm-followup-inactive-2026-12-14.csv');
    const lines = (await readFile(await download.path(), 'utf8')).slice(1).split('\r\n');
    expect(lines[1]).toMatch(/^Nour Samir,https:\/\/wa\.me\/201234567890,Quarterly,2027-01-20,21,0\.00,2026-11-23,,$/);
  });

  test('WhatsApp opens the link in a new tab, no opener, built from the gym template; no write is sent', async ({ page }) => {
    await trapOpen(page);
    const mock = await open(page, { path: PATH });
    await expect(wa(page, 'c1')).toBeVisible();
    await wa(page, 'c1').click();
    const [args] = await opened(page);
    expect(args?.[1]).toBe('_blank');
    expect(args?.[2]).toBe('noopener,noreferrer');
    const url = new URL(String(args?.[0]));
    expect(url.origin).toBe('https://wa.me');
    expect(url.pathname).toBe('/201012345678');
    expect(url.searchParams.get('text')).toMatch(/^Hello Mona Adel, your Monthly ends .*2026/);
    await wa(page, 'c2').click();
    expect(new URL(String((await opened(page))[1]?.[0])).pathname).toBe('/201003334444');
    await expect(wa(page, 'c3')).toHaveCount(0);
    await expect(page.locator('[data-testid=nomobile-c3]:visible')).toHaveText(en('dk.fu.noMobile'));
    expect(mock.rpcs.filter((r) => r.name !== 'followup_list').map((r) => r.name)).not.toContain('followup_mark');
    expect(calls(mock)).toHaveLength(1);
  });

  test('the export asks first, then gives a CSV with a BOM, the wa.me link and a safe name cell', async ({ page }) => {
    await open(page, { path: PATH });
    await expect(wa(page, 'c1')).toBeVisible();
    await page.getByTestId('followup-csv').click();
    await expect(page.getByTestId('followup-privacy')).toHaveText(en('fw.privacy'));
    const [download] = await Promise.all([page.waitForEvent('download'), page.getByTestId('followup-download').click()]);
    expect(download.suggestedFilename()).toBe('azm-followup-expiring-2026-12-14.csv');
    const text = await readFile(await download.path(), 'utf8');
    expect(text.charCodeAt(0)).toBe(0xfeff);
    const lines = text.slice(1).split('\r\n');
    expect(lines[0]).toBe('Name,WhatsApp link,Package,End date,Days,Debt (EGP),Last visit,Contacted at,Contacted by');
    expect(lines[1]).toMatch(/^Mona Adel,https:\/\/wa\.me\/201012345678,Monthly,2026-12-15,1,0\.00,2026-12-10,20\d\d-.*Z,Sara$/);
    expect(lines.some((l) => l.startsWith("'=Landline Lee,,Monthly"))).toBe(true);
    expect(lines.some((l) => l.startsWith('سارة أحمد,https://wa.me/201003334444,'))).toBe(true);
  });

  test('a list cut at 500 says so and exports the first 500 with its first line', async ({ page }) => {
    const rows = Array.from({ length: 500 }, (_, i) => ({ customer_id: `m${i}`, name: `Member ${i}`, phone: '01012345678', package: 'Monthly', end_date: null, days: null, debt: 100 + i, last_visit: null, archived: false, deleted: false, contacted: null }));
    await open(page, {
      path: PATH,
      followup: { reply: (list) => ({ date: '2026-12-14', as_of: null, list, counts: { expiring: 0, expired: 0, debt: 742, inactive: 0 }, contacted: { expiring: 0, expired: 0, debt: 0, inactive: 0 }, rows, total: 742, truncated: true, templates: {} }) },
    });
    await expect(page.getByTestId('followup-truncated')).toHaveText('Showing the first 500 of 742');
    await expect(page.getByTestId('followup-csv')).toHaveText('Export the first 500');
    await page.getByTestId('followup-csv').click();
    const [download] = await Promise.all([page.waitForEvent('download'), page.getByTestId('followup-download').click()]);
    const text = await readFile(await download.path(), 'utf8');
    expect(text.slice(1).split('\r\n')[0]).toBe('# First 500 of 742 rows');
    expect(text.slice(1).split('\r\n')).toHaveLength(500 + 3);
  });

  test('empty, error with retry, and not set up', async ({ page }) => {
    await open(page, { path: PATH, followup: { reply: (list) => ({ date: '2026-12-14', as_of: null, list, counts: { expiring: 0, expired: 0, debt: 0, inactive: 0 }, contacted: { expiring: 0, expired: 0, debt: 0, inactive: 0 }, rows: [], total: 0, truncated: false, templates: {} }) } });
    await expect(page.getByTestId('followup-empty')).toContainText(en('dk.fu.empty.expiring.title'));
    await expect(page.getByTestId('followup-nodesk')).toHaveText(en('fw.noDesk'));
    await expect(page.getByTestId('followup-csv')).toHaveCount(0);
  });

  test('a server error has a retry; a missing function says the lists are not set up', async ({ page }) => {
    await open(page, { path: PATH, followup: { fails: true } });
    await expect(page.getByRole('button', { name: /retry|try again/i }).first()).toBeVisible();
    const missing = await page.context().newPage();
    await open(missing, { path: PATH, followup: { missing: true } });
    await expect(missing.getByTestId('followup-not-deployed')).toBeVisible();
  });
});

test.describe('captain with desk_reports: counts only', () => {
  test('four cards, the owner-only line, no rows and no names on the wire', async ({ page }) => {
    const mock = await open(page, { path: PATH, gyms: [reportsCaptain] });
    await expect(page.getByTestId('followup-cards')).toBeVisible();
    await expect(page.getByTestId('card-expiring')).toContainText('3');
    await expect(page.getByTestId('card-expiring')).toContainText(en('fw.captainCard', { n: 1 }));
    await expect(page.getByTestId('card-inactive')).toContainText('2');
    await expect(page.getByTestId('followup-owner-only')).toHaveText(en('fw.captainOnly'));
    await expect(page.locator('table')).toHaveCount(0);
    await expect(page.getByTestId('followup-csv')).toHaveCount(0);
    await expect(page.locator('[data-testid^=wa-]')).toHaveCount(0);
    expect(calls(mock)).toHaveLength(1);
  });
  test('a captain without desk_reports does not find the page', async ({ page }) => {
    await open(page, { path: PATH, gyms: [{ ...GYM_A, role: 'captain', permissions: ['members_view'] }] });
    await expect(page.getByTestId('followup')).toHaveCount(0);
  });
});

const looks: { lang: Lang; theme: Theme }[] = [
  { lang: 'en', theme: 'light' },
  { lang: 'ar', theme: 'dark' },
];
for (const { lang, theme } of looks) {
  test(`axe and layout: Follow-up, the export notice and a captain (${lang} ${theme})`, async ({ page }) => {
    const check = async () => {
      const results = await new AxeBuilder({ page }).withTags(TAGS).analyze();
      expect(results.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`)).toEqual([]);
    };
    await open(page, { path: PATH, lang, theme });
    await expect(wa(page, 'c1')).toBeVisible();
    expect(await noSideScroll(page)).toBe(true);
    await check();
    await page.getByTestId('followup-csv').click();
    await expect(page.getByTestId('followup-ask')).toBeVisible();
    await check();
    await page.getByTestId('list-debt').click();
    await expect(see(page, msg(lang, 'fw.deleted'))).toBeVisible();
    expect(await noSideScroll(page)).toBe(true);
    await check();
    await page.getByTestId('list-inactive').click();
    await expect(see(page, 'Nour Samir')).toBeVisible();
    expect(await noSideScroll(page)).toBe(true);
    await check();
    const other = await page.context().newPage();
    await open(other, { path: PATH, lang, theme, gyms: [reportsCaptain] });
    await expect(other.getByTestId('followup-cards')).toBeVisible();
    const results = await new AxeBuilder({ page: other }).withTags(TAGS).analyze();
    expect(results.violations.map((v) => v.id)).toEqual([]);
  });
}
