import AxeBuilder from '@axe-core/playwright';
import { GYM_A, M, expect, test, type FakeMember, type Mock } from './fixtures/supabase';
import { msg, type Lang, type Theme } from './fixtures/helpers';
import { MEMBERS_PATH, memberPath, open, rowOf } from './fixtures/members';

const en = (key: Parameters<typeof msg>[1], values?: Record<string, string | number>) => msg('en', key, values);
const CAPTAIN = { ...GYM_A, role: 'captain' as const };
function row(mock: Mock, id: string): FakeMember {
  const found = mock.members.find((m) => m.id === id);
  if (!found) throw new Error(`no member ${id}`);
  return found;
}
const FULL = ['templates_exercises', 'members_view', 'members_plans', 'members_manage'];


test.describe('owner: what this captain can do', () => {
  test('a full captain shows the Full captain preset and all trainees', async ({ page }) => {
    await open(page, { path: memberPath(M.captain) });
    const panel = page.getByTestId('staff-access');
    await expect(panel.getByRole('heading', { name: en('staff.title') })).toBeVisible();
    await expect(panel.getByRole('button', { name: en('staff.presetFull') })).toHaveAttribute('aria-pressed', 'true');
    for (const key of ['staff.permTemplates', 'staff.permView', 'staff.permPlans', 'staff.permManage'] as const) {
      await expect(panel.getByRole('checkbox', { name: new RegExp(en(key)) })).toBeChecked();
    }
    await expect(panel.getByRole('radio', { name: new RegExp(en('staff.scopeAll')) })).toBeChecked();
    await expect(panel.getByRole('button', { name: en('staff.save') })).toBeDisabled();
  });

  test('the preset, the implications and the save go through set_staff_access', async ({ page }) => {
    const mock = await open(page, { path: memberPath(M.captain) });
    const panel = page.getByTestId('staff-access');
    await panel.getByRole('button', { name: en('staff.presetPlans') }).click();
    await expect(panel.getByRole('checkbox', { name: new RegExp(en('staff.permManage')) })).not.toBeChecked();
    // Change plans implies See trainees: it stays on and cannot be turned off.
    const view = panel.getByRole('checkbox', { name: new RegExp(en('staff.permView')) });
    await expect(view).toBeChecked();
    await expect(view).toBeDisabled();
    await panel.getByRole('button', { name: en('staff.save') }).click();
    await expect(panel.getByText(en('staff.saved'))).toBeVisible();
    expect(mock.rpcs.filter((r) => r.name === 'set_staff_access')).toEqual([
      { name: 'set_staff_access', body: { p_membership: M.captain, p_permissions: ['templates_exercises', 'members_view', 'members_plans'], p_all_trainees: true, p_trainees: [] } },
    ]);
    expect(mock.members.find((m) => m.id === M.captain)?.staff_permissions).toEqual(['templates_exercises', 'members_view', 'members_plans']);
  });

  test('Money and reports is its own switch: off by default, saved with the rest, and the Full preset never turns it on', async ({ page }) => {
    const mock = await open(page, { path: memberPath(M.captain) });
    const panel = page.getByTestId('staff-access');
    const money = panel.getByRole('checkbox', { name: new RegExp(en('staff.permReports')) });
    await expect(money).not.toBeChecked();
    await expect(panel.getByText(en('staff.permReportsHint'))).toBeVisible();
    await expect(panel.getByRole('button', { name: en('staff.presetFull') })).toHaveAttribute('aria-pressed', 'true');
    await money.check();
    // The preset still reads as Full: the money switch is not part of it.
    await expect(panel.getByRole('button', { name: en('staff.presetFull') })).toHaveAttribute('aria-pressed', 'true');
    await panel.getByRole('button', { name: en('staff.presetPlans') }).click();
    await expect(money).toBeChecked();
    await panel.getByRole('button', { name: en('staff.save') }).click();
    await expect(panel.getByText(en('staff.saved'))).toBeVisible();
    expect(mock.members.find((m) => m.id === M.captain)?.staff_permissions).toEqual(['templates_exercises', 'members_view', 'members_plans', 'desk_reports']);
  });

  test('turning on Manage trainees turns See trainees on; a custom mix says Custom', async ({ page }) => {
    await open(page, { path: memberPath(M.captain) });
    const panel = page.getByTestId('staff-access');
    await panel.getByRole('checkbox', { name: new RegExp(en('staff.permTemplates')) }).uncheck();
    await expect(panel.getByText(en('staff.presetCustom'), { exact: true })).toBeVisible();
    await panel.getByRole('checkbox', { name: new RegExp(en('staff.permManage')) }).uncheck();
    await panel.getByRole('checkbox', { name: new RegExp(en('staff.permPlans')) }).uncheck();
    await panel.getByRole('checkbox', { name: new RegExp(en('staff.permView')) }).uncheck();
    await panel.getByRole('checkbox', { name: new RegExp(en('staff.permManage')) }).check();
    await expect(panel.getByRole('checkbox', { name: new RegExp(en('staff.permView')) })).toBeChecked();
  });

  test('Only these: pick trainees, save, and the list is kept', async ({ page }) => {
    const mock = await open(page, { path: memberPath(M.captain) });
    const panel = page.getByTestId('staff-access');
    await panel.getByRole('radio', { name: new RegExp(en('staff.scopeOnly')) }).check();
    await expect(panel.getByText(en('staff.scopeChosen', { count: 0 }))).toBeVisible();
    await panel.getByRole('checkbox', { name: 'Ahmed Hassan' }).check();
    await panel.getByRole('checkbox', { name: 'Mona Ali' }).check();
    await expect(panel.getByText(en('staff.scopeChosen', { count: 2 }))).toBeVisible();
    await panel.getByRole('searchbox').fill('zzz');
    await expect(panel.getByText(en('staff.scopeNoMatch', { query: 'zzz' }))).toBeVisible();
    await panel.getByRole('searchbox').fill('');
    await panel.getByRole('button', { name: en('staff.save') }).click();
    await expect(panel.getByText(en('staff.saved'))).toBeVisible();
    expect(mock.scope.map((x) => x.trainee).sort()).toEqual([M.ahmed, M.mona].sort());
    await page.reload();
    await expect(page.getByTestId('staff-access').getByRole('checkbox', { name: 'Ahmed Hassan' })).toBeChecked();
    await expect(page.getByTestId('staff-access').getByRole('checkbox', { name: 'Youssef Khaled' })).not.toBeChecked();
  });

  test('a refusal and a server error are shown and nothing is claimed saved', async ({ page }) => {
    const mock = await open(page, { path: memberPath(M.captain), setStaff: 'forbidden' });
    const panel = page.getByTestId('staff-access');
    await panel.getByRole('button', { name: en('staff.presetPlans') }).click();
    await panel.getByRole('button', { name: en('staff.save') }).click();
    await expect(panel.getByText(en('staff.errForbidden'))).toBeVisible();
    mock.set({ setStaff: 'server_error' });
    await panel.getByRole('button', { name: en('staff.save') }).click();
    await expect(panel.getByText(en('staff.errServer'))).toBeVisible();
    await expect(panel.getByText(en('staff.saved'))).toHaveCount(0);
  });

  test('offline: saving is off', async ({ page, context }) => {
    await open(page, { path: memberPath(M.captain) });
    const panel = page.getByTestId('staff-access');
    await panel.getByRole('button', { name: en('staff.presetPlans') }).click();
    await context.setOffline(true);
    await expect(panel.getByRole('button', { name: en('staff.save') })).toBeDisabled();
  });

  test('the panel is not on a trainee page, and a captain does not see it', async ({ page }) => {
    await open(page, { path: memberPath(M.ahmed) });
    await expect(page.getByTestId('staff-access')).toHaveCount(0);
    await expect(page.getByTestId('trainee-captains')).toBeVisible();
  });

  test('before migration 0028 there is nothing to edit: no panel on a captain page', async ({ page }) => {
    await open(page, { path: memberPath(M.captain), noStaff: true });
    await expect(page.getByRole('heading', { level: 1, name: 'Omar Captain' })).toBeVisible();
    await expect(page.getByTestId('staff-access')).toHaveCount(0);
  });
});

