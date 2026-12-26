import AxeBuilder from '@axe-core/playwright';
import type { Page } from '@playwright/test';
import { M, expect, samplePlan, test, type FakePlan, type FakeProgress, type FakeTemplate, GYM_A } from './fixtures/supabase';
import { msg, type Lang } from './fixtures/helpers';
import { memberPath, open } from './fixtures/members';
import { ahmedProgress } from './fixtures/progress';

// Cardio on the coach's web (docs/designs/cardio_logging.md, "Coach's web").

const planPath = (id: string) => `${memberPath(id)}/plan`;
const at = (version: number, body: unknown = samplePlan(), over: Partial<FakePlan> = {}): FakePlan => ({ body, version, updated_by: M.captain, updated_at: '2026-11-09T10:00:00Z', ...over });
const run = { id: 'ex-run', name: { ar: 'جري', en: 'Run' }, sets: 1, reps: 1, rest: 60, step: 2.5, superset: false, unit: 'cardio', secs: 1800, meters: 5000 };
const withRun = (over: Record<string, unknown> = {}) => {
  const body = samplePlan();
  (body.days[0] as { exercises: unknown[] }).exercises.unshift({ ...run, ...over });
  return body;
};

type Saved = Record<string, unknown> & { id: string; name: { en: string } };
const savedDay = (mock: { rpcs: { name: string; body: Record<string, unknown> }[] }) =>
  (mock.rpcs.filter((r) => r.name === 'save_plan').at(-1)?.body.p_body as { days: { exercises: Saved[] }[] }).days[0]?.exercises ?? [];

async function accessible(page: Page) {
  const found = await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa']).analyze();
  expect(found.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`)).toEqual([]);
}
/** No sideways scroll on a small phone. */
async function fits320(page: Page) {
  await page.setViewportSize({ width: 320, height: 700 });
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(320);
}
const commit = async (page: Page, lang: Lang, key: 'cardio.timeFor' | 'cardio.distanceFor', name: string, value: string) => {
  const field = page.getByLabel(msg(lang, key, { name }), { exact: true });
  await field.fill(value);
  await field.press('Enter');
};

for (const lang of ['en', 'ar'] as const) {
  test(`add Treadmill and an own cardio exercise, set 5 km in 30:00, save (${lang})`, async ({ page }) => {
    const mock = await open(page, { lang, path: planPath(M.ahmed), plans: { [M.ahmed]: at(3) } });
    const dialog = page.getByRole('dialog');
    const treadmill = lang === 'ar' ? 'مشاية' : 'Treadmill';

    await page.getByRole('button', { name: msg(lang, 'plan.addExercise') }).click();
    await dialog.getByLabel(msg(lang, 'pick.search')).fill('treadmill');
    await dialog.getByRole('button', { name: msg(lang, 'pick.addName', { name: treadmill }) }).click();
    await expect(page.getByLabel(msg(lang, 'cardio.timeFor', { name: treadmill }))).toHaveValue('20:00');

    await page.getByRole('button', { name: msg(lang, 'plan.addExercise') }).click();
    await dialog.getByRole('button', { name: msg(lang, 'pick.own') }).click();
    await dialog.getByLabel(msg(lang, 'name.en')).fill('Sled push');
    await dialog.getByLabel(msg(lang, 'name.ar')).fill('زقة');
    await dialog.getByRole('radio', { name: msg(lang, 'pick.kindCardio') }).check();
    await expect(dialog.getByText(msg(lang, 'pick.kindHint'))).toBeVisible();
    await accessible(page);
    await dialog.getByRole('button', { name: msg(lang, 'pick.addOwn') }).click();

    await commit(page, lang, 'cardio.distanceFor', treadmill, '5');
    await commit(page, lang, 'cardio.timeFor', treadmill, '30:00');
    await expect(page.getByText(msg(lang, 'cardio.newApp'))).toHaveCount(1); // once per day, not per exercise
    await accessible(page);

    await page.getByRole('button', { name: msg(lang, 'plan.save') }).click();
    await expect(page.getByText(msg(lang, 'plan.saved', { name: 'Ahmed Hassan' }))).toBeVisible();
    const sent = savedDay(mock);
    const added = sent.find((e) => e.id === 'treadmill');
    expect(added).toMatchObject({ unit: 'cardio', sets: 1, reps: 1, rest: 60, secs: 1800, meters: 5000 });
    const own = sent.find((e) => e.name.en === 'Sled push');
    expect(own).toMatchObject({ unit: 'cardio', sets: 1, reps: 1, rest: 60, secs: 1200 });
    for (const e of [added, own]) {
      expect(e).not.toHaveProperty('top');
      expect(e).not.toHaveProperty('target_weight');
    }
    await fits320(page);
  });

  test(`metres, and input that can't be read (${lang})`, async ({ page }) => {
    const mock = await open(page, { lang, path: planPath(M.ahmed), plans: { [M.ahmed]: at(3, withRun()) } });
    const name = lang === 'ar' ? 'جري' : 'Run';
    const unit = page.getByLabel(msg(lang, 'cardio.unitFor', { name }));
    const distance = page.getByLabel(msg(lang, 'cardio.distanceFor', { name }), { exact: true });
    await unit.selectOption('m');
    await expect(distance).toHaveValue('5000');
    await commit(page, lang, 'cardio.distanceFor', name, '1,000');
    await expect(page.getByRole('alert').filter({ hasText: msg(lang, 'cardio.metersFormat') })).toBeVisible();
    await expect(distance).toHaveValue('1,000');
    await expect(distance).toHaveAttribute('aria-invalid', 'true');
    await expect(page.getByRole('button', { name: msg(lang, 'plan.save') })).toBeDisabled();
    await expect(page.getByText(msg(lang, 'cardio.fixToSave', { day: lang === 'ar' ? 'صدر وضهر' : 'Chest & Back' }))).toBeVisible();
    await accessible(page);
    await fits320(page);
    await commit(page, lang, 'cardio.distanceFor', name, '2000');
    await page.getByRole('button', { name: msg(lang, 'plan.save') }).click();
    await expect(page.getByText(msg(lang, 'plan.saved', { name: 'Ahmed Hassan' }))).toBeVisible();
    expect(savedDay(mock)[0]).toEqual({ ...run, meters: 2000, dist: 'm' });
  });

  test(`member progress with cardio (${lang})`, async ({ page }) => {
    const progress: FakeProgress = ahmedProgress();
    await open(page, { lang, path: memberPath(M.ahmed), progress: { [M.ahmed]: progress }, plans: { [M.ahmed]: at(3) } });
    const panel = page.getByRole('region', { name: msg(lang, 'prog.title', { gym: GYM_A.name }) });
    await expect(panel.getByRole('heading', { name: msg(lang, 'prog.cardioTitle') })).toBeVisible();
    await expect(panel.getByText(msg(lang, 'prog.recordsTitle'), { exact: true })).toBeVisible();
    const row = panel.getByRole('table', { name: msg(lang, 'prog.cardioSumTitle') }).getByRole('row').nth(1);
    await expect(row).toContainText('29:40');
    await expect(row).toContainText(msg(lang, 'cardio.pace', { n: '5:56' }));
    await expect(panel.getByRole('img', { name: new RegExp(msg(lang, 'prog.cardioChartKm', { exercise: '', first: 5, last: 5 }).replace(/^.*?: /, '').split('.')[0] ?? '') })).toBeVisible();
    await panel.getByText(msg(lang, 'prog.showTable')).last().click();
    await accessible(page);
    await fits320(page);
  });
}

