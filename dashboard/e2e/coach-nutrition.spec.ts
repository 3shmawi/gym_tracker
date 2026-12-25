import AxeBuilder from '@axe-core/playwright';
import type { Page } from '@playwright/test';
import { GYM_A, expect, test, type FakeMember, type FakeNutrition, type Mock, type MockOptions } from './fixtures/supabase';
import { msg } from './fixtures/helpers';
import { open } from './fixtures/members';

// Coach nutrition (migration 0068, N1c): the Nutrition tab of a client. The reads and save_nutrition_plan are faked in
// e2e/fixtures/supabase.ts. The test build turns VITE_NUTRITION on (playwright.config.ts).

const TAGS = ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'];
const GYM = GYM_A.id;
const DAY = 86_400_000;
const uid = (n: number) => `cccccccc-0000-4000-8000-${String(n).padStart(12, '0')}`;
const iso = (ms: number) => new Date(ms).toISOString();
/** The browser's local date (the test runner shares its time zone). */
const dayOf = (offset: number) => {
  const d = new Date(Date.now() + offset * DAY);
  return `${String(d.getFullYear())}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
};
/** Days since the latest Saturday, today included. */
const weekLength = ((new Date().getDay() + 1) % 7) + 1;
const calls = (mock: Mock) => mock.rpcs.filter((r) => r.name === 'save_nutrition_plan');
const noSideScroll = (page: Page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth);
const SHOTS = process.env.E2E_SHOTS_DIR;
const phone = (page: Page) => (page.viewportSize()?.width ?? 1280) <= 720;

function client(n: number, name: string, over: Partial<FakeMember> = {}): FakeMember {
  const now = Date.now();
  return { id: uid(n), gym_id: GYM, display_name: name, role: 'trainee', status: 'active', can_edit_targets: true, can_edit_plan: false, can_build_own_plan: false, joined_at: iso(now - 90 * DAY), ended_at: null, created_at: iso(now - 91 * DAY), contact_phone: null, shares_solo: false, last_workout_at: iso(now - DAY), has_plan: true, ...over };
}
const members = (): FakeMember[] => [{ ...client(1, 'Coach Owner'), role: 'owner', can_edit_plan: true }, client(2, 'Mona Ali'), client(3, 'Ahmed Hassan')];
const seeded = (): FakeNutrition => ({
  plans: {},
  shares: { [uid(2)]: dayOf(-30) },
  days: [
    { membership_id: uid(2), day: dayOf(0), followed: 'followed', water_ml: 1500 },
    { membership_id: uid(2), day: dayOf(-1), followed: 'partly', water_ml: null },
    { membership_id: uid(2), day: dayOf(-2), followed: 'not_followed', water_ml: 750 },
  ],
});
const options = (): MockOptions => ({ gyms: [{ ...GYM_A, name: 'Coach Space', role: 'owner', kind: 'coach' }], members: members(), invites: [], coaching: { nutrition: seeded() } });
const tab = (n: number) => `/g/${GYM}/members/${uid(n)}/nutrition`;

for (const lang of ['en', 'ar'] as const) {
  const t = (key: Parameters<typeof msg>[1], values?: Record<string, string | number>) => msg(lang, key, values);
  test.describe(`coach nutrition (${lang})`, () => {
    test('the coach sets targets; too low is refused with no call', async ({ page }) => {
      const mock = await open(page, { ...options(), path: tab(2), lang });
      await expect(page.getByTestId('member-tab-nutrition')).toHaveAttribute('aria-current', 'page');
      await expect(page.getByTestId('nutrition-none')).toHaveText(t('nutrition.none'));
      await expect(page.getByTestId('nutrition-save')).toBeDisabled();

      await page.getByTestId('nutrition-protein').fill('50');
      await page.getByTestId('nutrition-carbs').fill('100');
      await page.getByTestId('nutrition-fat').fill('30');
      await page.getByTestId('nutrition-save').click();
      await expect(page.getByTestId('nutrition-problem')).toHaveText(t('nutrition.err.low'));
      expect(calls(mock)).toHaveLength(0);

      await page.getByTestId('nutrition-protein').fill(lang === 'ar' ? '١٥٠' : '150');
      await page.getByTestId('nutrition-carbs').fill('220');
      await page.getByTestId('nutrition-fat').fill('69');
      await page.getByTestId('nutrition-water').fill('2.5');
      await page.getByTestId('nutrition-note').fill('<b>أكل البيت</b>');
      await expect(page.getByTestId('nutrition-kcal')).toContainText('2,101');
      await expect(page.getByTestId('nutrition-kcal')).toContainText('2,100');
      await page.getByTestId('nutrition-save').click();
      await expect(page.getByTestId('nutrition-notice')).toHaveText(t('nutrition.saved', { name: 'Mona Ali' }));
      expect(calls(mock)[0]?.body).toEqual({ p_membership: uid(2), p_base_version: 0, p_body: { targets: { protein_g: 150, carbs_g: 220, fat_g: 69, water_ml: 2500 }, note: '<b>أكل البيت</b>' } });
      await expect(page.getByTestId('nutrition-save')).toBeDisabled();
      await expect(page.getByTestId('nutrition-none')).toHaveCount(0);
      expect(await noSideScroll(page)).toBe(true);
      if (SHOTS) await page.screenshot({ path: `${SHOTS}/nutrition-${lang}-${phone(page) ? 'phone' : 'desktop'}.png`, fullPage: true });
    });

    test('this week shows the shared days, or says the client does not share', async ({ page }) => {
      await open(page, { ...options(), path: tab(2), lang });
      const days = page.getByTestId('nutrition-day');
      await expect(days).toHaveCount(weekLength);
      await expect(days.last()).toContainText(t('nutrition.followed'));
      await expect(days.last()).toContainText(t('nutrition.litres', { l: '1.5' }));
      await expect(page.getByTestId('nutrition-since')).toBeVisible();
      await page.goto(tab(3));
      await expect(page.getByTestId('nutrition-unshared')).toHaveText(t('nutrition.unshared', { name: 'Ahmed Hassan' }));
      await expect(page.getByTestId('nutrition-day')).toHaveCount(0);
      expect(await noSideScroll(page)).toBe(true);
    });

    test('is accessible', async ({ page }) => {
      await open(page, { ...options(), path: tab(2), lang });
      await expect(page.getByTestId('nutrition-day').first()).toBeVisible();
      await page.getByTestId('nutrition-protein').fill('10');
      await page.getByTestId('nutrition-carbs').fill('10');
      await page.getByTestId('nutrition-fat').fill('10');
      await page.getByTestId('nutrition-save').click();
      await expect(page.getByTestId('nutrition-problem')).toBeVisible();
      const result = await new AxeBuilder({ page }).withTags(TAGS).analyze();
      expect(result.violations.map((v) => `${v.id}: ${v.nodes.length}`)).toEqual([]);
    });
  });
}
