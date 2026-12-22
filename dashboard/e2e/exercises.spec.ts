import type { Page } from '@playwright/test';
import { CLOUD_PATH, GYM_A, M, expect, test } from './fixtures/supabase';
import { msg, openPictureLibrary, searchLibrary } from './fixtures/helpers';
import { isPhone, open } from './fixtures/members';

const en = (key: Parameters<typeof msg>[1], values?: Record<string, string | number>) => msg('en', key, values);
export const EXERCISES_PATH = `/g/${GYM_A.id}/exercises`;
const exercisePath = (id: string) => `${EXERCISES_PATH}/${id}`;
const pid = (key: string, frame: 'tension' | 'relaxation') => `exercises/${key}-${frame}`;
const rows = (page: Page) => page.locator('.ex-row');

test.describe('exercises list', () => {
  test('lists the 43 library exercises, searches and filters', async ({ page }) => {
    await open(page, {
      path: EXERCISES_PATH,
      pictures: [{ gym_id: GYM_A.id, exercise_id: 'flat_db_press', public_id: pid('ek-0055', 'tension'), position: 1 }],
      videos: [{ gym_id: GYM_A.id, exercise_id: 'leg_press', video_id: 'dQw4w9WgXcQ', start_seconds: null, end_seconds: null }],
    });
    await expect(page.getByRole('heading', { level: 1, name: en('ex.title') })).toBeVisible();
    await expect(rows(page)).toHaveCount(43);
    await expect(page.getByText(en('ex.summary', { shown: 43, total: 43, pictures: 1, videos: 1 }))).toBeVisible();
    // The 13 exercises added for days 4 and 5, and Push-ups, are there too.
    for (const name of ['Smith Machine Shrug', 'Preacher Curl', 'Two-Hand DB Overhead Extension']) await expect(rows(page).filter({ hasText: name })).toHaveCount(1);
    await expect(rows(page).filter({ hasText: 'Flat Dumbbell Press' })).toContainText(en('ex.picsOne'));
    await expect(rows(page).filter({ hasText: 'Leg Press' }).first()).toContainText(en('ex.videoYours'));

    // No gym picture: the app's own drawing really loads from the built files (CSP included).
    const drawing = rows(page).filter({ hasText: 'Leg Press' }).first().locator('.thumb img');
    await drawing.scrollIntoViewIfNeeded();
    await expect.poll(() => drawing.evaluate((img: HTMLImageElement) => img.complete && img.naturalWidth)).toBe(160);

    const search = page.getByRole('searchbox', { name: en('ex.search') });
    await search.fill('دمبل');
    await expect(rows(page).first()).toBeVisible();
    for (const text of await rows(page).allTextContents()) expect(text).toMatch(/دمبل|Dumbbell|DB/i);
    await search.fill('');
    await page.getByRole('group', { name: en('ex.show') }).getByRole('button', { name: `${en('ex.tabNoVideo')} 20` }).click();
    await expect(rows(page)).toHaveCount(20);
  });
});

