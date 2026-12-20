import AxeBuilder from '@axe-core/playwright';
import type { Page } from '@playwright/test';
import { ahmedBody, BODY_ENTRY_GYM, BODY_ENTRY_SELF } from './fixtures/body';
import { msg, type Lang } from './fixtures/helpers';
import { memberPath, open } from './fixtures/members';
import { GYM_A, M, expect, test } from './fixtures/supabase';

const en = (key: Parameters<typeof msg>[1], values?: Record<string, string | number>) => msg('en', key, values);
const ar = (key: Parameters<typeof msg>[1], values?: Record<string, string | number>) => msg('ar', key, values);
const TAGS = ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'];

const section = (page: Page) => page.locator('section[aria-labelledby="s-body"]');
const dialog = (page: Page) => page.getByRole('dialog');
const captainOf = (...permissions: string[]) => [{ ...GYM_A, role: 'captain' as const, permissions }];

test.describe('member page: Body section', () => {
  test('shows the measurements: chart summary, latest value, and the table with who measured', async ({ page }) => {
    await open(page, { path: memberPath(M.ahmed), body: { [M.ahmed]: ahmedBody() } });
    const body = section(page);
    await expect(body.getByRole('heading', { level: 2, name: en('body.title') })).toBeVisible();
    await expect(body.getByRole('img', { name: en('body.chartLabel', { metric: 'Weight', range: '3 months', first: '86.4 kg', last: '81 kg' }) })).toBeVisible();
    await expect(body.getByRole('button', { name: 'Weight', exact: true })).toHaveAttribute('aria-pressed', 'true');
    await expect(body.getByRole('button', { name: 'Waist', exact: true })).toBeVisible();
    const rows = body.getByRole('row');
    await expect(rows.filter({ hasText: en('body.src.gymInBody') })).toContainText('InBody at the desk');
    await expect(rows.filter({ hasText: 'After a trip' })).toContainText(en('body.src.member'));
    // Only the gym's entry can be changed.
    await expect(body.getByRole('button', { name: /^Edit the measurement of/ })).toHaveCount(1);
    await expect(body.getByRole('button', { name: /^Delete the measurement of/ })).toHaveCount(1);
    await body.getByRole('button', { name: 'Waist', exact: true }).click();
    await expect(body.getByRole('img', { name: 'Waist, 3 months: 94 cm' })).toBeVisible();
    await body.getByRole('button', { name: en('body.range.1m'), exact: true }).click();
    await expect(body.getByText(en('body.chartNone', { metric: 'Waist', range: '1 month' }))).toBeVisible();
    await expect(body.getByRole('img', { name: /^Waist/ })).toHaveCount(0);
  });

  test('owner adds a measurement and sees it in the table', async ({ page }) => {
    const mock = await open(page, { path: memberPath(M.ahmed), body: { [M.ahmed]: ahmedBody() } });
    const body = section(page);
    await body.getByRole('button', { name: en('body.add') }).click();
    const form = dialog(page);
    await expect(form.getByRole('heading', { name: en('body.form.addTitle') })).toBeVisible();
    await expect(form.getByLabel('Weight (kg)')).toBeFocused();
    await form.getByLabel('Weight (kg)').fill('80,4');
    await form.locator('summary', { hasText: en('body.form.more') }).click();
    await form.getByLabel('Waist (cm)').fill('٩١٫٥');
    await form.getByLabel(en('body.form.note')).fill('Morning, fasted');
    await form.getByRole('button', { name: en('body.form.save') }).click();

    await expect(page.getByRole('status').filter({ hasText: en('body.saved') })).toBeVisible();
    await expect(dialog(page)).toHaveCount(0);
    await expect(body.getByRole('row').filter({ hasText: 'Morning, fasted' })).toContainText('80.4 kg');
    await expect(body.getByRole('row').filter({ hasText: 'Morning, fasted' })).toContainText(en('body.src.gym'));
    expect(mock.bodySaves).toHaveLength(1);
    const sent = mock.bodySaves[0] as Record<string, unknown>;
    expect(sent).toMatchObject({ weight_kg: 80.4, waist_cm: 91.5, kind: 'manual', note: 'Morning, fasted' });
    expect(Object.keys(sent).sort()).toEqual(['id', 'kind', 'measured_at', 'note', 'waist_cm', 'weight_kg']);
    expect(sent.id).toMatch(/^[0-9a-f-]{36}$/);
  });

  test('InBody numbers make it an InBody measurement', async ({ page }) => {
    const mock = await open(page, { path: memberPath(M.ahmed), body: { [M.ahmed]: ahmedBody() } });
    await section(page).getByRole('button', { name: en('body.add') }).click();
    const form = dialog(page);
    await form.getByLabel('Weight (kg)').fill('80');
    await form.locator('summary', { hasText: en('body.form.inbody') }).click();
    await form.getByLabel('BMR (kcal)').fill('1800');
    await form.getByRole('button', { name: en('body.form.save') }).click();
    await expect(page.getByRole('status').filter({ hasText: en('body.saved') })).toBeVisible();
    expect(mock.bodySaves[0]).toMatchObject({ kind: 'inbody', bmr_kcal: 1800 });
  });

  test('bad numbers are marked in the form and nothing is sent', async ({ page }) => {
    const mock = await open(page, { path: memberPath(M.ahmed), body: { [M.ahmed]: ahmedBody() } });
    await section(page).getByRole('button', { name: en('body.add') }).click();
    const form = dialog(page);
    await form.getByRole('button', { name: en('body.form.save') }).click();
    await expect(form.getByText(en('body.err.needOne'))).toBeVisible();
    for (const [value, message] of [['abc', en('body.err.format')], ['-5', en('body.err.format')], ['1e9', en('body.err.format')], ['<script>alert(1)</script>', en('body.err.format')], ['9999', en('body.err.range', { min: 20, max: 400 })], ['80.1234', en('body.err.decimals', { n: 3 })]] as const) {
      await form.getByLabel('Weight (kg)').fill(value);
      await form.getByRole('button', { name: en('body.form.save') }).click();
      await expect(form.getByText(message)).toBeVisible();
      await expect(form.getByLabel('Weight (kg)')).toHaveAttribute('aria-invalid', 'true');
    }
    await form.getByLabel('Weight (kg)').fill('80');
    await form.getByLabel(en('body.form.note')).fill('x'.repeat(10_000));
    await form.getByRole('button', { name: en('body.form.save') }).click();
    await expect(form.getByText(en('body.err.note', { max: 200 }))).toBeVisible();
    expect(mock.bodySaves).toHaveLength(0);
  });

  test('changes and deletes the gym entry, never the member entry', async ({ page }) => {
    const mock = await open(page, { path: memberPath(M.ahmed), body: { [M.ahmed]: ahmedBody() } });
    const body = section(page);
    await body.getByRole('button', { name: /^Edit the measurement of/ }).click();
    const form = dialog(page);
    await expect(form.getByLabel('Weight (kg)')).toHaveValue('81');
    await expect(form.getByLabel('BMR (kcal)')).toHaveValue('1790');
    await form.getByLabel('Weight (kg)').fill('80.6');
    await form.getByRole('button', { name: en('body.form.save') }).click();
    await expect(body.getByRole('row').filter({ hasText: 'InBody at the desk' })).toContainText('80.6 kg');
    expect(mock.bodySaves[0]).toMatchObject({ id: BODY_ENTRY_GYM, weight_kg: 80.6, kind: 'inbody' });

    await body.getByRole('button', { name: /^Delete the measurement of/ }).click();
    await expect(dialog(page).getByRole('heading', { name: en('body.deleteTitle') })).toBeVisible();
    await dialog(page).getByRole('button', { name: en('body.deleteConfirm') }).click();
    await expect(page.getByRole('status').filter({ hasText: en('body.deleted') })).toBeVisible();
    await expect(body.getByRole('row').filter({ hasText: 'InBody at the desk' })).toHaveCount(0);
    expect(mock.bodySaves.at(-1)).toEqual({ id: BODY_ENTRY_GYM, deleted: true });
    expect(mock.body[M.ahmed]?.entries.some((e) => e.id === BODY_ENTRY_SELF)).toBe(true);
    await expect(body.getByRole('button', { name: /^Edit the measurement of/ })).toHaveCount(0);
  });

  test('a member who has not shared: the explanation and nothing else', async ({ page }) => {
    const mock = await open(page, { path: memberPath(M.mona), body: { [M.mona]: { shared: false } } });
    const body = section(page);
    await expect(body.getByText(en('body.notShared', { name: 'Mona Ali', gym: 'Power Gym' }))).toBeVisible();
    await expect(body.getByRole('button')).toHaveCount(0);
    await expect(body.getByRole('table')).toHaveCount(0);
    expect(mock.rpcs.filter((r) => r.name === 'save_body_entry_for')).toHaveLength(0);
  });

  test('a captain without the switch sees no Body section and nothing is asked; with it, the section', async ({ page }) => {
    const without = await open(page, { path: memberPath(M.ahmed), gyms: captainOf('templates_exercises', 'members_view', 'members_plans', 'members_manage'), body: { [M.ahmed]: ahmedBody() } });
    await expect(page.getByRole('heading', { level: 1, name: 'Ahmed Hassan' })).toBeVisible();
    await expect(section(page)).toHaveCount(0);
    expect(without.rpcs.filter((r) => r.name === 'get_body_entries_for')).toHaveLength(0);

    await open(page, { path: memberPath(M.ahmed), gyms: captainOf('members_view', 'members_body'), body: { [M.ahmed]: ahmedBody() } });
    await expect(section(page).getByRole('img', { name: /^Weight, 3 months/ })).toBeVisible();
  });

  test('photos are fetched only after "Show photos", as images only', async ({ page }) => {
    const mock = await open(page, { path: memberPath(M.ahmed), body: { [M.ahmed]: ahmedBody({ photos: true }) } });
    const body = section(page);
    await expect(body.getByRole('button', { name: en('body.photos.show') })).toBeVisible();
    expect(mock.storage.filter((s) => s.includes('body-photos'))).toHaveLength(0);
    await body.getByRole('button', { name: en('body.photos.show') }).click();
    await expect(body.getByRole('img', { name: /^Front photo, / })).toBeVisible();
    await expect(body.getByRole('img', { name: /^Side photo, / })).toBeVisible();
    expect(mock.storage.filter((s) => s.startsWith('sign/body-photos/'))).toHaveLength(2);
    await expect.poll(() => mock.storage.filter((s) => s.startsWith('photo/'))).toHaveLength(2);
    // Never a link or a download.
    await expect(body.locator('a[href*="body-photos"], [download]')).toHaveCount(0);
    expect(page.url()).not.toContain('token');
    await body.getByRole('button', { name: en('body.photos.hide') }).click();
    await expect(body.locator('img')).toHaveCount(0);
  });

  test('reads in Arabic, right to left, with the time axis mirrored', async ({ page }) => {
    await open(page, { path: memberPath(M.ahmed), lang: 'ar', body: { [M.ahmed]: ahmedBody() } });
    const body = section(page);
    await expect(body.getByRole('heading', { level: 2, name: ar('body.title') })).toBeVisible();
    await expect(body.getByRole('img', { name: ar('body.chartLabel', { metric: 'الوزن', range: ar('body.rangeName.3m'), first: '86.4 كجم', last: '81 كجم' }) })).toBeVisible();
    const dots = body.locator('svg circle.dot');
    const xs = await dots.evaluateAll((els) => els.map((el) => Number(el.getAttribute('cx'))));
    expect(xs.length).toBeGreaterThan(2);
    expect(xs).toEqual([...xs].sort((a, b) => b - a));
    await body.getByRole('button', { name: ar('body.add') }).click();
    await expect(dialog(page).getByRole('heading', { name: ar('body.form.addTitle') })).toBeVisible();
    await expect(dialog(page).locator('summary', { hasText: ar('body.form.more') })).toBeVisible();
  });
});

