import AxeBuilder from '@axe-core/playwright';
import type { Page } from '@playwright/test';
import { GYM_A, expect, test, type FakeMealTemplate, type FakeMember, type FakeNutrition, type Mock, type MockOptions } from './fixtures/supabase';
import { msg } from './fixtures/helpers';
import { open } from './fixtures/members';

// Coach nutrition (migrations 0068 and 0070, N1c and N2c): the Nutrition tab of a client with its meals, the meal
// templates page and the check-in's result. The reads and functions are faked in e2e/fixtures/supabase.ts. The test build turns VITE_NUTRITION on (playwright.config.ts).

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

const TARGETS = { protein_g: 150, carbs_g: 220, fat_g: 69 };
const lunch = {
  id: 'm1',
  name: 'Lunch',
  options: [
    { id: 'o1', name: 'Chicken and rice', foods: 'Grilled chicken 180 g\nRice 200 g, salad', protein_g: 55, carbs_g: 72, fat_g: 23 },
    { id: 'o2', name: 'Koshary, small', foods: 'Koshary 350 g, 2 boiled eggs', protein_g: 32, carbs_g: 100, fat_g: 20 },
  ],
};
const breakfast = { id: 'm2', name: 'Breakfast', options: [{ id: 'o1', name: 'Eggs and foul', foods: '3 eggs, foul 150 g, 1 baladi bread', protein_g: 32, carbs_g: 48, fat_g: 18 }] };
const template = (): FakeMealTemplate => ({ id: '99999999-0000-4000-8000-000000000001', gym_id: GYM, name: 'Fat loss 1,800', version: 1, body: { targets: { protein_g: 150, carbs_g: 170, fat_g: 58 }, meals: [breakfast, lunch] } });
const planOptions = (nutrition: Partial<FakeNutrition> = {}, body: Record<string, unknown> = { targets: TARGETS, note: 'Protein first.', meals: [breakfast, lunch] }): MockOptions => ({
  ...options(),
  coaching: { nutrition: { ...seeded(), plans: { [uid(2)]: { version: 3, body } }, ...nutrition } },
});
const templatesPath = `/g/${GYM}/meal-templates`;
const rpc = (mock: Mock, name: string) => mock.rpcs.filter((r) => r.name === name);
const axe = async (page: Page) => (await new AxeBuilder({ page }).withTags(TAGS).analyze()).violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`);
const shot = async (page: Page, name: string) => {
  if (SHOTS) await page.screenshot({ path: `${SHOTS}/${name}.png`, fullPage: true });
};

for (const lang of ['en', 'ar'] as const) {
  const t = (key: Parameters<typeof msg>[1], values?: Record<string, string | number>) => msg(lang, key, values);
  test.describe(`meals and meal templates (${lang})`, () => {
    test('adds, edits and reorders meals and saves exactly that', async ({ page }) => {
      const mock = await open(page, { ...options(), path: tab(2), lang });
      for (const [field, value] of [['protein', '50'], ['carbs', '200'], ['fat', '40']] as const) await page.getByTestId(`nutrition-${field}`).fill(value);
      await page.getByTestId('nutrition-add-meal').click();
      await page.getByTestId('meal-done').click();
      await expect(page.getByTestId('meal-problem').first()).toHaveText(t('nutrition.meal.errName'));
      await expect(page.getByTestId('meal-name')).toBeFocused();
      await page.getByTestId('meal-name').fill('Lunch');
      await page.getByTestId('meal-option-name').fill('Chicken');
      await page.getByTestId('meal-option-protein').fill('50');
      await page.getByTestId('meal-done').click();
      await expect(page.getByTestId('meal-problem')).toHaveText(t('nutrition.meal.errMacros'));
      await page.getByTestId('meal-option-carbs').fill('200');
      await page.getByTestId('meal-option-fat').fill('40');
      await page.getByTestId('meal-add-option').click();
      await page.getByTestId('meal-option-name').nth(1).fill('<b>كشري</b>');
      await page.getByTestId('meal-option-foods').nth(1).fill('Koshary 350 g\nSalad');
      await page.getByTestId('meal-option-first').nth(1).click();
      await expect(page.getByTestId('meal-option-name').first()).toHaveValue('<b>كشري</b>');
      await page.getByTestId('meal-done').click();
      await expect(page.getByTestId('nutrition-sum')).toHaveText(t('nutrition.sum.unknown'));

      await page.getByTestId('nutrition-add-meal').click();
      await page.getByTestId('meal-name').fill('Breakfast');
      await page.getByTestId('meal-option-name').fill('Eggs');
      await page.getByTestId('meal-done').click();
      // By keyboard: the moved meal keeps the focus.
      await page.getByTestId('nutrition-meal-up').nth(1).focus();
      await page.keyboard.press('Enter');
      await expect(page.getByTestId('nutrition-meal').first()).toContainText('Breakfast');
      await expect(page.getByTestId('nutrition-meal-down').first()).toBeFocused();

      await page.getByTestId('nutrition-save').click();
      await expect(page.getByTestId('nutrition-notice')).toHaveText(t('nutrition.saved', { name: 'Mona Ali' }));
      const id = expect.stringMatching(/^[a-z0-9]{1,16}$/) as unknown as string;
      expect(calls(mock)[0]?.body).toEqual({
        p_membership: uid(2),
        p_base_version: 0,
        p_body: {
          targets: { protein_g: 50, carbs_g: 200, fat_g: 40 },
          meals: [
            { id, name: 'Breakfast', options: [{ id, name: 'Eggs' }] },
            { id, name: 'Lunch', options: [{ id, name: '<b>كشري</b>', foods: 'Koshary 350 g\nSalad' }, { id, name: 'Chicken', protein_g: 50, carbs_g: 200, fat_g: 40 }] },
          ],
        },
      });

      // Ids stay on rename; deleting the last meal takes the key away.
      const sent = (calls(mock)[0]?.body as { p_body: { meals: { id: string; options: { id: string }[] }[] } }).p_body.meals;
      await page.getByTestId('nutrition-option-edit').first().click();
      await page.getByTestId('meal-name').fill('Early breakfast');
      await page.getByTestId('meal-done').click();
      await page.getByTestId('nutrition-save').click();
      await expect.poll(() => calls(mock).length).toBe(2);
      expect((calls(mock)[1]?.body as { p_body: { meals: unknown[] } }).p_body.meals[0]).toEqual({ id: sent[0]?.id, name: 'Early breakfast', options: [{ id: sent[0]?.options[0]?.id, name: 'Eggs' }] });
      for (let i = 0; i < 2; i++) {
        await page.getByTestId('nutrition-meal-delete').first().click();
        await page.getByRole('dialog').getByRole('button', { name: t('nutrition.meal.deleteGo') }).click();
      }
      await page.getByTestId('nutrition-save').click();
      await expect.poll(() => calls(mock).length).toBe(3);
      expect((calls(mock)[2]?.body as { p_body: unknown }).p_body).toEqual({ targets: { protein_g: 50, carbs_g: 200, fat_g: 40 } });
    });

    test('shows the meals, the sum and the ticks; a stale version keeps the draft', async ({ page }) => {
      const days = [
        { membership_id: uid(2), day: dayOf(0), followed: 'partly' as const, water_ml: 1500, meals: { m1: 'o1' }, meals_total: 2 },
      ];
      const mock = await open(page, { ...planOptions({ days }), path: tab(2), lang });
      await expect(page.getByTestId('nutrition-option')).toHaveCount(3);
      await expect(page.getByTestId('nutrition-day').last()).toContainText(t('nutrition.mealsDone', { done: 1, total: 2 }));
      await expect(page.getByTestId('nutrition-sum')).toHaveText(t('nutrition.sum.under', { kcal: 1200, by: 900 }));
      expect(await noSideScroll(page)).toBe(true);
      await shot(page, `meals-tab-${lang}-${phone(page) ? 'phone' : 'desktop'}`);
      expect(await axe(page)).toEqual([]);

      await page.getByTestId('nutrition-option-edit').nth(1).click();
      await expect(page.getByTestId('meal-option-name').first()).toBeFocused();
      expect(await axe(page)).toEqual([]);
      await shot(page, `meals-editor-${lang}-${phone(page) ? 'phone' : 'desktop'}`);
      await page.getByTestId('meal-option-name').first().fill('Grilled chicken');
      await page.getByTestId('meal-done').click();
      await expect(page.getByTestId('nutrition-option-edit').nth(1)).toBeFocused();
      // Saved elsewhere meanwhile.
      mock.coach.nutrition.plans[uid(2)] = { version: 4, body: { targets: TARGETS } };
      await page.getByTestId('nutrition-save').click();
      await expect(page.getByTestId('nutrition-conflict')).toContainText(t('nutrition.changed'));
      await expect(page.getByTestId('nutrition-option').nth(1)).toContainText('Grilled chicken');
      await page.getByTestId('nutrition-latest').click();
      await expect(page.getByTestId('nutrition-option')).toHaveCount(0);
    });

    test('uses a template: saved at once, the note stays; and saves the plan as one', async ({ page }) => {
      const mock = await open(page, { ...planOptions({ templates: [template()] }, { targets: TARGETS, note: 'Protein first.' }), path: tab(2), lang });
      await page.getByTestId('nutrition-protein').fill('160');
      await page.getByTestId('nutrition-use-template').click();
      const dialog = page.getByRole('dialog');
      await expect(dialog.getByRole('heading')).toHaveText(t('nutrition.use.title', { template: 'Fat loss 1,800', name: 'Mona Ali' }));
      await expect(page.getByTestId('use-unsaved')).toHaveText(t('nutrition.use.unsaved'));
      expect(await axe(page)).toEqual([]);
      await page.getByTestId('use-go').click();
      await expect(page.getByTestId('nutrition-notice')).toHaveText(t('nutrition.saved', { name: 'Mona Ali' }));
      expect(calls(mock)[0]?.body).toEqual({ p_membership: uid(2), p_base_version: 3, p_body: { ...template().body, note: 'Protein first.' } });
      await expect(page.getByTestId('nutrition-protein')).toHaveValue('150');
      await expect(page.getByTestId('nutrition-save')).toBeDisabled();

      await page.getByTestId('nutrition-save-template').click();
      await page.getByTestId('save-template-name').fill('  Mona week one ');
      await page.getByTestId('save-template-go').click();
      await expect(page.getByTestId('nutrition-notice')).toHaveText(t('nutrition.tpl.saved'));
      expect(rpc(mock, 'save_nutrition_template')[0]?.body).toEqual({ p_gym: GYM, p_id: null, p_base_version: 0, p_name: 'Mona week one', p_body: template().body });
    });

    test('creates, edits, duplicates and deletes a template', async ({ page }) => {
      const mock = await open(page, { ...planOptions(), path: templatesPath, lang });
      await expect(page.getByTestId('template-empty')).toBeVisible();
      await page.getByTestId('template-new').click();
      await page.getByTestId('template-save').click();
      await expect(page.getByTestId('template-problem')).toHaveText(t('nutrition.tpl.errName'));
      await page.getByTestId('template-name').fill('Lean bulk');
      for (const [field, value] of [['protein', '150'], ['carbs', '170'], ['fat', '58']] as const) await page.getByTestId(`nutrition-${field}`).fill(value);
      await page.getByTestId('template-save').click();
      await expect(page.getByTestId('template-failure')).toHaveText(t('nutrition.tpl.needMeals'));
      await page.getByTestId('nutrition-add-meal').click();
      await page.getByTestId('meal-name').fill('Lunch');
      await page.getByTestId('meal-option-name').fill('Tuna and potato');
      await page.getByTestId('meal-done').click();
      await page.getByTestId('template-save').click();
      await expect(page.getByTestId('template-row')).toHaveCount(1);
      expect(rpc(mock, 'save_nutrition_template')[0]?.body).toMatchObject({ p_id: null, p_base_version: 0, p_name: 'Lean bulk', p_body: { targets: { protein_g: 150, carbs_g: 170, fat_g: 58 }, meals: [{ name: 'Lunch', options: [{ name: 'Tuna and potato' }] }] } });
      await expect(page.getByTestId('template-row')).toContainText(t('nutrition.tpl.target', { kcal: 1800, protein: 150 }));

      await page.getByTestId('template-duplicate').click();
      await expect(page.getByTestId('template-row')).toHaveCount(2);
      expect(rpc(mock, 'save_nutrition_template')[1]?.body).toMatchObject({ p_id: null, p_name: t('nutrition.tpl.copyName', { name: 'Lean bulk' }) });

      await page.getByTestId('template-edit').first().click();
      await page.getByTestId('template-name').fill('Lean bulk 2');
      // Changed somewhere else: the draft stays until the coach loads the latest.
      const first = mock.coach.nutrition.templates?.[0];
      if (first) first.version = 7;
      await page.getByTestId('template-save').click();
      await expect(page.getByTestId('template-conflict')).toContainText(t('nutrition.tpl.changed'));
      await expect(page.getByTestId('template-name')).toHaveValue('Lean bulk 2');
      await page.getByTestId('template-latest').click();
      await expect(page.getByTestId('template-name')).toHaveValue('Lean bulk');
      await page.getByTestId('template-name').fill('Lean bulk 3');
      await page.getByTestId('template-save').click();
      await expect(page.getByTestId('template-row').first()).toContainText('Lean bulk 3');

      await page.getByTestId('template-delete').first().click();
      await page.getByRole('dialog').getByRole('button', { name: t('tpl.delete') }).click();
      await expect(page.getByTestId('template-row')).toHaveCount(1);
      expect(rpc(mock, 'delete_nutrition_template')).toHaveLength(1);
      expect(await noSideScroll(page)).toBe(true);
    });

    test('the templates page and its editor are accessible and fit', async ({ page }) => {
      await open(page, { ...planOptions({ templates: [template(), { ...template(), id: '99999999-0000-4000-8000-000000000002', name: 'تنشيف ١٨٠٠' }] }), path: templatesPath, lang });
      await expect(page.getByTestId('template-row')).toHaveCount(2);
      expect(await noSideScroll(page)).toBe(true);
      expect(await axe(page)).toEqual([]);
      await shot(page, `meal-templates-${lang}-${phone(page) ? 'phone' : 'desktop'}`);
      await page.getByTestId('template-edit').first().click();
      await expect(page.getByTestId('nutrition-option')).toHaveCount(3);
      expect(await noSideScroll(page)).toBe(true);
      expect(await axe(page)).toEqual([]);
    });

    test('the check-in shows the week of nutrition, or nothing', async ({ page }) => {
      const row = { id: '88888888-0000-4000-8000-000000000001', gym_id: GYM, person_id: uid(20), membership_id: uid(2), week_start: '2026-12-19', submitted_at: '2026-12-19T10:00:00Z', mood: 4, energy: null, sleep: null, hunger: null, adherence: null, notes: null, body: null, photo_ids: [], coach_reply: null, replied_at: null, seen_by_coach_at: null };
      await open(page, {
        ...options(),
        coaching: {
          checkins: [
            { ...row, nutrition: { v: 1, from: '2026-12-12', to: '2026-12-18', followed: 3, partly: 2, not_followed: 1, not_logged: 1 } },
            { ...row, id: '88888888-0000-4000-8000-000000000002', week_start: '2026-12-12', nutrition: { v: 2 } },
          ],
        },
        path: `/g/${GYM}/members/${uid(2)}/checkins`,
        lang,
      });
      await expect(page.getByTestId('checkin')).toHaveCount(2);
      const block = page.getByTestId('checkin-nutrition');
      await expect(block).toHaveCount(1);
      await expect(block).toContainText(t('coach.ci.nutrition'));
      for (const key of ['nutrition.followed', 'nutrition.partly', 'nutrition.notFollowed', 'nutrition.notLogged'] as const) await expect(block).toContainText(t(key));
      expect(await axe(page)).toEqual([]);
      expect(await noSideScroll(page)).toBe(true);
    });
  });
}

test('meal templates are not there for a normal gym', async ({ page }) => {
  await open(page, { ...options(), gyms: [{ ...GYM_A, role: 'owner' }], path: templatesPath, lang: 'en' });
  await expect(page.getByText(msg('en', 'state.notFoundTitle'))).toBeVisible();
  await expect(page.locator(`a[href="${templatesPath}"]`)).toHaveCount(0);
});
