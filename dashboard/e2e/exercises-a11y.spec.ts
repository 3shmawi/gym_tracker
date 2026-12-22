import { readFileSync } from 'node:fs';
import AxeBuilder from '@axe-core/playwright';
import type { Page } from '@playwright/test';
import { GYM_A, M, expect, test } from './fixtures/supabase';
import { msg, openPictureLibrary, searchLibrary, type Lang, type Theme } from './fixtures/helpers';
import { open, type OpenOptions } from './fixtures/members';

const PNG = readFileSync(new URL('../public/logo-96.png', import.meta.url));
const seed = () => [{ id: '0b8c2f3e-5d1a-4c7b-9e60-1a2b3c4d5e6f', gym_id: GYM_A.id, created_at: '2026-12-20T10:00:00Z' }, { id: '11111111-2222-4333-8444-555555555555', gym_id: GYM_A.id, created_at: '2026-12-19T10:00:00Z' }];
const TAGS = ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'];
const LIST = `/g/${GYM_A.id}/exercises`;
const one = (id: string) => `${LIST}/${id}`;
const pid = (key: string, frame: 'tension' | 'relaxation') => `exercises/${key}-${frame}`;
const six = ['ek-0055', 'ek-0056', 'ek-0101'].flatMap((k) => [pid(k, 'tension'), pid(k, 'relaxation')]).map((id, i) => ({ gym_id: GYM_A.id, exercise_id: 'abs', public_id: id, position: i + 1 }));

interface Screen {
  name: string;
  options: OpenOptions;
  ready: (page: Page, lang: Lang) => Promise<void>;
}

async function searchPictures(page: Page, lang: Lang, words: string) {
  await openPictureLibrary(page, lang);
  await searchLibrary(page, words, lang);
  await expect(page.locator('.res-card').first()).toBeVisible();
}