test.describe('one exercise: the main flow', () => {
  test('choose pictures (both frames, order, cover), set a video, see it all after a reload', async ({ page }) => {
    const mock = await open(page, { path: EXERCISES_PATH });
    await rows(page).filter({ hasText: 'Flat Dumbbell Press' }).click();
    await expect(page).toHaveURL(exercisePath('flat_db_press'));
    await expect(page.getByRole('heading', { level: 1, name: 'Flat Dumbbell Press' })).toBeVisible();
    await expect(page.getByText(en('pic.emptyTitle'))).toBeVisible();

    // The picture library; its box starts with the exercise's name.
    await openPictureLibrary(page);
    await expect(page.getByLabel(en('piclib.searchLabel'))).toHaveValue('Flat Dumbbell Press');
    await searchLibrary(page, 'dumbbell press');
    // Exercises with every word only: the leg press has "press" but no "dumbbell".
    await expect(page.getByRole('button', { name: en('pic.addBothLabel', { name: 'Incline Dumbbell Press' }) })).toBeVisible();
    await expect(page.getByRole('button', { name: en('pic.addBothLabel', { name: 'Leg Press' }) })).toHaveCount(0);
    await page.getByRole('button', { name: en('pic.addBothLabel', { name: 'Dumbbell Bench Press' }) }).click();
    await page.getByRole('button', { name: en('pic.frame', { frame: en('pic.start'), name: 'Incline Dumbbell Press' }) }).click();
    await expect(page.getByText(en('piclib.chosen', { count: 3, max: 6 }))).toBeVisible();
    await page.getByRole('button', { name: en('piclib.done') }).click();
    await expect(page.locator('.pic-card')).toHaveCount(3);
    await expect(page.getByText(en('pic.unsaved'))).toBeVisible();

    // The incline picture becomes the cover.
    const incline = `Incline Dumbbell Press · ${en('pic.start')}`;
    await page.getByRole('button', { name: en('pic.earlier', { name: incline }) }).click();
    await page.getByRole('button', { name: en('pic.earlier', { name: incline }) }).click();
    await expect(page.locator('.pic-card').first().locator('.pic-badge')).toHaveText(en('pic.cover'));
    await expect(page.locator('.pic-card').first().locator('img')).toHaveAttribute('alt', en('pic.position', { n: 1, count: 3, name: incline }));

    await page.getByRole('button', { name: en('pic.save') }).click();
    await expect(page.getByText(en('pic.saved'))).toBeVisible();
    expect(mock.rpcs.at(-1)).toEqual({
      name: 'set_gym_exercise_pictures',
      body: { p_gym_id: GYM_A.id, p_exercise_id: 'flat_db_press', p_public_ids: [pid('ek-0056', 'tension'), pid('ek-0055', 'tension'), pid('ek-0055', 'relaxation')] },
    });

    // The video: paste a link, only the id (and start) goes to the server.
    await page.getByLabel(en('vid.paste')).fill('https://youtu.be/dQw4w9WgXcQ?si=share123&t=15');
    await expect(page.getByText(en('vid.ok', { id: 'dQw4w9WgXcQ' }))).toBeVisible();
    await page.getByRole('button', { name: en('vid.save') }).click();
    await expect(page.getByText(en('vid.saved'))).toBeVisible();
    const insert = mock.requests.filter((r) => r.path === '/rest/v1/gym_exercise_videos' && r.method === 'POST').at(-1);
    expect(insert?.body).toEqual({ gym_id: GYM_A.id, exercise_id: 'flat_db_press', video_id: 'dQw4w9WgXcQ', start_seconds: 15, end_seconds: null });
    expect(JSON.stringify(mock.requests)).not.toContain('youtu.be');
    expect(JSON.stringify(mock.requests)).not.toContain('share123');

    // Change it: an update of the allowed columns, not an upsert.
    await page.getByLabel(en('vid.paste')).fill('https://www.youtube.com/shorts/aaaaaaaaaaa');
    await page.getByRole('button', { name: en('vid.save') }).click();
    await expect(page.getByText(en('vid.saved'))).toBeVisible();
    const patch = mock.requests.filter((r) => r.path === '/rest/v1/gym_exercise_videos' && r.method === 'PATCH').at(-1);
    expect(patch?.body).toEqual({ video_id: 'aaaaaaaaaaa', start_seconds: null, end_seconds: null });
    expect(mock.requests.some((r) => r.search.includes('on_conflict'))).toBe(false);

    // After a reload everything comes back from the server.
    await page.reload();
    await expect(page.locator('.pic-card')).toHaveCount(3);
    await expect(page.locator('.pic-card').first().locator('.pic-badge')).toHaveText(en('pic.cover'));
    await expect(page.getByText(en('vid.yours'))).toBeVisible();
    await expect(page.getByRole('link', { name: new RegExp(en('vid.open')) })).toHaveAttribute('href', 'https://www.youtube.com/watch?v=aaaaaaaaaaa');

    // Pictures come from the one cloud path with the fixed sizes only.
    expect(mock.cdn.length).toBeGreaterThan(0);
    for (const u of mock.cdn) expect(u).toMatch(new RegExp(`^${CLOUD_PATH}c_limit,w_(160|640),f_webp,q_auto/exercises/ek-[0-9]{4}-(tension|relaxation)\\.png$`));

    // Remove the video: members see the library video again.
    await page.getByRole('button', { name: en('vid.remove') }).click();
    await expect(page.getByText(en('vid.removed'))).toBeVisible();
    expect(mock.videos).toEqual([]);

    // Back to the list: it shows what was chosen.
    await page.getByRole('link', { name: en('ex.back') }).click();
    await expect(rows(page).filter({ hasText: 'Flat Dumbbell Press' })).toContainText(en('ex.picsMany', { count: 3 }));
  });

  test('remove all pictures, with a warning before leaving unsaved changes', async ({ page }) => {
    const mock = await open(page, {
      path: exercisePath('leg_press'),
      pictures: [1, 2].map((n) => ({ gym_id: GYM_A.id, exercise_id: 'leg_press', public_id: pid('ek-0102', n === 1 ? 'tension' : 'relaxation'), position: n })),
    });
    await expect(page.locator('.pic-card')).toHaveCount(2);
    await page.getByRole('button', { name: en('pic.removeAll') }).click();
    await expect(page.getByText(en('pic.emptyTitle'))).toBeVisible();

    // Leaving now asks first; "cancel" stays.
    page.once('dialog', (dialog) => {
      expect(dialog.message()).toBe(en('ex.leave'));
      void dialog.dismiss();
    });
    if (isPhone(page)) await page.getByRole('link', { name: en('ex.back') }).click();
    else await page.getByRole('navigation', { name: en('app.mainNav') }).getByRole('link', { name: en('nav.members') }).click();
    await expect(page).toHaveURL(exercisePath('leg_press'));

    await page.getByRole('button', { name: en('pic.save') }).click();
    await expect(page.getByText(en('pic.saved'))).toBeVisible();
    expect(mock.rpcs.at(-1)?.body.p_public_ids).toEqual([]);
    expect(mock.pictures).toEqual([]);
  });
});

