import type { Page } from '@playwright/test';
import { wrongSide } from './fixtures/align';
import { msg, type Lang } from './fixtures/helpers';
import { MEMBERS_PATH, isPhone, memberPath, open } from './fixtures/members';
import { ahmedProgress } from './fixtures/progress';
import { GYM_A, GYM_B, M, expect, samplePlan, test } from './fixtures/supabase';

// Mixed Arabic and English: a name in the other language keeps the page's side, so a column never has some
// words at the left and some at the right.

const plans = { [M.ahmed]: { body: samplePlan(), version: 2, updated_by: M.captain, updated_at: '2026-11-09T10:00:00Z' } };
const progress = { [M.ahmed]: ahmedProgress() };
const gyms = [{ ...GYM_A, role: 'owner' as const }, { ...GYM_B, role: 'captain' as const }];

const screens: { name: string; path: string; ready: (page: Page, lang: Lang) => Promise<void> }[] = [
  { name: 'gyms', path: '/gyms', ready: async (page) => { await expect(page.getByText(GYM_A.name).first()).toBeVisible(); } },
  { name: 'members', path: MEMBERS_PATH, ready: async (page) => { await expect(page.getByText('Ahmed Hassan').filter({ visible: true }).first()).toBeVisible(); } },
  {
    name: 'member with progress',
    path: memberPath(M.ahmed),
    ready: async (page, lang) => {
      const summaries = page.getByText(msg(lang, 'prog.showTable'));
      await expect(summaries.first()).toBeVisible();
      for (const summary of await summaries.all()) await summary.click();
    },
  },
  { name: 'plan', path: `${memberPath(M.ahmed)}/plan`, ready: async (page, lang) => { await expect(page.getByRole('button', { name: msg(lang, 'plan.save') })).toBeVisible(); } },
  { name: 'settings', path: `/g/${GYM_A.id}/settings`, ready: async (page, lang) => { await expect(page.getByRole('heading', { level: 1, name: msg(lang, 'set.title') })).toBeVisible(); } },
];

for (const lang of ['ar', 'en'] as const) {
  for (const screen of screens) {
    test(`text keeps the page's side: ${screen.name} (${lang})`, async ({ page }) => {
      await open(page, { path: screen.path, lang, gyms, plans, progress });
      await screen.ready(page, lang);
      expect(await wrongSide(page)).toEqual([]);
      if (!isPhone(page)) return;
      // A phone table: every column name starts its row, numbers included.
      const directions = await page.locator('table.stack-t:not(.plan-t) td[data-label]').evaluateAll((cells) => cells.map((c) => `${getComputedStyle(c).flexDirection} ${getComputedStyle(c).direction}`));
      expect(new Set(directions).size).toBeLessThanOrEqual(1);
      for (const d of directions) expect(d).toBe(`row ${lang === 'ar' ? 'rtl' : 'ltr'}`);
    });
  }

  test(`the phone menu: the gym's name sits over its role (${lang})`, async ({ page }) => {
    test.skip(!isPhone(page), 'the phone menu only');
    await open(page, { lang, gyms });
    await page.getByRole('button', { name: msg(lang, 'app.openMenu') }).click();
    await expect(page.locator('#menu-panel .gym-name')).toHaveText(GYM_A.name);
    expect(await wrongSide(page)).toEqual([]);
  });
}
