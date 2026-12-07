import AxeBuilder from '@axe-core/playwright';
import type { Page } from '@playwright/test';
import { GYM_A, M, expect, samplePlan, test, type FakeGymExercise, type FakeGymSection, type FakePlan } from './fixtures/supabase';
import { msg } from './fixtures/helpers';
import { memberPath, open } from './fixtures/members';

const en = (key: Parameters<typeof msg>[1], values?: Record<string, string | number>) => msg('en', key, values);
const TAGS = ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'];
const LIST = `/g/${GYM_A.id}/exercises`;
const MANAGE = `${LIST}/sections`;
const rows = (page: Page) => page.locator('.ex-row');
const PAYLOAD = '<img src=x onerror=alert(1)>';

const SEC_ID = '00000000-0000-4000-8000-0000000000a1';
const SUB_ID = '00000000-0000-4000-8000-0000000000a2';
const sec = (id: string, parent: string | null, nameEn: string, position = 1, nameAr = nameEn): FakeGymSection => ({ id, gym_id: GYM_A.id, parent_id: parent, name_ar: nameAr, name_en: nameEn, position });
const gx = (id: string, section: string, nameEn: string): FakeGymExercise => ({ id, gym_id: GYM_A.id, section_id: section, name_ar: nameEn, name_en: nameEn, sets: 3, reps: 10, rest_seconds: 60, step: 2.5, unit: 'kg', position: 1, archived_at: null });
const at = (version: number, body: unknown = samplePlan()): FakePlan => ({ body, version, updated_by: M.captain, updated_at: '2026-11-09T10:00:00Z' });

async function addName(page: Page, ar: string, name: string) {
  const dialog = page.getByRole('dialog');
  await dialog.getByLabel(en('name.ar')).fill(ar);
  await dialog.getByLabel(en('name.en')).fill(name);
  await dialog.getByRole('button', { name: en('name.save') }).click();
}