test.describe('one exercise: steps', () => {
  const stepRow = (exercise: string, position: number, text_ar: string, text_en: string) => ({ gym_id: GYM_A.id, exercise_id: exercise, position, text_ar, text_en });

  test('the app\'s steps first; write your own (both languages), save, reload, then go back to the app\'s', async ({ page }) => {
    const mock = await open(page, { path: exercisePath('flat_db_press') });
    await expect(page.getByRole('heading', { level: 2, name: en('steps.title') })).toBeVisible();
    await expect(page.getByText(en('steps.appCaption'))).toBeVisible();
    await expect(page.locator('.step-card')).toHaveCount(3);

    await page.getByRole('button', { name: en('steps.editOwn') }).click();
    // Prefilled with the app's three; change them to two.
    await expect(page.locator('li[data-step]')).toHaveCount(3);
    await page.getByRole('button', { name: en('steps.remove', { n: 3 }) }).click();
    await page.getByLabel(en('steps.enLabel', { n: 1 })).fill('Lie back on the bench');
    await page.getByLabel(en('steps.arLabel', { n: 1 })).fill('استلقِ على البنش');
    await page.getByLabel(en('steps.arLabel', { n: 2 })).fill('');
    await page.getByLabel(en('steps.enLabel', { n: 2 })).fill('Press up');
    await page.getByRole('button', { name: en('steps.add') }).click();
    await page.getByLabel(en('steps.arLabel', { n: 3 })).fill('نزّل براحة');
    await page.getByRole('button', { name: en('steps.earlier', { n: 3 }) }).click();
    await expect(page.getByLabel(en('steps.arLabel', { n: 2 }))).toHaveValue('نزّل براحة');
    await expect(page.getByText(en('steps.unsaved'))).toBeVisible();

    await page.getByRole('button', { name: en('steps.save') }).click();
    await expect(page.getByText(en('steps.saved'))).toBeVisible();
    expect(mock.rpcs.at(-1)).toEqual({
      name: 'set_gym_exercise_steps',
      body: { p_gym_id: GYM_A.id, p_exercise_id: 'flat_db_press', p_steps: [{ ar: 'استلقِ على البنش', en: 'Lie back on the bench' }, { ar: 'نزّل براحة', en: '' }, { ar: '', en: 'Press up' }] },
    });

    await page.reload();
    await expect(page.locator('.step-card')).toHaveCount(3);
    await expect(page.getByText(en('steps.appCaption'))).toHaveCount(0);
    await expect(page.locator('.step-card [lang="en"]').first()).toHaveText('Lie back on the bench');

    // The list marks it.
    await page.getByRole('link', { name: en('ex.back') }).click();
    await expect(rows(page).filter({ hasText: 'Flat Dumbbell Press' })).toContainText(en('ex.stepsYours'));
    await expect(rows(page).filter({ hasText: 'Leg Press' })).not.toContainText(en('ex.stepsYours'));

    // Back to the app's steps, after a confirmation.
    await rows(page).filter({ hasText: 'Flat Dumbbell Press' }).click();
    await page.getByRole('button', { name: en('steps.useApp') }).click();
    await page.getByRole('dialog').getByRole('button', { name: en('steps.useApp') }).click();
    await expect(page.getByText(en('steps.removed'))).toBeVisible();
    expect(mock.rpcs.at(-1)?.body.p_steps).toEqual([]);
    expect(mock.steps).toEqual([]);
    await expect(page.getByText(en('steps.appCaption'))).toBeVisible();
  });

  test('an exercise written into a plan starts with "No steps yet"', async ({ page }) => {
    const mock = await open(page, {
      path: exercisePath('ex-lq3k9a'),
      steps: [],
      plans: {
        [M.ahmed]: {
          body: { days: [{ id: 'day-1', name: { ar: 'يوم', en: 'Day' }, exercises: [{ id: 'ex-lq3k9a', name: { ar: 'تيست', en: 'Testt' }, sets: 3, reps: 12, rest: 90, step: 2.5, superset: false, unit: 'kg' }] }] },
          version: 1,
          updated_by: M.captain,
          updated_at: '2026-11-09T10:00:00Z',
        },
      },
    });
    await expect(page.getByRole('heading', { level: 1, name: 'Testt' })).toBeVisible();
    await expect(page.getByText(en('steps.none'))).toBeVisible();
    await page.getByRole('button', { name: en('steps.edit') }).click();
    await page.getByRole('button', { name: en('steps.add') }).click();
    await page.getByLabel(en('steps.enLabel', { n: 1 })).fill('Only English');
    await page.getByRole('button', { name: en('steps.save') }).click();
    await expect(page.getByText(en('steps.saved'))).toBeVisible();
    expect(mock.steps).toEqual([stepRow('ex-lq3k9a', 1, '', 'Only English')]);
  });

  test('Save is blocked with the reason: empty step, too long, 8 steps at most', async ({ page }) => {
    const mock = await open(page, { path: exercisePath('abs'), steps: [stepRow('abs', 1, '', 'One')] });
    await page.getByRole('button', { name: en('steps.edit') }).click();
    await page.getByRole('button', { name: en('steps.add') }).click();
    await expect(page.getByRole('alert').filter({ hasText: en('steps.emptyStep') })).toBeVisible();
    await expect(page.getByRole('button', { name: en('steps.save') })).toBeDisabled();
    await page.getByLabel(en('steps.enLabel', { n: 2 })).fill('x'.repeat(300));
    await expect(page.getByRole('button', { name: en('steps.save') })).toBeEnabled();
    // Pasting more than 300 is cut by the box itself.
    await expect(page.getByLabel(en('steps.enLabel', { n: 2 }))).toHaveAttribute('maxlength', '300');
    for (let i = 0; i < 6; i++) await page.getByRole('button', { name: en('steps.add') }).click();
    await expect(page.locator('li[data-step]')).toHaveCount(8);
    await expect(page.getByRole('button', { name: en('steps.add') })).toBeDisabled();
    await expect(page.getByText(en('steps.max', { max: 8 }))).toBeVisible();
    expect(mock.rpcs.filter((r) => r.name === 'set_gym_exercise_steps')).toHaveLength(0);
  });

  test('a refused save keeps the draft and shows the fixed message', async ({ page }) => {
    const mock = await open(page, { path: exercisePath('abs'), saveSteps: 'forbidden' });
    await page.getByRole('button', { name: en('steps.editOwn') }).click();
    await page.getByLabel(en('steps.enLabel', { n: 1 })).fill('Changed text');
    await page.getByRole('button', { name: en('steps.save') }).click();
    await expect(page.getByRole('alert').filter({ hasText: en('media.errForbidden') })).toBeVisible();
    await expect(page.getByLabel(en('steps.enLabel', { n: 1 }))).toHaveValue('Changed text');
    expect(mock.steps).toEqual([]);
  });

  test('leaving with unsaved steps asks first', async ({ page }) => {
    await open(page, { path: exercisePath('abs') });
    await page.getByRole('button', { name: en('steps.editOwn') }).click();
    await page.getByLabel(en('steps.enLabel', { n: 1 })).fill('Changed text');
    page.once('dialog', (dialog) => {
      expect(dialog.message()).toBe(en('ex.leave'));
      void dialog.dismiss();
    });
    await page.getByRole('link', { name: en('ex.back') }).click();
    await expect(page).toHaveURL(exercisePath('abs'));
  });
});