test('a template’s cardio target: see the difference, Reset, apply to everyone', async ({ page }) => {
  const TPL = 'f0000000-0000-4000-8000-00000000000a';
  const template: FakeTemplate = { id: TPL, gym_id: GYM_A.id, name: { ar: 'جري', en: 'Running' }, body: withRun(), version: 1, updated_at: '2026-11-09T10:00:00Z' };
  const linked = (version: number) => at(version, withRun(), { template_id: TPL, template_version: 1 });
  const mock = await open(page, { path: planPath(M.ahmed), templates: [template], plans: { [M.ahmed]: linked(2), [M.mona]: linked(4) } });
  const time = page.getByLabel(msg('en', 'cardio.timeFor', { name: 'Run' }));
  await commit(page, 'en', 'cardio.timeFor', 'Run', '25:00');
  await expect(page.getByText(msg('en', 'tpl.templateValue', { value: '1 × 5 km in under 30 min · 60 s' }))).toBeVisible();
  await page.getByRole('button', { name: msg('en', 'tpl.resetName', { name: 'Run' }) }).click();
  await expect(time).toHaveValue('30:00');
  await expect(page.getByRole('button', { name: msg('en', 'plan.save') })).toBeDisabled();

  await commit(page, 'en', 'cardio.timeFor', 'Run', '25:00');
  await page.getByRole('button', { name: msg('en', 'plan.save') }).click();
  await expect(page.getByText(msg('en', 'plan.saved', { name: 'Ahmed Hassan' }))).toBeVisible();
  await page.getByRole('button', { name: msg('en', 'tpl.applyAll') }).click();
  const dialog = page.getByRole('dialog');
  await dialog.getByRole('button', { name: msg('en', 'tpl.applyGo', { count: 1 }) }).click();
  await expect(dialog.getByText(msg('en', 'tpl.applyDone', { ok: 1, total: 1 }))).toBeVisible();
  const first = (body: unknown) => (body as { days: { exercises: Saved[] }[] }).days[0]?.exercises[0];
  expect(first(mock.plans[M.mona]?.body)).toEqual({ ...run, secs: 1500 });
  expect(first(mock.templates[0]?.body)).toEqual({ ...run, secs: 1500 });
});