test.describe('owner: captains who see this trainee', () => {
  test('lists scoped captains, toggles one and keeps it', async ({ page }) => {
    const mock = await open(page, {
      path: memberPath(M.ahmed),
      scope: [],
    });
    // Make the seeded captain a scoped one.
    row(mock, M.captain).all_trainees = false;
    await page.reload();
    const panel = page.getByTestId('trainee-captains');
    const box = panel.getByRole('checkbox', { name: en('staff.captainToggle', { name: 'Omar Captain' }) });
    await expect(box).not.toBeChecked();
    await box.check();
    await expect(box).toBeChecked();
    expect(mock.scope).toEqual([{ captain: M.captain, trainee: M.ahmed }]);
    await box.uncheck();
    await expect.poll(() => mock.scope.length).toBe(0);
  });

  test('a captain who sees everyone is listed as such', async ({ page }) => {
    await open(page, { path: memberPath(M.ahmed) });
    await expect(page.getByTestId('trainee-captains').getByText(en('staff.captainsAll'))).toBeVisible();
  });

  test('without the table (before 0028) the panel is not shown', async ({ page }) => {
    await open(page, { path: memberPath(M.ahmed), noStaff: true });
    await expect(page.getByRole('heading', { level: 1 })).toBeVisible();
    await expect(page.getByTestId('trainee-captains')).toHaveCount(0);
  });
});

