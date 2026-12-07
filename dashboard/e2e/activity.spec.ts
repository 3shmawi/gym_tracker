import AxeBuilder from '@axe-core/playwright';
import { GYM_A, M, expect, seedActivity, test } from './fixtures/supabase';
import { msg, tools, type Lang, type Theme } from './fixtures/helpers';
import { open } from './fixtures/members';

// The owner's Activity page (migration 0031): who changed what, newest first.

const en = (key: Parameters<typeof msg>[1], values?: Record<string, string | number>) => msg('en', key, values);
const ACTIVITY_PATH = `/g/${GYM_A.id}/activity`;
const rows = (page: import('@playwright/test').Page) => page.getByTestId('activity-row');

async function toActivity(page: import('@playwright/test').Page) {
  const panel = await tools(page);
  // The links are in the side nav on desktop, in the menu panel on a phone.
  const phone = (page.viewportSize()?.width ?? 1280) <= 720;
  if (phone) await panel.getByRole('link', { name: en('nav.activity') }).click();
  else await page.getByRole('navigation', { name: en('app.mainNav') }).getByRole('link', { name: en('nav.activity') }).click();
}

test.describe('owner: Activity', () => {
  test('opens from the nav, lists the changes newest first with names, and filters by kind', async ({ page }) => {
    const mock = await open(page, { activity: seedActivity(12) });
    await toActivity(page);
    await expect(page).toHaveURL(new RegExp(`/g/${GYM_A.id}/activity$`));
    await expect(page.getByRole('heading', { level: 1, name: en('activity.title') })).toBeVisible();
    await expect(page.getByText(en('activity.subtitle'))).toBeVisible();
    await expect(rows(page)).toHaveCount(12);
    // Newest first: the last seeded row (index 11 → kind of i % 5 = 1) is a member added.
    await expect(rows(page).first()).toContainText('Omar Captain added Youssef Khaled');
    await expect(rows(page).nth(1)).toContainText("Sara Owner saved Ahmed Hassan's plan (3 days)");
    await expect(rows(page).filter({ hasText: "changed the gym's settings (name)" }).first()).toBeVisible();
    await expect(page.locator('[data-testid=activity-row] time').first()).toHaveAttribute('datetime', /^\d{4}-\d{2}-\d{2}T/);

    await page.getByTestId('activity-filter-kind').selectOption('plans');
    await expect(rows(page)).toHaveCount(3);
    for (const row of await rows(page).all()) await expect(row).toContainText('saved');
    await page.getByTestId('activity-filter-person').selectOption(M.owner);
    await expect(rows(page)).toHaveCount(2);
    await page.getByTestId('activity-filter-member').selectOption(M.mona);
    await expect(page.getByRole('heading', { name: en('activity.noMatchTitle') })).toBeVisible();
    await page.getByRole('main').getByRole('button', { name: en('activity.clearFilters') }).last().click();
    await expect(rows(page)).toHaveCount(12);
    // The page only reads.
    expect(mock.requests.filter((r) => r.path === '/rest/v1/gym_activity' && r.method !== 'GET')).toEqual([]);
  });

  test('filters by date', async ({ page }) => {
    await open(page, { path: ACTIVITY_PATH, activity: seedActivity(6) });
    await expect(rows(page)).toHaveCount(6);
    await page.getByTestId('activity-filter-from').fill('2099-01-01');
    await expect(page.getByRole('heading', { name: en('activity.noMatchTitle') })).toBeVisible();
    await page.getByTestId('activity-filter-from').fill('2020-01-01');
    await page.getByTestId('activity-filter-to').fill('2099-01-01');
    await expect(rows(page)).toHaveCount(6);
  });

  test('loads 50 at a time and "Load more" adds the rest without repeating a row', async ({ page }) => {
    await open(page, { path: ACTIVITY_PATH, activity: seedActivity(120) });
    await expect(rows(page)).toHaveCount(50);
    await page.getByTestId('activity-more').click();
    await expect(rows(page)).toHaveCount(100);
    await page.getByTestId('activity-more').click();
    await expect(rows(page)).toHaveCount(120);
    await expect(page.getByTestId('activity-more')).toHaveCount(0);
  });

  test('nothing yet: a calm empty state', async ({ page }) => {
    await open(page, { path: ACTIVITY_PATH, activity: [] });
    await expect(page.getByRole('heading', { name: en('activity.emptyTitle') })).toBeVisible();
  });

  test('before migration 0031: "turns on after the next update"', async ({ page }) => {
    await open(page, { path: ACTIVITY_PATH, noActivity: true });
    await expect(page.getByText(en('activity.missingTitle'))).toBeVisible();
  });

  test('a failed load shows Retry, and Retry works', async ({ page }) => {
    const mock = await open(page, { path: ACTIVITY_PATH, activity: seedActivity(3), restFails: true });
    await expect(page.getByRole('heading', { name: en('state.errorTitle') })).toBeVisible();
    mock.recover();
    await page.getByRole('button', { name: en('state.retry') }).click();
    await expect(rows(page)).toHaveCount(3);
  });

  test('the page is in Arabic too, right to left', async ({ page }) => {
    await open(page, { path: ACTIVITY_PATH, lang: 'ar', activity: seedActivity(5) });
    await expect(page.locator('html')).toHaveAttribute('dir', 'rtl');
    await expect(page.getByRole('heading', { level: 1, name: msg('ar', 'activity.title') })).toBeVisible();
    await expect(rows(page).first()).toContainText('أنهى عضوية Hana Adel');
  });
});