const screens: Screen[] = [
  {
    name: 'exercises list',
    options: { path: LIST, pictures: [six[0] ?? { gym_id: GYM_A.id, exercise_id: 'abs', public_id: pid('ek-0055', 'tension'), position: 1 }] },
    ready: async (page) => {
      await expect(page.locator('.ex-row')).toHaveCount(43);
    },
  },
  {
    name: 'exercises list, no match',
    options: { path: LIST },
    ready: async (page, lang) => {
      await page.getByRole('searchbox').fill('zzz');
      await expect(page.getByRole('heading', { name: msg(lang, 'ex.noMatchTitle', { query: 'zzz' }) })).toBeVisible();
    },
  },
  {
    name: 'exercise, empty, with the picture library closed',
    options: { path: one('flat_db_press') },
    ready: async (page, lang) => {
      await expect(page.getByRole('button', { name: msg(lang, 'piclib.open') })).toBeEnabled();
    },
  },
  {
    name: 'picture library open, with results and one picked',
    options: { path: one('flat_db_press') },
    ready: async (page, lang) => {
      await searchPictures(page, lang, 'press');
      await page.getByRole('button', { name: msg(lang, 'pic.addBothLabel', { name: 'Dumbbell Bench Press' }) }).click();
    },
  },
  {
    name: 'picture library open, filtered by a muscle',
    options: { path: one('flat_db_press') },
    ready: async (page, lang) => {
      await openPictureLibrary(page, lang);
      await page.getByRole('group', { name: msg(lang, 'piclib.muscleLabel') }).getByRole('button', { name: msg(lang, 'piclib.m.chest') }).click();
      await expect(page.locator('.piclib .res-card').first()).toBeVisible();
    },
  },
  {
    name: 'picture library open, nothing found',
    options: { path: one('flat_db_press') },
    ready: async (page, lang) => {
      await openPictureLibrary(page, lang);
      await searchLibrary(page, 'zzzzqqqq', lang);
      await expect(page.getByText(msg(lang, 'piclib.none', { query: 'zzzzqqqq' }))).toBeVisible();
    },
  },
  {
    name: 'picture library open, large view',
    options: { path: one('flat_db_press') },
    ready: async (page, lang) => {
      await openPictureLibrary(page, lang);
      await page.getByRole('button', { name: msg(lang, 'piclib.viewLargeLabel', { name: 'Dumbbell Bench Press' }) }).click();
      await expect(page.locator('.piclib-large')).toBeVisible();
    },
  },
  {
    name: 'picture library open, list full',
    options: { path: one('abs'), pictures: six },
    ready: async (page, lang) => {
      await searchPictures(page, lang, 'press');
      await expect(page.getByText(msg(lang, 'pic.full', { max: 6 })).last()).toBeVisible();
    },
  },
  {
    name: 'exercise, 6 pictures and a gym video',
    options: { path: one('abs'), pictures: six, videos: [{ gym_id: GYM_A.id, exercise_id: 'abs', video_id: 'dQw4w9WgXcQ', start_seconds: 15, end_seconds: 80 }] },
    ready: async (page, lang) => {
      await expect(page.getByText(msg(lang, 'pic.full', { max: 6 }))).toBeVisible();
    },
  },
  {
    name: 'exercise, refused link',
    options: { path: one('abs') },
    ready: async (page, lang) => {
      await page.getByLabel(msg(lang, 'vid.paste')).fill('https://www.youtube.com/live/dQw4w9WgXcQ');
      await expect(page.getByText(msg(lang, 'vid.bad'))).toBeVisible();
    },
  },
  {
    name: 'exercise, save refused',
    options: { path: one('abs'), saveVideo: 'forbidden' },
    ready: async (page, lang) => {
      await page.getByLabel(msg(lang, 'vid.paste')).fill('https://youtu.be/dQw4w9WgXcQ');
      await page.getByRole('button', { name: msg(lang, 'vid.save') }).click();
      await expect(page.getByRole('alert')).toBeVisible();
    },
  },
  {
    name: 'exercise, the app\'s steps',
    options: { path: one('abs') },
    ready: async (page, lang) => {
      await expect(page.getByText(msg(lang, 'steps.appCaption'))).toBeVisible();
    },
  },
  {
    name: 'exercise, steps editor',
    options: { path: one('abs') },
    ready: async (page, lang) => {
      await page.getByRole('button', { name: msg(lang, 'steps.editOwn') }).click();
      await page.getByLabel(msg(lang, 'steps.enLabel', { n: 1 })).fill('A changed step');
      await expect(page.getByRole('button', { name: msg(lang, 'steps.save') })).toBeEnabled();
    },
  },
  {
    name: 'exercise, steps editor with a problem',
    options: { path: one('abs') },
    ready: async (page, lang) => {
      await page.getByRole('button', { name: msg(lang, 'steps.editOwn') }).click();
      await page.getByRole('button', { name: msg(lang, 'steps.add') }).click();
      await expect(page.getByRole('alert').filter({ hasText: msg(lang, 'steps.emptyStep') })).toBeVisible();
    },
  },
  {
    name: 'exercise, own steps and save refused',
    options: { path: one('abs'), steps: [{ gym_id: GYM_A.id, exercise_id: 'abs', position: 1, text_ar: 'خطوة', text_en: 'A step' }], saveSteps: 'forbidden' },
    ready: async (page, lang) => {
      await page.getByRole('button', { name: msg(lang, 'steps.edit') }).click();
      await page.getByLabel(msg(lang, 'steps.enLabel', { n: 1 })).fill('Another step');
      await page.getByRole('button', { name: msg(lang, 'steps.save') }).click();
      await expect(page.getByRole('alert').filter({ hasText: msg(lang, 'media.errForbidden') })).toBeVisible();
    },
  },
  {
    name: 'exercise, upload preview',
    options: { path: one('flat_db_press') },
    ready: async (page, lang) => {
      await page.locator('input[type="file"]').setInputFiles({ name: 'a.png', mimeType: 'image/png', buffer: PNG });
      await expect(page.getByRole('img', { name: msg(lang, 'up.previewLabel') })).toBeVisible();
    },
  },
  {
    name: 'exercise, upload refused',
    options: { path: one('flat_db_press'), pictureFunction: { upload: 'shelf_full' } },
    ready: async (page, lang) => {
      await page.locator('input[type="file"]').setInputFiles({ name: 'a.png', mimeType: 'image/png', buffer: PNG });
      await page.getByRole('button', { name: msg(lang, 'up.upload') }).click();
      await expect(page.getByRole('alert').filter({ hasText: msg(lang, 'up.errShelfFull', { max: 100 }) })).toBeVisible();
    },
  },
  {
    name: 'exercise, your pictures tab',
    options: { path: one('flat_db_press'), shelf: seed(), pictures: [{ gym_id: GYM_A.id, exercise_id: 'leg_press', public_id: `gym-pictures/${seed()[0]?.id ?? ''}`, position: 1 }] },
    ready: async (page, lang) => {
      await page.getByRole('tab', { name: msg(lang, 'pic.tabShelf') }).click();
      await expect(page.locator('.shelf .pic-card')).toHaveCount(2);
    },
  },
  {
    name: 'exercise, your pictures: delete asked',
    options: { path: one('flat_db_press'), shelf: seed() },
    ready: async (page, lang) => {
      await page.getByRole('tab', { name: msg(lang, 'pic.tabShelf') }).click();
      await page.getByRole('button', { name: msg(lang, 'up.delete', { n: 1 }) }).click();
      await expect(page.getByRole('dialog')).toBeVisible();
    },
  },
  {
    name: 'exercise, your pictures: empty',
    options: { path: one('flat_db_press') },
    ready: async (page, lang) => {
      await page.getByRole('tab', { name: msg(lang, 'pic.tabShelf') }).click();
      await expect(page.getByText(msg(lang, 'up.shelfEmptyTitle'))).toBeVisible();
    },
  },
  {
    name: 'exercises list with a plan exercise',
    options: {
      path: LIST,
      plans: {
        [M.ahmed]: {
          body: { days: [{ id: 'day-1', name: { ar: 'يوم', en: 'Day' }, exercises: [{ id: 'ex-lq3k9a', name: { ar: 'تيست', en: 'Testt' }, sets: 3, reps: 12, rest: 90, step: 2.5, superset: false, unit: 'kg' }] }] },
          version: 1,
          updated_by: M.captain,
          updated_at: '2026-11-09T10:00:00Z',
        },
      },
    },
    ready: async (page) => {
      await expect(page.locator('.ex-row')).toHaveCount(44);
    },
  },
  {
    name: 'exercises, load error',
    options: { path: LIST, mediaFails: true },
    ready: async (page, lang) => {
      await expect(page.getByRole('button', { name: msg(lang, 'state.retry') })).toBeVisible();
    },
  },
];