test.describe('staff access: the Body switch', () => {
  test('the owner turns it on for a captain, and the server gets the sixth permission', async ({ page }) => {
    const mock = await open(page, { path: memberPath(M.captain) });
    const box = page.getByRole('checkbox', { name: new RegExp(en('staff.permBody')) });
    await expect(box).not.toBeChecked();
    await expect(page.getByText(en('staff.permBodyHint'))).toBeVisible();
    await box.check();
    await page.getByRole('button', { name: en('staff.save') }).click();
    await expect.poll(() => mock.rpcs.filter((r) => r.name === 'set_staff_access').length).toBe(1);
    expect(mock.rpcs.find((r) => r.name === 'set_staff_access')?.body.p_permissions).toEqual(['templates_exercises', 'members_view', 'members_plans', 'members_manage', 'members_body']);
  });
});

for (const lang of ['en', 'ar'] as const satisfies readonly Lang[]) {
  for (const theme of ['light', 'dark'] as const) {
    test(`axe: member page with the Body section, and its form (${lang} ${theme})`, async ({ page }) => {
      await open(page, { path: memberPath(M.ahmed), lang, theme, body: { [M.ahmed]: ahmedBody({ photos: true }) } });
      await expect(section(page).getByRole('img', { name: /./ }).first()).toBeVisible();
      await section(page).getByRole('button', { name: msg(lang, 'body.photos.show') }).click();
      await expect(section(page).locator('img').first()).toBeVisible();
      let results = await new AxeBuilder({ page }).withTags(TAGS).analyze();
      expect(results.violations, JSON.stringify(results.violations.map((v) => ({ id: v.id, nodes: v.nodes.map((n) => n.target) })))).toEqual([]);
      await section(page).getByRole('button', { name: msg(lang, 'body.add') }).click();
      await expect(dialog(page)).toBeVisible();
      await dialog(page).locator('summary').first().click();
      results = await new AxeBuilder({ page }).withTags(TAGS).analyze();
      expect(results.violations, JSON.stringify(results.violations.map((v) => ({ id: v.id, nodes: v.nodes.map((n) => n.target) })))).toEqual([]);
    });
  }
}