test.describe('exercise media states', () => {
  test('loading error with retry', async ({ page }) => {
    const mock = await open(page, { path: EXERCISES_PATH, mediaFails: true });
    await expect(page.getByRole('heading', { name: en('state.errorTitle') })).toBeVisible();
    mock.set({ mediaFails: false });
    await page.getByRole('button', { name: en('state.retry') }).click();
    await expect(rows(page)).toHaveCount(43);
  });

  test('library: nothing has every word, so the closest are listed and it says so', async ({ page }) => {
    await open(page, { path: exercisePath('flat_db_press') });
    await openPictureLibrary(page);
    await searchLibrary(page, 'squat press');
    await expect(page.getByRole('button', { name: en('pic.addBothLabel', { name: 'Barbell Squat' }) })).toBeVisible();
    await expect(page.getByText(en('piclib.closest', { query: 'squat press' }))).toBeVisible();
    // A search with every word does not widen: "leg press" finds the leg press only.
    await searchLibrary(page, 'leg press');
    await expect(page.getByRole('button', { name: en('pic.addBothLabel', { name: 'Leg Press' }) })).toBeVisible();
    await expect(page.getByRole('button', { name: en('pic.addBothLabel', { name: 'Barbell Squat' }) })).toHaveCount(0);
    await expect(page.getByRole('button', { name: en('pic.addBothLabel', { name: 'Incline Dumbbell Press' }) })).toHaveCount(0);
  });

  test('library: nothing found is not a dead end: remove the filters, browse all, or upload', async ({ page }) => {
    await open(page, { path: exercisePath('leg_press') });
    await openPictureLibrary(page);
    const cards = page.locator('.piclib .res-title');
    await page.getByRole('button', { name: en('piclib.m.chest') }).click();
    await expect(page.getByText(en('piclib.none', { query: 'Leg Press' }))).toBeVisible();
    await page.getByRole('button', { name: en('piclib.clearFilters') }).click();
    await expect(cards).toHaveText(['Leg Press']);
    await searchLibrary(page, 'zzzzqqqq');
    await page.getByRole('button', { name: en('piclib.clear') }).click();
    await expect(cards).toHaveCount(4);
    await expect(page.getByLabel(en('piclib.searchLabel'))).toBeFocused();
    await searchLibrary(page, 'zzzzqqqq');
    await page.locator('.piclib').getByRole('button', { name: en('up.title') }).click();
    await expect(page.locator('.piclib')).toHaveCount(0);
    await expect(page.locator('.up-tile')).toBeFocused();
  });

  test('library: a typo finds the exercise, and a muscle chip narrows the list', async ({ page }) => {
    await open(page, { path: exercisePath('flat_db_press') });
    await openPictureLibrary(page);
    await searchLibrary(page, 'dumbel');
    await expect(page.getByRole('button', { name: en('pic.addBothLabel', { name: 'Dumbbell Bench Press' }) })).toBeVisible();
    await expect(page.getByRole('button', { name: en('pic.addBothLabel', { name: 'Leg Press' }) })).toHaveCount(0);
    await searchLibrary(page, '');
    await expect(page.locator('.piclib .res-card')).toHaveCount(4);
    const muscles = page.getByRole('group', { name: en('piclib.muscleLabel') });
    await muscles.getByRole('button', { name: en('piclib.m.legs') }).click();
    await expect(muscles.getByRole('button', { name: en('piclib.m.legs') })).toHaveAttribute('aria-pressed', 'true');
    await expect(page.locator('.piclib .res-title')).toHaveText(['Barbell Squat', 'Leg Press']);
    await page.getByRole('group', { name: en('piclib.equipLabel') }).getByRole('button', { name: en('piclib.e.machine') }).click();
    await expect(page.locator('.piclib .res-title')).toHaveText(['Leg Press']);
    await page.getByRole('button', { name: en('piclib.viewLargeLabel', { name: 'Leg Press' }) }).click();
    await expect(page.locator('.piclib-large .pic')).toHaveCount(2);
    await page.getByRole('button', { name: en('piclib.back') }).click();
    await expect(page.getByRole('button', { name: en('piclib.viewLargeLabel', { name: 'Leg Press' }) })).toBeFocused();
  });

  test('offline: what is loaded stays, saving and searching wait', async ({ page, context }) => {
    await open(page, { path: exercisePath('abs') });
    await expect(page.getByRole('heading', { level: 1, name: 'Abs' })).toBeVisible();
    await context.setOffline(true);
    await expect(page.getByRole('status').getByText(en('state.offline'))).toBeVisible();
    await expect(page.getByText(en('pic.searchOffline'))).toBeVisible();
    await page.getByLabel(en('vid.paste')).fill('https://youtu.be/dQw4w9WgXcQ');
    await expect(page.getByRole('button', { name: en('vid.save') })).toBeDisabled();
    await expect(page.getByRole('button', { name: en('piclib.open') })).toBeDisabled();
    await context.setOffline(false);
    await expect(page.getByRole('button', { name: en('vid.save') })).toBeEnabled();
  });

  test('server refusals show fixed messages and keep the draft', async ({ page }) => {
    const mock = await open(page, { path: exercisePath('abs'), savePictures: 'too_many_pictures_in_gym', saveVideo: 'forbidden' });
    await openPictureLibrary(page);
    await searchLibrary(page, 'squat');
    await page.getByRole('button', { name: en('pic.frame', { frame: en('pic.start'), name: 'Barbell Squat' }) }).click();
    await page.getByRole('button', { name: en('piclib.done') }).click();
    await page.getByRole('button', { name: en('pic.save') }).click();
    await expect(page.getByRole('alert').filter({ hasText: en('media.errGymPictures') })).toBeVisible();
    await expect(page.locator('.pic-card')).toHaveCount(1);
    mock.set({ savePictures: 'ok' });
    await page.getByRole('button', { name: en('pic.save') }).click();
    await expect(page.getByText(en('pic.saved'))).toBeVisible();

    await page.getByLabel(en('vid.paste')).fill('https://youtu.be/dQw4w9WgXcQ');
    await page.getByRole('button', { name: en('vid.save') }).click();
    await expect(page.getByRole('alert').filter({ hasText: en('media.errForbidden') })).toBeVisible();
  });

  test('the 6-picture limit', async ({ page }) => {
    const ids = ['ek-0055', 'ek-0056', 'ek-0101'].flatMap((k) => [pid(k, 'tension'), pid(k, 'relaxation')]);
    await open(page, { path: exercisePath('abs'), pictures: ids.map((id, i) => ({ gym_id: GYM_A.id, exercise_id: 'abs', public_id: id, position: i + 1 })) });
    await expect(page.locator('.pic-card')).toHaveCount(6);
    await expect(page.getByText(en('pic.full', { max: 6 }))).toBeVisible();
    await openPictureLibrary(page);
    await searchLibrary(page, 'leg');
    await expect(page.getByRole('button', { name: en('pic.frame', { frame: en('pic.start'), name: 'Leg Press' }) })).toBeDisabled();
  });
});