const looks: { lang: Lang; theme: Theme }[] = [
  { lang: 'en', theme: 'light' },
  { lang: 'ar', theme: 'dark' },
];

for (const screen of screens) {
  for (const { lang, theme } of looks) {
    test(`axe: ${screen.name} (${lang} ${theme})`, async ({ page }) => {
      await open(page, { ...screen.options, lang, theme });
      await screen.ready(page, lang);
      const results = await new AxeBuilder({ page }).withTags(TAGS).analyze();
      expect(results.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`)).toEqual([]);
    });
  }
}

test('Arabic is right to left and the link box stays left to right', async ({ page }) => {
  await open(page, { path: one('abs'), lang: 'ar', theme: 'dark' });
  await expect(page.locator('html')).toHaveAttribute('dir', 'rtl');
  await expect(page.getByRole('heading', { level: 1, name: 'بطن' })).toBeVisible();
  await expect(page.getByLabel(msg('ar', 'vid.paste'))).toHaveAttribute('dir', 'ltr');
});

test('pictures can be chosen, ordered and saved from the keyboard only', async ({ page }) => {
  const mock = await open(page, { path: one('flat_db_press') });
  const opener = page.getByRole('button', { name: msg('en', 'piclib.open') });
  await opener.focus();
  await page.keyboard.press('Enter');
  // The search box has the focus; typing filters live.
  await expect(page.getByLabel(msg('en', 'piclib.searchLabel'))).toBeFocused();
  await page.keyboard.press('ControlOrMeta+a');
  await page.keyboard.type('press');
  const add = page.getByRole('button', { name: msg('en', 'pic.addBothLabel', { name: 'Dumbbell Bench Press' }) });
  await add.focus();
  await page.keyboard.press('Enter');
  // Escape closes the library and the focus goes back to the button that opened it.
  await page.keyboard.press('Escape');
  await expect(page.getByRole('dialog')).toHaveCount(0);
  await expect(opener).toBeFocused();
  await expect(page.locator('.pic-card')).toHaveCount(2);

  // Move the second picture earlier: focus stays on a move button of that picture.
  const end = `Dumbbell Bench Press · ${msg('en', 'pic.end')}`;
  await page.getByRole('button', { name: msg('en', 'pic.earlier', { name: end }) }).focus();
  await page.keyboard.press('Enter');
  await expect(page.locator('.pic-card').first()).toHaveAttribute('data-pic', pid('ek-0055', 'relaxation'));
  await expect(page.getByRole('button', { name: msg('en', 'pic.later', { name: end }) })).toBeFocused();

  await page.getByRole('button', { name: msg('en', 'pic.save') }).focus();
  await page.keyboard.press('Enter');
  await expect(page.getByText(msg('en', 'pic.saved'))).toBeVisible();
  expect(mock.rpcs.at(-1)?.body.p_public_ids).toEqual([pid('ek-0055', 'relaxation'), pid('ek-0055', 'tension')]);
});

test('the picture tabs and the upload tile work from the keyboard only', async ({ page }) => {
  const mock = await open(page, { path: one('flat_db_press'), shelf: seed() });
  const library = page.getByRole('tab', { name: msg('en', 'pic.tabLibrary') });
  const yours = page.getByRole('tab', { name: msg('en', 'pic.tabShelf') });
  await expect(library).toHaveAttribute('aria-selected', 'true');
  // Only the selected tab is in the tab order; the arrow keys move between them.
  await library.focus();
  await page.keyboard.press('ArrowRight');
  await expect(yours).toBeFocused();
  await expect(yours).toHaveAttribute('aria-selected', 'true');
  await expect(page.locator('.shelf .pic-card')).toHaveCount(2);
  // Add the first shelf picture to the list with the keyboard.
  await page.getByRole('button', { name: msg('en', 'up.addToListLabel', { n: 1 }) }).focus();
  await page.keyboard.press('Enter');
  await expect(page.locator('ol.pic-grid .pic-card')).toHaveCount(1);
  await page.getByRole('button', { name: msg('en', 'pic.save') }).focus();
  await page.keyboard.press('Enter');
  await expect(page.getByText(msg('en', 'pic.saved'))).toBeVisible();
  // Newest first: the first card is the picture of 20 December.
  expect(mock.rpcs.at(-1)?.body.p_public_ids).toEqual([`gym-pictures/${seed()[0]?.id ?? ''}`]);
  // The tile is a real button that can be reached and has a name.
  await page.locator('.up-tile').focus();
  await expect(page.locator('.up-tile')).toBeFocused();
  await expect(page.locator('.up-tile')).toHaveAccessibleName(new RegExp(msg('en', 'up.tile')));
});

test('steps can be written, moved and saved from the keyboard only; the boxes follow their language', async ({ page }) => {
  const mock = await open(page, { path: one('abs'), lang: 'ar' });
  await expect(page.locator('html')).toHaveAttribute('dir', 'rtl');
  await page.getByRole('button', { name: msg('ar', 'steps.editOwn') }).focus();
  await page.keyboard.press('Enter');
  await expect(page.getByLabel(msg('ar', 'steps.arLabel', { n: 1 }))).toHaveAttribute('dir', 'rtl');
  await expect(page.getByLabel(msg('ar', 'steps.enLabel', { n: 1 }))).toHaveAttribute('dir', 'ltr');
  await page.getByLabel(msg('ar', 'steps.enLabel', { n: 1 })).focus();
  await page.keyboard.press('ControlOrMeta+a');
  await page.keyboard.type('Keyboard step');
  // Move step 1 later: focus stays on a move button of that step.
  const later = page.getByRole('button', { name: msg('ar', 'steps.later', { n: 1 }) });
  await later.focus();
  await page.keyboard.press('Enter');
  await expect(page.getByLabel(msg('ar', 'steps.enLabel', { n: 2 }))).toHaveValue('Keyboard step');
  await expect(page.getByRole('button', { name: msg('ar', 'steps.later', { n: 2 }) })).toBeFocused();
  await page.getByRole('button', { name: msg('ar', 'steps.save') }).focus();
  await page.keyboard.press('Enter');
  await expect(page.getByText(msg('ar', 'steps.saved'))).toBeVisible();
  expect(mock.steps.map((r) => r.text_en)).toContain('Keyboard step');
  expect(mock.steps[1]?.text_en).toBe('Keyboard step');
});