test.describe('captain: no Activity', () => {
  test('there is no link, and the address is "not found" without asking the server', async ({ page }) => {
    const mock = await open(page, { gyms: [{ ...GYM_A, role: 'captain' }], activity: seedActivity(3) });
    await expect(page.getByRole('heading', { level: 1, name: en('members.title') })).toBeVisible();
    await expect(page.getByRole('link', { name: en('nav.activity') })).toHaveCount(0);
    await page.goto(ACTIVITY_PATH);
    await expect(page.getByRole('heading', { name: en('state.notFoundTitle') })).toBeVisible();
    await expect(page.getByTestId('activity-list')).toHaveCount(0);
    expect(mock.requests.filter((r) => r.path === '/rest/v1/gym_activity')).toEqual([]);
  });
});

const TAGS = ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'];
const looks: { lang: Lang; theme: Theme }[] = [
  { lang: 'en', theme: 'light' },
  { lang: 'ar', theme: 'dark' },
];
for (const { lang, theme } of looks) {
  test(`axe: activity list, empty, filtered-empty and not-yet (${lang} ${theme})`, async ({ page }) => {
    const check = async () => {
      const results = await new AxeBuilder({ page }).withTags(TAGS).analyze();
      expect(results.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`)).toEqual([]);
    };
    await open(page, { path: ACTIVITY_PATH, lang, theme, activity: seedActivity(60) });
    await expect(rows(page)).toHaveCount(50);
    await check();
    await page.getByTestId('activity-filter-from').fill('2099-01-01');
    await expect(page.getByRole('heading', { name: msg(lang, 'activity.noMatchTitle') })).toBeVisible();
    await check();
  });

  test(`axe: activity empty and not there yet (${lang} ${theme})`, async ({ page }) => {
    await open(page, { path: ACTIVITY_PATH, lang, theme, activity: [] });
    await expect(page.getByRole('heading', { name: msg(lang, 'activity.emptyTitle') })).toBeVisible();
    expect((await new AxeBuilder({ page }).withTags(TAGS).analyze()).violations).toEqual([]);
    await open(page, { path: ACTIVITY_PATH, lang, theme, noActivity: true });
    await expect(page.getByText(msg(lang, 'activity.missingTitle'))).toBeVisible();
    expect((await new AxeBuilder({ page }).withTags(TAGS).analyze()).violations).toEqual([]);
  });
}
