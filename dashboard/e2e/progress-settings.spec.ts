import { readFileSync } from 'node:fs';
import type { Page } from '@playwright/test';
import { GYM_A, M, expect, samplePlan, test } from './fixtures/supabase';
import { msg } from './fixtures/helpers';
import { isPhone, memberPath, MEMBERS_PATH, open } from './fixtures/members';
import { ahmedProgress } from './fixtures/progress';

const en = (key: Parameters<typeof msg>[1], values?: Record<string, string | number>) => msg('en', key, values);
const SETTINGS = `/g/${GYM_A.id}/settings`;
const LOGO_PNG = readFileSync(new URL('../public/logo-96.png', import.meta.url));
const plans = { [M.ahmed]: { body: samplePlan(), version: 2, updated_by: null, updated_at: '2026-11-09T10:00:00Z' } };

async function chooseLogo(page: Page, file: { name: string; mimeType: string; buffer: Buffer }) {
  await page.locator('#logo-file').setInputFiles(file);
}

test.describe('member progress', () => {
  test('a trainee with workouts: stats, weeks, recent workouts, weight progress', async ({ page }) => {
    await open(page, { path: memberPath(M.ahmed), progress: { [M.ahmed]: ahmedProgress() }, plans });
    const panel = page.getByRole('region', { name: en('prog.title', { gym: GYM_A.name }) });
    await expect(panel).toBeVisible();
    await expect(panel.getByText('38', { exact: true })).toBeVisible();
    await expect(panel.getByText(en('prog.level.intermediate'), { exact: true })).toBeVisible();
    // The summary tiles: last workout (yesterday), the last 4 weeks, average length, sets, records.
    await expect(panel.getByText(en('prog.lastYesterday'), { exact: true })).toBeVisible();
    await expect(panel.getByText(en('prog.fourTitle'), { exact: true })).toBeVisible();
    await expect(panel.getByText(en('prog.avgNote'))).toBeVisible();
    await expect(panel.getByText(en('prog.setsNote'))).toBeVisible();
    await expect(panel.getByText(en('prog.recordsNote'))).toBeVisible();
    await expect(panel.getByText(en('prog.idleBadge', { days: 1 }))).toHaveCount(0);
    await expect(panel.getByText(en('prog.recentNote'))).toBeVisible();
    await expect(panel.getByText(en('prog.levelNote'))).toBeVisible();
    // The note's info icon is text-sized (it once filled the whole panel).
    const noteIcon = await panel.locator('p.cap svg').first().boundingBox();
    expect(noteIcon?.width).toBeLessThanOrEqual(20);
    expect(noteIcon?.height).toBeLessThanOrEqual(20);
    await expect(panel.getByRole('img', { name: /Workouts per week, last 12 weeks/ })).toBeVisible();
    await panel.getByText(en('prog.showTable')).first().click();
    // Weeks start at the week he joined (30 days ago): the newest week first, the left-open workout is noted and not in the minutes.
    const weekRows = panel.getByRole('table').filter({ hasText: en('prog.colActive') }).first().getByRole('row');
    expect(await weekRows.count()).toBeLessThanOrEqual(7);
    await expect(panel.getByText(en('prog.weekLeftOpen', { count: 1 }))).toBeVisible();
    // Recent workouts: names from the plan, "—" for old ones, skipped by name.
    const recent = panel.getByRole('table').filter({ hasText: en('prog.colSetsFull') });
    await expect(recent.getByRole('row').nth(1)).toContainText('Chest & Back');
    await expect(recent.getByRole('row').nth(1)).toContainText(en('prog.minutes', { count: 52 }));
    await expect(recent.getByRole('row').nth(1)).toContainText('Abs');
    await expect(recent.getByRole('row').nth(2)).toContainText(en('prog.dayGone'));
    await expect(recent.getByRole('row').nth(2)).toContainText(en('prog.records', { count: 1 }));
    await expect(recent.getByRole('row').nth(2).getByRole('cell').nth(1)).toHaveText('—');
    await expect(recent.getByRole('row').nth(3)).toContainText(en('prog.leftOpen'));
    await expect(recent.getByRole('row').nth(3)).not.toContainText('1,380');
    // Every exercise at a glance: first, latest, best, change, records.
    const summary = panel.getByRole('table').filter({ hasText: en('prog.colFirst') });
    const press = summary.getByRole('row').filter({ hasText: 'Flat Dumbbell Press' });
    await expect(press).toContainText('20');
    await expect(press).toContainText(en('prog.changeText', { kg: '+2.5', percent: '+12.5' }));
    // Weight progress with the record marked.
    await expect(panel.getByLabel(en('prog.exPick'), { exact: true })).toHaveValue('flat_db_press');
    await expect(panel.getByRole('img', { name: /Flat Dumbbell Press: top weight per workout\. From 20 kg to 22\.5 kg\. Records: 1\./ })).toBeVisible();
  });

  test('no workouts yet, waiting to join, ended, error with retry', async ({ page }) => {
    const mock = await open(page, { path: memberPath(M.youssef) });
    await expect(page.getByRole('heading', { name: en('prog.noneTitle') })).toBeVisible();
    await page.goto(memberPath(M.layla));
    await expect(page.getByRole('heading', { name: en('prog.pendingTitle') })).toBeVisible();
    await page.goto(memberPath(M.hana));
    await expect(page.getByRole('heading', { name: en('prog.endedTitle') })).toBeVisible();
    expect(mock.requests.some((r) => r.path.startsWith('/rest/v1/member_') && r.search.includes(M.hana))).toBe(false);
    mock.set({ progressFails: true });
    await page.goto(memberPath(M.ahmed));
    await expect(page.getByRole('region', { name: en('prog.title', { gym: GYM_A.name }) }).getByRole('button', { name: en('state.retry') })).toBeVisible();
    mock.set({ progressFails: false });
    await page.getByRole('button', { name: en('state.retry') }).click();
    await expect(page.getByRole('heading', { name: en('prog.noneTitle') })).toBeVisible();
  });

  test('the members list shows the last workout', async ({ page }) => {
    await open(page, { path: MEMBERS_PATH, progress: { [M.ahmed]: ahmedProgress() } });
    if (isPhone(page)) await expect(page.getByRole('listitem').filter({ hasText: 'Ahmed Hassan' })).toContainText(en('members.colLast'));
    else {
      await expect(page.getByRole('columnheader', { name: en('members.colLast') })).toBeVisible();
      await expect(page.getByRole('row').filter({ hasText: 'Youssef Khaled' })).toContainText(en('members.lastNever'));
    }
  });
});