test.describe('captain with fewer permissions', () => {
  test('templates and exercises only: lands on Exercises, Members is closed', async ({ page }) => {
    await open(page, { path: '/', gyms: [{ ...CAPTAIN, permissions: ['templates_exercises'] }] });
    await expect(page.getByRole('heading', { level: 1, name: en('ex.title') })).toBeVisible();
    await expect(page.getByRole('link', { name: en('nav.members'), exact: true })).toHaveCount(0);
    await page.goto(MEMBERS_PATH);
    await expect(page.getByRole('heading', { name: en('state.notFoundTitle') })).toBeVisible();
    await page.goto(memberPath(M.ahmed));
    await expect(page.getByRole('heading', { name: en('state.notFoundTitle') })).toBeVisible();
  });

  test('nothing granted: the No access yet state, no menus', async ({ page }) => {
    await open(page, { path: '/', gyms: [{ ...CAPTAIN, permissions: [] }] });
    await expect(page.getByRole('heading', { name: en('access.noneTitle') })).toBeVisible();
    await expect(page.getByText(en('access.noneBody'))).toBeVisible();
    await expect(page.getByRole('link', { name: en('nav.exercises'), exact: true })).toHaveCount(0);
    await expect(page.getByRole('link', { name: en('nav.members'), exact: true })).toHaveCount(0);
  });

  test('see only: the list and a trainee are read only', async ({ page }) => {
    const mock = await open(page, { path: MEMBERS_PATH, gyms: [{ ...CAPTAIN, permissions: ['members_view'] }] });
    await expect(rowOf(page, 'Ahmed Hassan')).toBeVisible();
    await expect(page.getByRole('link', { name: en('members.addTrainees') })).toHaveCount(0);
    await rowOf(page, 'Ahmed Hassan').getByRole('link').first().click();
    await expect(page.getByText(en('member.readOnlyNoManage'))).toBeVisible();
    expect(mock.rpcs.filter((r) => r.name === 'create_invite')).toEqual([]);
    // No owner panels for a captain.
    await expect(page.getByTestId('staff-access')).toHaveCount(0);
    await expect(page.getByTestId('trainee-captains')).toHaveCount(0);
  });

  test('a scoped captain sees only the trainees on their list', async ({ page }) => {
    await open(page, {
      path: MEMBERS_PATH,
      gyms: [{ ...CAPTAIN, permissions: ['members_view'], allTrainees: false }],
      scope: [{ captain: M.captain, trainee: M.ahmed }],
    });
    await expect(rowOf(page, 'Ahmed Hassan')).toBeVisible();
    await expect(rowOf(page, 'Mona Ali')).toHaveCount(0);
    await expect(rowOf(page, 'Youssef Khaled')).toHaveCount(0);
  });

  test('a captain with manage adds a trainee through add_trainee; a scoped one gets them on their list', async ({ page }) => {
    const mock = await open(page, {
      path: `${MEMBERS_PATH}/add`,
      gyms: [{ ...CAPTAIN, permissions: FULL, allTrainees: false }],
      scope: [],
    });
    await page.getByLabel(en('add.names'), { exact: true }).fill('Nour');
    await page.getByRole('button', { name: en('add.makeOne') }).click();
    await expect(page.getByRole('table')).toBeVisible();
    expect(mock.added).toHaveLength(1);
    expect(mock.added[0]).toMatchObject({ p_gym: GYM_A.id, p_name: 'Nour' });
    expect(mock.scope).toHaveLength(1);
  });

  test('before 0028 adding falls back to the direct insert', async ({ page }) => {
    const mock = await open(page, { path: `${MEMBERS_PATH}/add`, noStaff: true });
    await page.getByLabel(en('add.names'), { exact: true }).fill('Nour');
    await page.getByRole('button', { name: en('add.makeOne') }).click();
    await expect(page.getByRole('table')).toBeVisible();
    expect(mock.added).toEqual([]);
    expect(mock.inserts).toHaveLength(1);
  });

  test('a member who signs in with an email gets the has_email explanation, not a code', async ({ page }) => {
    const mock = await open(page, { path: memberPath(M.ahmed) });
    row(mock, M.ahmed).has_email = true;
    await page.getByRole('button', { name: en('member.makeRecovery') }).click();
    await expect(page.getByText(en('fail.hasEmail'))).toBeVisible();
  });
});

