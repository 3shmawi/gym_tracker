import AxeBuilder from '@axe-core/playwright';
import type { Page } from '@playwright/test';
import { GYM_A, M, expect, samplePlan, test, type FakePlan } from './fixtures/supabase';
import { msg } from './fixtures/helpers';
import { memberPath, open } from './fixtures/members';
import { ahmedEffort, ahmedProgress } from './fixtures/progress';

// Target reps left and set effort on the coach's web (docs/designs/set_effort.md).

const planPath = (id: string) => `${memberPath(id)}/plan`;
const at = (version: number, body: unknown = samplePlan()): FakePlan => ({ body, version, updated_by: M.captain, updated_at: '2026-11-09T10:00:00Z' });
const withTarget = () => {
  const body = samplePlan();
  Object.assign((body.days[0] as { exercises: object[] }).exercises[0] ?? {}, { target_rir: 2 });
  return body;
};
const NAMES = { en: 'Flat Dumbbell Press', ar: 'دفع دمبل مستوي' };
const savedFirst = (mock: { rpcs: { name: string; body: Record<string, unknown> }[] }) =>
  (mock.rpcs.filter((r) => r.name === 'save_plan').at(-1)?.body.p_body as { days: { exercises: Record<string, unknown>[] }[] }).days[0]?.exercises[0];

async function accessible(page: Page) {
  const found = await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa']).analyze();
  expect(found.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`)).toEqual([]);
}
/** No sideways scroll on a small phone. */
async function fits320(page: Page) {
  await page.setViewportSize({ width: 320, height: 700 });
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(320);
}

for (const lang of ['en', 'ar'] as const) {
  const name = NAMES[lang];

  test(`set a target of 2 reps left, save, then remove it (${lang})`, async ({ page }) => {
    const mock = await open(page, { lang, path: planPath(M.ahmed), plans: { [M.ahmed]: at(3) } });
    await page.getByRole('button', { name: msg(lang, 'coach.addFor', { name }) }).click();
    const rir = page.getByLabel(msg(lang, 'coach.rirFor', { name }), { exact: true });
    await rir.selectOption('2');
    expect((await rir.boundingBox())?.height).toBeGreaterThanOrEqual(44);
    await accessible(page);
    const save = page.getByRole('button', { name: msg(lang, 'plan.save') });
    await save.click();
    await expect(page.getByText(msg(lang, 'plan.saved', { name: 'Ahmed Hassan' }))).toBeVisible();
    expect(savedFirst(mock)).toMatchObject({ target_rir: 2 });

    await page.reload();
    await expect(rir).toHaveValue('2');
    await rir.selectOption({ label: msg(lang, 'coach.rirNone') });
    await save.click();
    await expect.poll(() => mock.rpcs.filter((r) => r.name === 'save_plan').length).toBe(2);
    expect(savedFirst(mock)).not.toHaveProperty('target_rir');
    await fits320(page);
  });

  test(`a captain who can't edit plans reads the target (${lang})`, async ({ page }) => {
    await open(page, { lang, path: planPath(M.ahmed), gyms: [{ ...GYM_A, role: 'captain', permissions: ['members_view'] }], plans: { [M.ahmed]: at(3, withTarget()) } });
    await expect(page.locator('.coach-row')).toContainText(`${msg(lang, 'coach.rir')}: 2`);
    await expect(page.getByLabel(msg(lang, 'coach.rirFor', { name }), { exact: true })).toHaveCount(0);
    await accessible(page);
    await fits320(page);
  });

  test(`progress with warm-ups and reps left (${lang})`, async ({ page }) => {
    await open(page, { lang, path: memberPath(M.ahmed), progress: { [M.ahmed]: ahmedEffort() }, plans: { [M.ahmed]: at(3) } });
    const panel = page.getByRole('region', { name: msg(lang, 'prog.title', { gym: GYM_A.name }) });
    const recent = panel.getByRole('table', { name: msg(lang, 'prog.recentTitle') });
    await expect(recent).toContainText(lang === 'en' ? '2 warm-up sets, not counted' : 'مجموعتين تسخين، مش محسوبين');
    await expect(recent).toContainText(lang === 'en' ? '1 warm-up set, not counted' : 'مجموعة تسخين واحدة، مش محسوبة');
    await panel.getByText(msg(lang, 'prog.showTable')).nth(1).click();
    const table = panel.getByRole('table', { name: `${msg(lang, 'prog.exTitle')}: ${name}` });
    // A phone hides the header row: each cell carries its label.
    const cells = (key: 'prog.colLeft' | 'prog.colWarmups') => table.locator(`td[data-label="${msg(lang, key)}"]`);
    await expect(cells('prog.colLeft')).toHaveText(['2', '5+', '—']);
    await expect(cells('prog.colWarmups')).toHaveText(['2', '0', '0']);
    await expect(panel.getByText(msg(lang, 'prog.leftNote'))).toBeVisible();
    await accessible(page);
    await fits320(page);
  });

  test(`progress without them shows nothing new (${lang})`, async ({ page }) => {
    await open(page, { lang, path: memberPath(M.ahmed), progress: { [M.ahmed]: ahmedProgress() }, plans: { [M.ahmed]: at(3) } });
    const panel = page.getByRole('region', { name: msg(lang, 'prog.title', { gym: GYM_A.name }) });
    await panel.getByText(msg(lang, 'prog.showTable')).nth(1).click();
    await expect(panel.getByText(msg(lang, 'prog.colWeight'), { exact: true }).first()).toBeAttached();
    await expect(panel.getByText(msg(lang, 'prog.colLeft'))).toHaveCount(0);
    await expect(panel.getByText(msg(lang, 'prog.colWarmups'))).toHaveCount(0);
    await expect(panel.locator('td .note', { hasText: lang === 'en' ? 'warm-up' : 'تسخين' })).toHaveCount(0);
  });
}
