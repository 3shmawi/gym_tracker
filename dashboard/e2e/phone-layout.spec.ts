import type { Page } from '@playwright/test';
import { GYM_A, M, expect, samplePlan, test } from './fixtures/supabase';
import { msg, type Lang } from './fixtures/helpers';
import { ADD_PATH, isPhone, memberPath, MEMBERS_PATH, open } from './fixtures/members';
import { ahmedProgress } from './fixtures/progress';

// The dashboard is usable on a phone: no page scrolls sideways, and a plan
// exercise's name has room to be read (it once wrapped one letter per line).
// Phone project only; it also checks a 320 px screen for the plan and member pages.

const plan = { body: samplePlan(), version: 2, updated_by: M.captain, updated_at: '2026-11-09T10:00:00Z' };
const plans = { [M.ahmed]: plan };
const progress = { [M.ahmed]: ahmedProgress() };
const template = { id: 'f0000000-0000-4000-8000-00000000000b', gym_id: GYM_A.id, name: { ar: 'قالب', en: 'Push pull legs' }, body: samplePlan(), version: 1, updated_at: '2026-11-09T10:00:00Z' };

const noSideScroll = (page: Page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth);

interface Screen {
  readonly name: string;
  readonly path: string;
  readonly ready: (page: Page, lang: Lang) => Promise<void>;
  readonly extra?: (page: Page) => Promise<void>;
}

const screens: Screen[] = [
  { name: 'members', path: MEMBERS_PATH, ready: async (page) => { await expect(page.getByRole('listitem').filter({ hasText: 'Ahmed Hassan' })).toBeVisible(); } },
  {
    name: 'member with progress',
    path: memberPath(M.ahmed),
    ready: async (page, lang) => {
      const panel = page.getByRole('region', { name: msg(lang, 'prog.title', { gym: GYM_A.name }) });
      await expect(panel.getByLabel(msg(lang, 'prog.exPick'), { exact: true })).toBeVisible();
      await expect(panel.getByRole('img', { name: /./ }).first()).toBeVisible();
      for (const summary of await panel.getByText(msg(lang, 'prog.showTable')).all()) await summary.click();
    },
  },
  {
    name: 'plan',
    path: `${memberPath(M.ahmed)}/plan`,
    ready: async (page, lang) => { await expect(page.getByRole('button', { name: msg(lang, 'plan.save') })).toBeVisible(); },
    extra: async (page) => {
      const name = page.locator('table.plan-t b.plain').first();
      await expect(name).toBeVisible();
      expect((await name.boundingBox())?.width ?? 0).toBeGreaterThan(120);
      // The sticky save bar spans the content, not the middle of a wider page.
      const bar = await page.locator('.save-bar').boundingBox();
      const width = page.viewportSize()?.width ?? 0;
      expect(bar?.width ?? 0).toBeGreaterThan(width - 60);
    },
  },
  { name: 'exercises', path: `/g/${GYM_A.id}/exercises`, ready: async (page, lang) => { await expect(page.getByRole('heading', { level: 1, name: msg(lang, 'ex.title') })).toBeVisible(); } },
  { name: 'one exercise', path: `/g/${GYM_A.id}/exercises/flat_db_press`, ready: async (page) => { await expect(page.getByRole('heading', { level: 1 })).toBeVisible(); } },
  { name: 'templates', path: `/g/${GYM_A.id}/templates`, ready: async (page) => { await expect(page.getByText('Push pull legs').or(page.getByText('قالب')).first()).toBeVisible(); } },
  { name: 'settings', path: `/g/${GYM_A.id}/settings`, ready: async (page, lang) => { await expect(page.getByRole('heading', { level: 1, name: msg(lang, 'set.title') })).toBeVisible(); } },
  { name: 'add members', path: ADD_PATH, ready: async (page, lang) => { await expect(page.getByLabel(msg(lang, 'add.names'))).toBeVisible(); } },
];

for (const lang of ['ar', 'en'] as const) {
  for (const screen of screens) {
    test(`no sideways scroll: ${screen.name} (${lang})`, async ({ page }) => {
      test.skip(!isPhone(page), 'the phone layout only');
      await open(page, { path: screen.path, lang, theme: lang === 'ar' ? 'dark' : 'light', plans, progress, templates: [template] });
      await screen.ready(page, lang);
      expect(await noSideScroll(page)).toBe(true);
      await screen.extra?.(page);
    });
  }
}

for (const lang of ['ar', 'en'] as const) {
  for (const screen of screens.filter((s) => s.name === 'plan' || s.name === 'member with progress' || s.name === 'members')) {
    test(`no sideways scroll at 320px: ${screen.name} (${lang})`, async ({ page }) => {
      test.skip(!isPhone(page), 'the phone layout only');
      await page.setViewportSize({ width: 320, height: 640 });
      await open(page, { path: screen.path, lang, theme: 'dark', plans, progress });
      await screen.ready(page, lang);
      expect(await noSideScroll(page)).toBe(true);
      await screen.extra?.(page);
    });
  }
}

test('the members list: every card has the same width, the menu button is inside its card', async ({ page }) => {
  test.skip(!isPhone(page), 'the phone layout only');
  await open(page, { path: MEMBERS_PATH, lang: 'ar', theme: 'dark', plans });
  await expect(page.getByRole('listitem').filter({ hasText: 'Ahmed Hassan' })).toBeVisible();
  const cards = await page.locator('ul.mcards > li .mcard').evaluateAll((els) => els.map((el) => Math.round(el.getBoundingClientRect().width)));
  expect(cards.length).toBeGreaterThan(3);
  expect(new Set(cards).size).toBe(1);
  const box = await page.locator('ul.mcards > li').filter({ hasText: 'Ahmed Hassan' }).locator('.mcard').boundingBox();
  const more = await page.getByRole('button', { name: msg('ar', 'members.quickMore', { name: 'Ahmed Hassan' }) }).boundingBox();
  expect(more && box && more.x >= box.x && more.x + more.width <= box.x + box.width).toBe(true);
  expect(more?.height ?? 0).toBeGreaterThanOrEqual(44);
});

test('the tabs scroll in one line and keep 44px targets', async ({ page }) => {
  test.skip(!isPhone(page), 'the phone layout only');
  await page.setViewportSize({ width: 320, height: 640 });
  await open(page, { path: MEMBERS_PATH, lang: 'ar', theme: 'dark' });
  await expect(page.locator('.seg button').first()).toBeVisible();
  const tops = await page.locator('.seg button').evaluateAll((els) => els.map((el) => Math.round(el.getBoundingClientRect().top)));
  expect(new Set(tops).size).toBe(1);
  for (const b of await page.locator('.seg button').all()) expect((await b.boundingBox())?.height ?? 0).toBeGreaterThanOrEqual(44);
});

test('the charts draw their text at 11px or more on a phone', async ({ page }) => {
  test.skip(!isPhone(page), 'the phone layout only');
  await open(page, { path: memberPath(M.ahmed), plans, progress });
  const chart = page.locator('.chart svg').first();
  await expect(chart).toBeVisible();
  const scale = await chart.evaluate((svg) => {
    const box = svg.getBoundingClientRect();
    const view = (svg as SVGSVGElement).viewBox.baseVal;
    return box.width / view.width;
  });
  expect(scale * 11).toBeGreaterThanOrEqual(10.5);
});