test.describe('gym settings', () => {
  test('rename, upload, replace and remove the logo, change the history setting', async ({ page }) => {
    const mock = await open(page, { path: SETTINGS });
    await expect(page.getByRole('heading', { level: 1, name: en('set.title') })).toBeVisible();
    const name = page.getByLabel(en('set.name'));
    await name.fill('  Power   Gym Nasr City ');
    await page.getByRole('button', { name: en('set.saveName') }).click();
    await expect(page.getByText(en('set.nameSaved'))).toBeVisible();
    expect(mock.gymRows[GYM_A.id]?.name).toBe('Power Gym Nasr City');

    await chooseLogo(page, { name: 'logo.png', mimeType: 'image/png', buffer: LOGO_PNG });
    await expect(page.getByText(en('set.logoSaved'))).toBeVisible();
    expect(mock.uploads.at(-1)).toMatchObject({ path: `${GYM_A.id}/logo.png`, contentType: 'image/png' });
    expect(mock.uploads.at(-1)?.head.slice(0, 4)).toEqual([0x89, 0x50, 0x4e, 0x47]);
    expect(mock.gymRows[GYM_A.id]?.logo_path).toBe(`${GYM_A.id}/logo.png`);
    await expect(page.getByRole('img', { name: en('set.logoAlt', { gym: 'Power Gym Nasr City' }) })).toBeVisible();

    await page.getByRole('button', { name: en('set.logoRemove') }).click();
    await expect(page.getByText(en('set.logoRemoved'))).toBeVisible();
    expect(mock.gymRows[GYM_A.id]?.logo_path).toBeNull();
    expect(mock.removed).toContain(`${GYM_A.id}/logo.png`);

    await page.getByRole('radio', { name: new RegExp(en('set.locked')) }).check();
    await expect(page.getByText(en('set.historySaved'), { exact: true })).toBeVisible();
    expect(mock.gymRows[GYM_A.id]?.history_after_end).toBe('locked');
  });

  test('a wrong file is refused before any request', async ({ page }) => {
    const mock = await open(page, { path: SETTINGS });
    await chooseLogo(page, { name: 'logo.png', mimeType: 'image/png', buffer: Buffer.from('<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>') });
    await expect(page.getByRole('alert').filter({ hasText: en('set.logoType') })).toBeVisible();
    await chooseLogo(page, { name: 'big.png', mimeType: 'image/png', buffer: Buffer.concat([LOGO_PNG, Buffer.alloc(600 * 1024)]) });
    await expect(page.getByRole('alert').filter({ hasText: en('set.logoBig') })).toBeVisible();
    await chooseLogo(page, { name: '../../etc/passwd.jpg', mimeType: 'image/jpeg', buffer: Buffer.from('not a picture') });
    await expect(page.getByRole('alert').filter({ hasText: en('set.logoType') })).toBeVisible();
    await chooseLogo(page, { name: 'empty.png', mimeType: 'image/png', buffer: Buffer.alloc(0) });
    await expect(page.getByRole('alert').filter({ hasText: en('set.logoEmpty') })).toBeVisible();
    expect(mock.uploads).toEqual([]);
    expect(mock.requests.some((r) => r.path.startsWith('/storage/v1/object/gym-logos') && r.method !== 'GET')).toBe(false);
  });

  test('hostile names: 61+ characters and empty can\'t be saved; control and direction characters are removed', async ({ page }) => {
    const mock = await open(page, { path: SETTINGS });
    const name = page.getByLabel(en('set.name'));
    await name.fill('x'.repeat(61));
    await expect(page.getByText(en('set.nameLong'))).toBeVisible();
    await expect(page.getByRole('button', { name: en('set.saveName') })).toBeDisabled();
    await name.fill('   ');
    await expect(page.getByText(en('set.nameEmpty'))).toBeVisible();
    await name.fill(`<img src=x onerror=alert(1)>${String.fromCharCode(0x202e)}${String.fromCharCode(7)}'; DROP TABLE gyms; --`);
    await page.getByRole('button', { name: en('set.saveName') }).click();
    await expect(page.getByText(en('set.nameSaved'))).toBeVisible();
    expect(mock.gymRows[GYM_A.id]?.name).toBe("<img src=x onerror=alert(1)>'; DROP TABLE gyms; --");
    await expect(page.locator('img[src="x"]')).toHaveCount(0);
  });

  test('a captain sees the settings read-only: no field, no button, no request that writes', async ({ page }) => {
    const mock = await open(page, { gyms: [{ ...GYM_A, role: 'captain' }], path: SETTINGS });
    await expect(page.getByRole('heading', { level: 1, name: en('set.title') })).toBeVisible();
    await expect(page.getByRole('note')).toContainText(en('set.readOnly'));
    await expect(page.getByText(GYM_A.name, { exact: true }).filter({ visible: true }).last()).toBeVisible();
    await expect(page.getByText(en('set.readable'), { exact: true })).toBeVisible();
    await expect(page.getByRole('textbox')).toHaveCount(0);
    await expect(page.getByRole('radio')).toHaveCount(0);
    await expect(page.locator('#logo-file')).toHaveCount(0);
    await expect(page.getByRole('button', { name: en('set.saveName') })).toHaveCount(0);
    expect(mock.requests.some((r) => r.method !== 'GET' && r.method !== 'HEAD' && (r.path.startsWith('/rest/v1/gyms') || r.path.startsWith('/storage/')))).toBe(false);
  });

  test('offline: nothing can be saved', async ({ page, context }) => {
    await open(page, { path: SETTINGS });
    await expect(page.getByRole('heading', { level: 1, name: en('set.title') })).toBeVisible();
    await context.setOffline(true);
    await expect(page.getByRole('radio', { name: new RegExp(en('set.locked')) })).toBeDisabled();
    await expect(page.getByText(en('plan.offlineHint'))).toBeVisible();
    await context.setOffline(false);
    await expect(page.getByRole('radio', { name: new RegExp(en('set.locked')) })).toBeEnabled();
  });

  test('review sign-in: hidden unless the server says the owner may see it', async ({ page }) => {
    await open(page, { path: SETTINGS });
    await expect(page.getByRole('heading', { level: 1, name: en('set.title') })).toBeVisible();
    await expect(page.getByRole('heading', { name: en('rev.title') })).toHaveCount(0);
  });

  test('review sign-in: the owner of the demo gym makes a code once and turns it off', async ({ page }) => {
    const mock = await open(page, { path: SETTINGS, review: { email: 'review@example.com', rotated_at: '2026-12-01T10:00:00Z', enabled: true } });
    const panel = page.getByRole('region', { name: en('rev.title') });
    await expect(panel).toContainText('review@example.com');
    await panel.getByRole('button', { name: en('rev.newCode') }).click();
    const dialog = page.getByRole('dialog');
    await expect(dialog).toContainText(en('rev.rotateBody'));
    await dialog.getByRole('button', { name: en('rev.newCode') }).click();
    await expect(panel.getByLabel(en('rev.codeLabel'))).toHaveValue('E2ECODE2345');
    await expect(panel.getByText(en('rev.once'))).toBeVisible();
    expect(mock.rpcs.filter((r) => r.name === 'admin_rotate_review_code')).toHaveLength(1);
    // The code is on the screen only: not in the address, not in the page's storage.
    expect(page.url()).not.toContain('E2ECODE2345');
    expect(await page.evaluate(() => JSON.stringify([Object.entries(localStorage), Object.entries(sessionStorage)]))).not.toContain('E2ECODE2345');

    await panel.getByRole('button', { name: en('rev.turnOff') }).click();
    await page.getByRole('dialog').getByRole('button', { name: en('rev.turnOff') }).click();
    await expect(panel.getByText(en('rev.disabled'))).toBeVisible();
    await expect(panel.getByLabel(en('rev.codeLabel'))).toHaveCount(0);
    expect(mock.rpcs.filter((r) => r.name === 'admin_disable_review_code')).toHaveLength(1);
  });
});