const looks: { lang: Lang; theme: Theme }[] = [
  { lang: 'en', theme: 'light' },
  { lang: 'ar', theme: 'dark' },
];
for (const { lang, theme } of looks) {
  test(`axe: owner panels on a captain page and a trainee page (${lang} ${theme})`, async ({ page }) => {
    const mock = await open(page, { path: memberPath(M.captain), lang, theme });
    const panel = page.getByTestId('staff-access');
    await expect(panel).toBeVisible();
    await panel.getByRole('radio', { name: new RegExp(msg(lang, 'staff.scopeOnly')) }).check();
    await expect(panel.getByRole('checkbox', { name: /Ahmed Hassan|أحمد حسن/ }).first()).toBeVisible();
    const tags = ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'];
    const first = await new AxeBuilder({ page }).withTags(tags).analyze();
    expect(first.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`)).toEqual([]);
    row(mock, M.captain).all_trainees = false;
    await page.goto(memberPath(M.ahmed));
    await expect(page.getByTestId('trainee-captains')).toBeVisible();
    const second = await new AxeBuilder({ page }).withTags(tags).analyze();
    expect(second.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`)).toEqual([]);
  });

  test(`axe: no access yet (${lang} ${theme})`, async ({ page }) => {
    await open(page, { path: '/', gyms: [{ ...CAPTAIN, permissions: [] }], lang, theme });
    await expect(page.getByRole('heading', { name: msg(lang, 'access.noneTitle') })).toBeVisible();
    const results = await new AxeBuilder({ page }).withTags(['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa']).analyze();
    expect(results.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`)).toEqual([]);
  });
}