test.describe('exercises written into a plan', () => {
  const plan = (name: string) => ({
    body: {
      days: [{ id: 'day-1', name: { ar: 'يوم', en: 'Day' }, exercises: [{ id: 'ex-lq3k9a', name: { ar: 'تيست', en: name }, sets: 3, reps: 12, rest: 90, step: 2.5, superset: false, unit: 'kg' }] }],
    },
    version: 1,
    updated_by: M.captain,
    updated_at: '2026-11-09T10:00:00Z',
  });

  test('a member\'s own exercise is listed, opens, and takes pictures like a library one', async ({ page }) => {
    const mock = await open(page, { path: EXERCISES_PATH, plans: { [M.ahmed]: plan('Testt') } });
    await expect(rows(page)).toHaveCount(44);
    const own = rows(page).filter({ hasText: 'Testt' });
    await expect(own).toContainText(en('plan.ownExercise'));
    await own.click();
    await expect(page.getByRole('heading', { level: 1, name: 'Testt' })).toBeVisible();
    await openPictureLibrary(page);
    await searchLibrary(page, 'dumbbell bench press');
    await page.getByRole('button', { name: en('pic.addBothLabel', { name: 'Dumbbell Bench Press' }) }).first().click();
    await page.getByRole('button', { name: en('piclib.done') }).click();
    await page.getByRole('button', { name: en('pic.save') }).click();
    await expect(page.getByText(en('pic.saved'))).toBeVisible();
    expect(mock.rpcs.some((r) => r.name === 'set_gym_exercise_pictures' && r.body.p_exercise_id === 'ex-lq3k9a')).toBe(true);
    // Straight to the page (reload) works too: the plans name it.
    await page.reload();
    await expect(page.getByRole('heading', { level: 1, name: 'Testt' })).toBeVisible();
  });

  test('a hostile name is shown as text', async ({ page }) => {
    const dialogs: string[] = [];
    page.on('dialog', (d) => {
      dialogs.push(d.message());
      void d.dismiss();
    });
    await open(page, { path: EXERCISES_PATH, plans: { [M.ahmed]: plan('<img src=x onerror=alert(1)>') } });
    await expect(rows(page)).toHaveCount(44);
    await expect(rows(page).filter({ hasText: '<img src=x' })).toHaveCount(1);
    expect(dialogs).toEqual([]);
  });
});