test.describe('gym sections: the main flow', () => {
  test('add a section and a sub-section, add an exercise in it, see it in the list and the plan picker, move a library exercise there, hide another', async ({ page }) => {
    const mock = await open(page, { path: LIST, plans: { [M.ahmed]: at(3) } });
    await rows(page).first().waitFor();
    await page.getByRole('link', { name: en('gs.manage') }).click();
    await expect(page.getByRole('heading', { level: 1, name: en('gs.title') })).toBeVisible();
    await expect(page.getByRole('heading', { name: en('gs.emptyTitle') })).toBeVisible();

    await page.getByRole('button', { name: en('gs.add'), exact: true }).click();
    await addName(page, 'يوم الصدر', 'Chest day');
    const list = page.getByRole('list', { name: en('gs.list') });
    await expect(list.getByText('Chest day')).toBeVisible();
    expect(mock.gx.sections).toHaveLength(1);

    await page.getByRole('button', { name: en('gs.addSubTo', { name: 'Chest day' }) }).click();
    await addName(page, 'علوي', 'Upper');
    await expect(list.getByText('Upper')).toBeVisible();
    const sub = mock.gx.sections.find((s) => s.name_en === 'Upper');
    expect(sub?.parent_id).toBe(mock.gx.sections[0]?.id);

    // A new exercise in the sub-section.
    await page.goto(LIST);
    await page.getByRole('button', { name: en('gs.newExercise') }).click();
    const dialog = page.getByRole('dialog');
    await dialog.getByLabel(en('name.ar')).fill('ضغط خاص');
    await dialog.getByLabel(en('name.en')).fill('House Press');
    await dialog.getByLabel(en('gs.field.section')).selectOption(sub?.id ?? '');
    await dialog.getByLabel(en('gs.field.reps')).fill('12');
    await dialog.getByRole('button', { name: en('gs.create') }).click();
    await expect(dialog).toHaveCount(0);
    expect(mock.gx.exercises).toHaveLength(1);
    expect(mock.gx.exercises[0]).toMatchObject({ name_en: 'House Press', section_id: sub?.id, reps: 12, sets: 3 });
    expect(mock.gx.exercises[0]?.id).toMatch(/^gx_[a-z0-9]{6,20}$/);
    await page.goto(LIST);
    await expect(rows(page).filter({ hasText: 'House Press' })).toHaveCount(1);

    // The plan editor's picker offers it.
    await page.goto(`${memberPath(M.ahmed)}/plan`);
    await page.getByRole('button', { name: en('plan.addExercise') }).click();
    const picker = page.getByRole('dialog');
    await picker.getByLabel(en('pick.search')).fill('house');
    await expect(picker.getByRole('button', { name: en('pick.addName', { name: 'House Press' }) })).toBeVisible();
    await picker.getByRole('button', { name: en('pick.addName', { name: 'House Press' }) }).click();
    await expect(page.getByRole('row').filter({ hasText: 'House Press' })).toBeVisible();

    // Move a library exercise into the sub-section.
    await page.goto(`${LIST}/flat_db_press`);
    await page.getByLabel(en('gs.card.moveTo')).selectOption(sub?.id ?? '');
    await page.getByRole('button', { name: en('gs.card.move'), exact: true }).click();
    await expect(page.getByText(en('gs.card.in', { where: 'Chest day › Upper' }))).toBeVisible();
    expect(mock.gx.placements).toEqual([{ gym_id: GYM_A.id, exercise_id: 'flat_db_press', section_id: sub?.id, hidden: false }]);
    await page.goto(LIST);
    await expect(rows(page).filter({ hasText: 'Flat Dumbbell Press' })).toHaveCount(1);

    // Hide another; it leaves the list and is shown again from the Hidden section.
    await page.goto(`${LIST}/leg_press`);
    await page.getByRole('button', { name: en('gs.card.hide') }).click();
    await expect(page.getByText(en('gs.card.hiddenNow'))).toBeVisible();
    expect(mock.gx.placements.find((p) => p.exercise_id === 'leg_press')).toMatchObject({ hidden: true, section_id: null });
    await page.goto(LIST);
    await expect(page.getByRole('heading', { name: en('gs.hidden') })).toBeVisible();
  });

  test('delete: an empty section goes, one with an exercise is refused', async ({ page }) => {
    const mock = await open(page, { path: MANAGE, gymSections: { sections: [sec(SEC_ID, null, 'Full', 1), sec(SUB_ID, null, 'Empty', 2)], exercises: [gx('gx_abc123', SEC_ID, 'Held')] } });
    await page.getByRole('button', { name: en('gs.deleteName', { name: 'Full' }) }).click();
    await page.getByRole('dialog').getByRole('button', { name: en('gs.delete') }).click();
    await expect(page.getByText(en('gs.notEmpty'))).toBeVisible();
    expect(mock.gx.sections).toHaveLength(2);
    await page.getByRole('button', { name: en('gs.deleteName', { name: 'Empty' }) }).click();
    await page.getByRole('dialog').getByRole('button', { name: en('gs.delete') }).click();
    await expect(page.getByRole('list', { name: en('gs.list') }).getByText('Empty')).toHaveCount(0);
    expect(mock.gx.sections.map((s) => s.name_en)).toEqual(['Full']);
  });

  test('a gym exercise page edits and archives it', async ({ page }) => {
    const mock = await open(page, { path: `${LIST}/gx_abc123`, gymSections: { sections: [sec(SEC_ID, null, 'Mine')], exercises: [gx('gx_abc123', SEC_ID, 'Held')] } });
    await expect(page.getByRole('heading', { level: 1, name: 'Held' })).toBeVisible();
    await page.getByRole('button', { name: en('gs.card.archive') }).click();
    await page.getByRole('dialog').getByRole('button', { name: en('gs.card.archive') }).click();
    await expect(page.getByText(en('gs.card.archived'))).toBeVisible();
    expect(mock.gx.exercises[0]?.archived_at).not.toBeNull();
  });

  test('a gym exercise is deleted for good, archived or not', async ({ page }) => {
    const mock = await open(page, { path: `${LIST}/gx_abc123`, gymSections: { sections: [sec(SEC_ID, null, 'Mine')], exercises: [gx('gx_abc123', SEC_ID, 'Held'), { ...gx('gx_old123', SEC_ID, 'Old'), archived_at: '2026-12-01T00:00:00Z' }] } });
    await expect(page.getByRole('heading', { level: 1, name: 'Held' })).toBeVisible();
    await page.getByRole('button', { name: en('gs.card.delete') }).click();
    await expect(page.getByRole('dialog')).toContainText(en('gs.card.deleteBody'));
    await page.getByRole('dialog').getByRole('button', { name: en('gs.card.delete') }).click();
    await expect(page).toHaveURL(LIST);
    expect(mock.gx.exercises.map((e) => e.id)).toEqual(['gx_old123']);
    await page.goto(`${LIST}/gx_old123`);
    await expect(page.getByText(en('gs.card.archived'))).toBeVisible();
    await page.getByRole('button', { name: en('gs.card.delete') }).click();
    await page.getByRole('dialog').getByRole('button', { name: en('gs.card.delete') }).click();
    await expect(page).toHaveURL(LIST);
    expect(mock.gx.exercises).toHaveLength(0);
  });

  test('a section holding only archived exercises can be deleted', async ({ page }) => {
    const mock = await open(page, { path: MANAGE, gymSections: { sections: [sec(SEC_ID, null, 'Old stuff', 1)], exercises: [{ ...gx('gx_old123', SEC_ID, 'Old'), archived_at: '2026-12-01T00:00:00Z' }] } });
    await page.getByRole('button', { name: en('gs.deleteName', { name: 'Old stuff' }) }).click();
    await page.getByRole('dialog').getByRole('button', { name: en('gs.delete') }).click();
    await expect(page.getByRole('list', { name: en('gs.list') }).getByText('Old stuff')).toHaveCount(0);
    expect(mock.gx.sections).toHaveLength(0);
    expect(mock.gx.exercises).toHaveLength(0);
  });
});

test.describe('gym sections: security', () => {
  test('hostile names render as text, everywhere', async ({ page }) => {
    const dialogs: string[] = [];
    page.on('dialog', (d) => {
      dialogs.push(d.message());
      void d.dismiss();
    });
    await open(page, { path: MANAGE, gymSections: { sections: [sec(SEC_ID, null, PAYLOAD)], exercises: [gx('gx_abc123', SEC_ID, PAYLOAD)] } });
    await expect(page.getByRole('list', { name: en('gs.list') }).getByText(PAYLOAD)).toBeVisible();
    await page.goto(LIST);
    await expect(rows(page).filter({ hasText: PAYLOAD })).toHaveCount(1);
    await page.goto(`${LIST}/gx_abc123`);
    await expect(page.getByRole('heading', { level: 1, name: PAYLOAD })).toBeVisible();
    expect(await page.locator('main img[src="x"]').count()).toBe(0);
    expect(dialogs).toEqual([]);
  });

  for (const id of ['gx_', 'gx_ABC123', 'gx_abc', 'gx_abc123abc123abc123abc', 'gx_abc-123', 'gx_%3Cscript%3E', 'GX_abc123']) {
    test(`exercise id "${id}" is not found and never reaches the server`, async ({ page }) => {
      const mock = await open(page, { path: `${LIST}/${id}` });
      await expect(page.getByRole('heading', { name: en('state.notFoundTitle') })).toBeVisible();
      expect(mock.requests.some((r) => r.path.includes('gym_exercise') && r.search.includes(id))).toBe(false);
    });
  }

  test('an unknown but well-formed gx id is not found', async ({ page }) => {
    await open(page, { path: `${LIST}/gx_nothere1`, gymSections: { sections: [sec(SEC_ID, null, 'Mine')] } });
    await expect(page.getByRole('heading', { name: en('state.notFoundTitle') })).toBeVisible();
  });

  test('a captain without templates_exercises cannot reach the manage page', async ({ page }) => {
    const mock = await open(page, { path: MANAGE, gyms: [{ ...GYM_A, role: 'captain', permissions: ['members_view'] }] });
    await expect(page.getByRole('heading', { name: en('state.notFoundTitle') })).toBeVisible();
    expect(mock.requests.some((r) => r.path.includes('gym_exercise_sections'))).toBe(false);
  });

  test('the server failing on a write shows a message and changes nothing', async ({ page }) => {
    const mock = await open(page, { path: MANAGE });
    await expect(page.getByRole('heading', { name: en('gs.emptyTitle') })).toBeVisible();
    mock.set({ gymSectionsFail: true });
    await page.getByRole('button', { name: en('gs.add'), exact: true }).click();
    await addName(page, 'س', 'Late');
    await expect(page.getByText(en('gs.errServer')).first()).toBeVisible();
    expect(mock.gx.sections).toHaveLength(0);
  });
});

test.describe('gym sections: accessibility', () => {
  const run = async (page: Page, label: string) => {
    const results = await new AxeBuilder({ page }).withTags(TAGS).analyze();
    expect(results.violations, label).toEqual([]);
  };
  for (const [lang, theme] of [['en', 'light'], ['ar', 'dark']] as const) {
    test(`manage page, its dialogs and the new-exercise dialog (${lang}, ${theme})`, async ({ page }) => {
      await open(page, { path: MANAGE, lang, theme, gymSections: { sections: [sec(SEC_ID, null, 'Chest', 1, 'صدر'), sec(SUB_ID, SEC_ID, 'Upper', 1, 'علوي')], exercises: [gx('gx_abc123', SUB_ID, 'Held')] } });
      await expect(page.getByRole('list', { name: msg(lang, 'gs.list') })).toBeVisible();
      await run(page, 'manage');
      await page.getByRole('button', { name: msg(lang, 'gs.add'), exact: true }).click();
      await expect(page.getByRole('dialog')).toBeVisible();
      await run(page, 'add dialog');
      await page.keyboard.press('Escape');
      await page.getByRole('button', { name: msg(lang, 'gs.add'), exact: true }).click();
      await page.getByRole('dialog').getByRole('button', { name: msg(lang, 'name.save') }).click();
      await run(page, 'add dialog with an error');
      await page.keyboard.press('Escape');
      await page.goto(LIST);
      await rows(page).first().waitFor();
      await page.getByRole('button', { name: msg(lang, 'gs.newExercise') }).click();
      await expect(page.getByRole('dialog')).toBeVisible();
      await run(page, 'new exercise dialog');
      await page.goto(`${LIST}/gx_abc123`);
      await expect(page.getByRole('heading', { level: 1, name: 'Held' })).toBeVisible();
      await run(page, 'gym exercise page');
      await page.goto(`${LIST}/flat_db_press`);
      await expect(page.getByLabel(msg(lang, 'gs.card.moveTo'))).toBeVisible();
      await run(page, 'library exercise with the section card');
    });
  }
});
