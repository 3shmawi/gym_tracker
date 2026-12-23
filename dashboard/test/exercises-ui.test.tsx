import type { ComponentChildren } from 'preact';
import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Failure } from '../src/core/failure';
import type { Lang } from '../src/core/prefs';
import { failed, ok, type Result } from '../src/core/result';
import type { MediaRepository } from '../src/exercises/media';
import { buildCatalog } from '../src/exercises/pictureSearch';
import type { CatalogPicture, ExerciseLike, ExerciseStep, GymMedia, ShelfPicture, UploadedPicture, VideoRef } from '../src/exercises/types';
import type { ManagedGym } from '../src/gyms/gyms';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import { I18nContext, makeI18n, translate, type MessageKey } from '../src/i18n';
import { prepareUpload, type PrepareResult } from '../src/exercises/upload';
import { ExercisePage } from '../src/pages/ExercisePage';
import { ExercisesPage } from '../src/pages/ExercisesPage';
import { fakeSections } from './fakeSections';

// Decoding and canvas are the browser's; the page's flow is what these tests are about.
vi.mock('../src/exercises/upload', async (importOriginal) => ({ ...(await importOriginal<typeof import('../src/exercises/upload')>()), prepareUpload: vi.fn() }));

const GYM_ID = 'b0000000-0000-4000-8000-000000000001';
const gym: ManagedGym = { id: GYM_ID, name: 'Power Gym', role: 'captain', permissions: ALL_PERMISSIONS, allTrainees: true, logoPath: null, historyAfterEnd: 'readable', brandColor: null, kind: 'gym', memberCount: 5 };
const pid = (n: number, frame: 'tension' | 'relaxation' = 'tension') => `exercises/ek-${String(n).padStart(4, '0')}-${frame}`;
const pic = (n: number, frame: 'tension' | 'relaxation', title: string): CatalogPicture => ({ publicId: pid(n, frame), exerciseKey: `ek-${String(n).padStart(4, '0')}`, frame, title });
const UP_ID = '0b8c2f3e-5d1a-4c7b-9e60-1a2b3c4d5e6f';
const UP_PUBLIC = `gym-pictures/${UP_ID}`;
const SHELF_2 = '11111111-2222-4333-8444-555555555555';
const shelfPic = (id: string, usedBy: number): ShelfPicture => ({ id, publicId: `gym-pictures/${id}`, width: 1200, height: 800, bytes: 100_000, createdAt: new Date('2026-12-20T10:00:00Z'), usedBy });
const en = (key: MessageKey, params?: Record<string, string | number>) => translate('en', key, params);

const CATALOG: CatalogPicture[] = [
  pic(55, 'tension', 'Dumbbell Bench Press'),
  pic(55, 'relaxation', 'Dumbbell Bench Press'),
  pic(56, 'tension', 'Incline Dumbbell Press'),
  pic(56, 'relaxation', 'Incline Dumbbell Press'),
];

const CATALOG_ROWS = [
  ...CATALOG.map((picture) => ({ picture, keywords: picture.exerciseKey === 'ek-0055' ? ['dumbbell', 'press', 'bench'] : ['incline', 'dumbbell', 'press'], muscleGroups: ['chest'], equipment: picture.exerciseKey === 'ek-0055' ? ['dumbbell', 'flat bench'] : ['dumbbell', 'bench: incline'] })),
  ...(['tension', 'relaxation'] as const).map((frame) => ({ picture: pic(57, frame, 'Leg Press'), keywords: ['leg', 'press', 'machine'], muscleGroups: ['legs'], equipment: ['machine'] })),
];
const LIBRARY = buildCatalog(CATALOG_ROWS);

function gymMedia(pictures: [string, string[]][] = [], videos: [string, VideoRef][] = [], steps: string[] = []): GymMedia {
  return { pictures: new Map(pictures), videos: new Map(videos), steps: new Set(steps) };
}

function fakeRepo(media: GymMedia = gymMedia(), over: Record<string, unknown> = {}) {
  const repo = {
    load: vi.fn(() => Promise.resolve(ok(media))),
    catalog: vi.fn(() => Promise.resolve(ok(LIBRARY))),
    describe: vi.fn((ids: string[]) => Promise.resolve(ok(CATALOG.filter((p) => ids.includes(p.publicId))))),
    savePictures: vi.fn(() => Promise.resolve(ok(undefined))),
    saveVideo: vi.fn(() => Promise.resolve(ok(undefined))),
    removeVideo: vi.fn(() => Promise.resolve(ok(undefined))),
    steps: vi.fn((): Promise<ReturnType<typeof ok<readonly ExerciseStep[]>>> => Promise.resolve(ok([]))),
    saveSteps: vi.fn(() => Promise.resolve(ok(undefined))),
    customExercises: vi.fn(() => Promise.resolve(ok([]))),
    listShelf: vi.fn((): Promise<Result<ShelfPicture[]>> => Promise.resolve(ok([]))),
    uploadPicture: vi.fn((): Promise<Result<UploadedPicture>> => Promise.resolve(ok({ id: UP_ID, publicId: UP_PUBLIC, width: 1600, height: 900 }))),
    deletePicture: vi.fn((): Promise<Result<void>> => Promise.resolve(ok(undefined))),
    ...over,
  };
  return { ...repo, repo: repo as unknown as MediaRepository };
}

const noSections = fakeSections();

let host: HTMLElement;
beforeEach(() => {
  host = document.createElement('div');
  document.body.appendChild(host);
});
afterEach(async () => {
  await act(() => {
    render(null, host);
  });
  host.remove();
  vi.restoreAllMocks();
});

const flush = () => act(async () => { await Promise.resolve(); await Promise.resolve(); });
async function mount(node: ComponentChildren, lang: Lang = 'en') {
  await act(() => {
    render(<I18nContext.Provider value={makeI18n(lang)}>{node}</I18nContext.Provider>, host);
  });
  await flush();
}
const all = (selector: string) => [...host.querySelectorAll<HTMLElement>(selector)];
// eslint-disable-next-line @typescript-eslint/no-unnecessary-type-parameters
function m<T extends Element>(selector: string): T {
  const el = host.querySelector<T>(selector);
  if (!el) throw new Error(`missing ${selector}`);
  return el;
}
function byLabel(label: string): HTMLButtonElement {
  const found = [...host.querySelectorAll('button')].find((b) => b.getAttribute('aria-label') === label || b.textContent.trim() === label);
  if (!found) throw new Error(`no button ${label}`);
  return found;
}
async function click(el: Element) {
  await act(() => { (el as HTMLElement).click(); });
  await flush();
}
async function type(el: HTMLInputElement, value: string) {
  await act(() => {
    el.value = value;
    el.dispatchEvent(new Event('input', { bubbles: true }));
  });
}
async function typeArea(el: HTMLTextAreaElement, value: string) {
  await act(() => {
    el.value = value;
    el.dispatchEvent(new Event('input', { bubbles: true }));
  });
}
/** Opens the full-screen picture library from the page and waits for the catalog. */
async function openLibrary() {
  await click(byLabel(en('piclib.open')));
  await flush();
}
const chip = (label: string) => all('.piclib .chip').find((c) => c.textContent === label) as HTMLButtonElement;
const cards = () => all('.piclib .res-card').map((c) => c.querySelector('.res-title')?.textContent);
const chosen = () => all('ol.pic-grid .pic-card').map((el) => el.dataset.pic);

// ---------------------------------------------------------------- list ----

describe('ExercisesPage', () => {
  it('lists all 51 library exercises with their state', async () => {
    const f = fakeRepo(gymMedia([['flat_db_press', [pid(55), pid(55, 'relaxation')]]], [['leg_press', { id: 'dQw4w9WgXcQ', start: null, end: null }]]));
    await mount(<ExercisesPage gym={gym} media={f.repo} sections={noSections.repo} cloudName={null} />);
    expect(all('.ex-row')).toHaveLength(51);
    expect(host.textContent).toContain(en('ex.summary', { shown: 51, total: 51, pictures: 1, videos: 1 }));
    const press = all('.ex-row').find((r) => r.textContent.includes('Flat Dumbbell Press'));
    expect(press?.textContent).toContain(en('ex.picsMany', { count: 2 }));
    expect(press?.textContent).toContain(en('ex.videoLibrary'));
    expect(press?.getAttribute('href')).toBe(`/g/${GYM_ID}/exercises/flat_db_press`);
    const leg = all('.ex-row').find((r) => r.textContent.includes('Leg Press'));
    expect(leg?.textContent).toContain(en('ex.videoYours'));
    // The 13 new exercises of days 4 and 5 and the 8 cardio ones have no library video.
    expect(all('.ex-row').filter((r) => r.textContent.includes(en('ex.videoNone')))).toHaveLength(28);
  });

  it('searches in English and Arabic, and says when nothing matches', async () => {
    const f = fakeRepo();
    await mount(<ExercisesPage gym={gym} media={f.repo} sections={noSections.repo} cloudName={null} />);
    const input = m<HTMLInputElement>('#exercise-search');
    await type(input, 'press');
    expect(all('.ex-row').every((r) => /press/i.test(r.textContent))).toBe(true);
    await type(input, 'اسكوات');
    expect(all('.ex-row').map((r) => r.textContent)).toEqual([expect.stringContaining('Barbell Back Squat')]);
    await type(input, '<img src=x onerror=alert(1)>');
    expect(all('.ex-row')).toHaveLength(0);
    expect(host.querySelector('img')).toBeNull();
    expect(host.textContent).toContain(en('ex.noMatchTitle', { query: '<img src=x onerror=alert(1)>' }));
    await click(byLabel(en('ex.clearSearch')));
    expect(all('.ex-row')).toHaveLength(51);
  });

  it('filters by "has your media" and "no video", with an empty state', async () => {
    const f = fakeRepo(gymMedia([['abs', [pid(1)]]]));
    await mount(<ExercisesPage gym={gym} media={f.repo} sections={noSections.repo} cloudName={null} />);
    await click(byLabel(`${en('ex.tabMine')} 1`));
    expect(all('.ex-row')).toHaveLength(1);
    await click(byLabel(`${en('ex.tabNoVideo')} 28`));
    expect(all('.ex-row')).toHaveLength(28);
    const g = fakeRepo();
    await act(() => { render(null, host); });
    await mount(<ExercisesPage gym={gym} media={g.repo} sections={noSections.repo} cloudName={null} />);
    await click(byLabel(`${en('ex.tabMine')} 0`));
    expect(host.textContent).toContain(en('ex.noneHereTitle'));
  });

  it('shows the error with retry, then the list', async () => {
    const load = vi.fn().mockResolvedValueOnce(failed({ kind: 'server' })).mockResolvedValue(ok(gymMedia()));
    const f = fakeRepo(gymMedia(), { load });
    await mount(<ExercisesPage gym={gym} media={f.repo} sections={noSections.repo} cloudName={null} />);
    expect(host.textContent).toContain(en('state.errorTitle'));
    await click(byLabel(en('state.retry')));
    expect(all('.ex-row')).toHaveLength(51);
  });

  it("shows the app's own drawing when the gym chose no picture, and a dumbbell tile for an exercise with none", async () => {
    const f = fakeRepo(gymMedia(), { customExercises: vi.fn(() => Promise.resolve(ok([{ id: 'ex-lq3k9a', en: 'Sled Push', ar: '', muscle: null, libraryVideo: false, custom: true }]))) });
    await mount(<ExercisesPage gym={gym} media={f.repo} sections={noSections.repo} cloudName={null} />);
    const row = (name: string) => all('.ex-row').find((r) => r.textContent.includes(name));
    const img = row('Flat Dumbbell Press')?.querySelector<HTMLImageElement>('.thumb img');
    expect(img?.getAttribute('src')).toMatch(/assets\/exercises\/flat_db_press_thumb\.webp$/);
    expect(img?.getAttribute('alt')).toBe('');
    // The 8 cardio exercises have no drawing yet: the dumbbell tile, never a broken image.
    expect(all('.ex-row .thumb img')).toHaveLength(43);
    expect(row('Treadmill')?.querySelector('.thumb.pic-none')).not.toBeNull();
    expect(row('Sled Push')?.querySelector('.thumb.pic-none')).not.toBeNull();
    // A file that fails to load falls back to the tile.
    await act(() => { img?.dispatchEvent(new Event('error')); });
    expect(row('Flat Dumbbell Press')?.querySelector('.thumb.pic-none')).not.toBeNull();
  });

  it('shows covers from the picture CDN only when a cloud name is set', async () => {
    const f = fakeRepo(gymMedia([['abs', [pid(1)]]]));
    await mount(<ExercisesPage gym={gym} media={f.repo} sections={noSections.repo} cloudName="azm-media" />);
    const imgs = all('img').filter((i) => i.getAttribute('src')?.startsWith('https:'));
    expect(imgs).toHaveLength(1);
    expect(imgs[0]?.getAttribute('src')).toBe('https://res.cloudinary.com/azm-media/image/upload/c_limit,w_160,f_webp,q_auto/exercises/ek-0001-tension.png');
    expect(imgs[0]?.getAttribute('referrerpolicy')).toBe('no-referrer');
  });

  it('works in Arabic: Arabic name first, English second', async () => {
    const f = fakeRepo();
    await mount(<ExercisesPage gym={gym} media={f.repo} sections={noSections.repo} cloudName={null} />, 'ar');
    const first = all('.ex-row')[0];
    expect(first?.querySelector('b')?.textContent).toBe('دفع جهاز عالي');
    expect(first?.querySelector('[lang="en"]')?.textContent).toBe('Incline Machine Press');
  });
});

// ------------------------------------------------------------ sections ----

const headings = (selector: string) => all(selector).map((h) => h.textContent);
const secTitles = () => headings('h2.ex-sec-title');
const OWN2: ExerciseLike = { id: 'ex-lq3k9a', en: 'Testt', ar: 'تيست', muscle: null, libraryVideo: false, custom: true };

describe('ExercisesPage sections', () => {
  it('groups by muscle in order with counts', async () => {
    const f = fakeRepo(gymMedia([['abs', [pid(1)]]], [['plank', { id: 'dQw4w9WgXcQ', start: null, end: null }]]));
    await mount(<ExercisesPage gym={gym} media={f.repo} sections={noSections.repo} cloudName={null} />);
    expect(secTitles()).toEqual(['Chest', 'Back', 'Shoulders', 'Legs', 'Arms', 'Core', 'Cardio']);
    const core = m('#ex-sec-core');
    expect(core.textContent).toContain(en('ex.sectionCount', { count: 2, pictures: 1, videos: 1 }));
    expect(all('nav.chips button')).toHaveLength(7);
  });

  it('puts "Written by you" last', async () => {
    const f = fakeRepo(gymMedia(), { customExercises: vi.fn(() => Promise.resolve(ok([OWN2]))) });
    await mount(<ExercisesPage gym={gym} media={f.repo} sections={noSections.repo} cloudName={null} />);
    expect(secTitles().at(-1)).toBe(en('plan.ownExercise'));
    expect(m('#ex-sec-own').querySelectorAll('.ex-row')).toHaveLength(1);
  });

  it('shows sub-headings for Legs but none for Core', async () => {
    const f = fakeRepo();
    await mount(<ExercisesPage gym={gym} media={f.repo} sections={noSections.repo} cloudName={null} />);
    expect([...m('#ex-sec-legs').querySelectorAll('h3')].map((h) => h.textContent)).toEqual(['Quads', 'Hamstrings', 'Calves']);
    expect(m('#ex-sec-core').querySelectorAll('h3')).toHaveLength(0);
  });

  it('search shows only sections with matches', async () => {
    const f = fakeRepo();
    await mount(<ExercisesPage gym={gym} media={f.repo} sections={noSections.repo} cloudName={null} />);
    await type(m<HTMLInputElement>('#exercise-search'), 'curl');
    const titles = secTitles();
    expect(titles).toContain('Legs');
    expect(titles).toContain('Arms');
    expect(titles).not.toContain('Chest');
    expect(m<HTMLDetailsElement>('#ex-sec-legs').open).toBe(true);
  });

  it('a filter tab hides empty sections', async () => {
    const f = fakeRepo(gymMedia([['abs', [pid(1)]]]));
    await mount(<ExercisesPage gym={gym} media={f.repo} sections={noSections.repo} cloudName={null} />);
    await click(byLabel(`${en('ex.tabMine')} 1`));
    expect(secTitles()).toEqual(['Core']);
    expect(host.querySelector('nav.chips')).toBeNull();
  });

  it('a collapsed section stays collapsed; its chip reopens it', async () => {
    const f = fakeRepo();
    await mount(<ExercisesPage gym={gym} media={f.repo} sections={noSections.repo} cloudName={null} />);
    const legs = () => m<HTMLDetailsElement>('#ex-sec-legs');
    await act(() => { legs().open = false; legs().dispatchEvent(new Event('toggle')); });
    await type(m<HTMLInputElement>('#exercise-search'), '');
    expect(legs().open).toBe(false);
    await click(all('nav.chips button').find((b) => b.textContent.includes('Legs')) as HTMLElement);
    expect(legs().open).toBe(true);
  });

  it('works in Arabic', async () => {
    const f = fakeRepo();
    await mount(<ExercisesPage gym={gym} media={f.repo} sections={noSections.repo} cloudName={null} />, 'ar');
    expect(secTitles()).toEqual(['صدر', 'ضهر', 'كتف', 'رجل', 'دراع', 'بطن', 'كارديو']);
    expect([...m('#ex-sec-legs').querySelectorAll('h3')].map((h) => h.textContent)).toEqual(['أمامية', 'خلفية', 'سمانة']);
  });
});

// ------------------------------------------------------------ one page ----

const OWN: ExerciseLike = { id: 'ex-lq3k9a', en: 'Testt', ar: 'تيست', muscle: null, libraryVideo: false, custom: true };

describe('exercises written into plans', () => {
  it('are listed after the library, marked, and open to pictures and video', async () => {
    const f = fakeRepo(gymMedia(), { customExercises: vi.fn(() => Promise.resolve(ok([OWN]))) });
    await mount(<ExercisesPage gym={gym} media={f.repo} sections={noSections.repo} cloudName={null} />);
    const rows = all('.ex-row');
    expect(rows).toHaveLength(52);
    const own = rows.find((r) => r.textContent.includes('Testt'));
    expect(own?.getAttribute('href')).toBe(`/g/${GYM_ID}/exercises/ex-lq3k9a`);
    expect(own?.textContent).toContain(en('plan.ownExercise'));
    expect(own?.textContent).toContain(en('ex.videoNone'));
    expect(host.textContent).toContain(en('ex.summary', { shown: 52, total: 52, pictures: 0, videos: 0 }));
  });

  it('are found by search in both languages', async () => {
    const f = fakeRepo(gymMedia(), { customExercises: vi.fn(() => Promise.resolve(ok([OWN]))) });
    await mount(<ExercisesPage gym={gym} media={f.repo} sections={noSections.repo} cloudName={null} />);
    await type(m<HTMLInputElement>('#exercise-search'), 'تيست');
    expect(all('.ex-row')).toHaveLength(1);
  });

  it('a failed read leaves the library list as it was', async () => {
    const f = fakeRepo(gymMedia(), { customExercises: vi.fn(() => Promise.resolve(failed({ kind: 'offline' }))) });
    await mount(<ExercisesPage gym={gym} media={f.repo} sections={noSections.repo} cloudName={null} />);
    expect(all('.ex-row')).toHaveLength(51);
  });

  it('the page of one saves pictures under its own id', async () => {
    const f = fakeRepo(gymMedia(), { customExercises: vi.fn(() => Promise.resolve(ok([OWN]))) });
    await mount(<ExercisePage gym={gym} exerciseId="ex-lq3k9a" media={f.repo} sections={noSections.repo} cloudName={null} online />);
    expect(m('h1').textContent).toBe('Testt');
    await openLibrary();
    // Nothing is called "Testt": the picker says so, and a typed word finds pictures.
    expect(host.textContent).toContain(en('piclib.none', { query: 'Testt' }));
    await type(m<HTMLInputElement>('#piclib-search'), 'bench');
    await click(byLabel(en('pic.addBothLabel', { name: 'Dumbbell Bench Press' })));
    await click(byLabel(en('piclib.done')));
    await click(byLabel(en('pic.save')));
    expect(f.savePictures).toHaveBeenCalledWith(GYM_ID, 'ex-lq3k9a', [pid(55), pid(55, 'relaxation')]);
  });

  it('an unknown plan id with no media is not found; one with media opens by its id', async () => {
    const none = fakeRepo(gymMedia());
    await mount(<ExercisePage gym={gym} exerciseId="ex-zzzz" media={none.repo} sections={noSections.repo} cloudName={null} online />);
    expect(host.textContent).not.toContain('ex-zzzz');
    const has = fakeRepo(gymMedia([['ex-zzzz', [pid(55)]]]));
    await mount(<ExercisePage gym={gym} exerciseId="ex-zzzz" media={has.repo} sections={noSections.repo} cloudName={null} online />);
    expect(m('h1').textContent).toBe('ex-zzzz');
  });
});

describe('ExercisePage: pictures', () => {
  it('searches, adds both frames, reorders, sets the cover and saves the list in order', async () => {
    const f = fakeRepo();
    await mount(<ExercisePage gym={gym} exerciseId="flat_db_press" media={f.repo} sections={noSections.repo} cloudName={null} online />);
    expect(host.textContent).toContain(en('pic.emptyTitle'));
    expect(m('.pic-empty .pic-app img').getAttribute('src')).toMatch(/assets\/exercises\/flat_db_press\.webp$/);
    await openLibrary();
    // The search starts with the exercise's English name: a plain bench press is the flat one.
    expect(m<HTMLInputElement>('#piclib-search').value).toBe('Flat Dumbbell Press');
    expect(cards()).toEqual(['Dumbbell Bench Press']);
    expect(f.catalog).toHaveBeenCalledTimes(1);
    await click(byLabel(en('pic.addBothLabel', { name: 'Dumbbell Bench Press' })));
    await type(m<HTMLInputElement>('#piclib-search'), 'incline press');
    await click(byLabel(en('pic.frame', { frame: en('pic.end'), name: 'Incline Dumbbell Press' })));
    expect(host.textContent).toContain(en('piclib.chosen', { count: 3, max: 6 }));
    await click(byLabel(en('piclib.done')));
    expect(all('.piclib')).toHaveLength(0);
    expect(chosen()).toEqual([pid(55), pid(55, 'relaxation'), pid(56, 'relaxation')]);
    expect(host.textContent).toContain(en('pic.unsaved'));
    expect(all('.pic-badge')[0]?.textContent).toBe(en('pic.cover'));

    const name = `Incline Dumbbell Press · ${en('pic.end')}`;
    await click(byLabel(en('pic.earlier', { name })));
    await click(byLabel(en('pic.earlier', { name })));
    expect(chosen()).toEqual([pid(56, 'relaxation'), pid(55), pid(55, 'relaxation')]);
    expect(byLabel(en('pic.earlier', { name })).disabled).toBe(true);

    await click(byLabel(en('pic.save')));
    expect(f.savePictures).toHaveBeenCalledWith(GYM_ID, 'flat_db_press', [pid(56, 'relaxation'), pid(55), pid(55, 'relaxation')]);
    expect(host.textContent).toContain(en('pic.saved'));
    expect(byLabel(en('pic.save')).disabled).toBe(true);
  });

  it('stops at 6 pictures and says so', async () => {
    const six = [1, 2, 3, 4, 5, 6].map((n) => pid(n));
    const f = fakeRepo(gymMedia([['abs', six]]));
    await mount(<ExercisePage gym={gym} exerciseId="abs" media={f.repo} sections={noSections.repo} cloudName={null} online />);
    expect(host.textContent).toContain(en('pic.full', { max: 6 }));
    await openLibrary();
    await type(m<HTMLInputElement>('#piclib-search'), 'press');
    expect(all('.res-frame').length).toBeGreaterThan(0);
    expect(m('.piclib-foot').textContent).toContain(en('pic.full', { max: 6 }));
    for (const b of all('.res-frame')) expect((b as HTMLButtonElement).disabled).toBe(true);
  });

  it('removes one, removes all, and undo brings the saved list back', async () => {
    const f = fakeRepo(gymMedia([['flat_db_press', [pid(55), pid(55, 'relaxation')]]]));
    await mount(<ExercisePage gym={gym} exerciseId="flat_db_press" media={f.repo} sections={noSections.repo} cloudName={null} online />);
    expect(chosen()).toEqual([pid(55), pid(55, 'relaxation')]);
    await click(byLabel(en('pic.remove', { name: `Dumbbell Bench Press · ${en('pic.start')}` })));
    expect(chosen()).toEqual([pid(55, 'relaxation')]);
    await click(byLabel(en('pic.removeAll')));
    expect(chosen()).toEqual([]);
    await click(byLabel(en('pic.undo')));
    expect(chosen()).toEqual([pid(55), pid(55, 'relaxation')]);
  });

  it('a refused save keeps the draft and shows a fixed message, never the server text', async () => {
    const savePictures = vi.fn(() => Promise.resolve(failed({ kind: 'conflict', reason: 'too_many_pictures_in_gym' })));
    const f = fakeRepo(gymMedia(), { savePictures });
    await mount(<ExercisePage gym={gym} exerciseId="abs" media={f.repo} sections={noSections.repo} cloudName={null} online />);
    await openLibrary();
    await type(m<HTMLInputElement>('#piclib-search'), 'bench');
    await click(byLabel(en('pic.frame', { frame: en('pic.start'), name: 'Dumbbell Bench Press' })));
    await click(byLabel(en('piclib.done')));
    await click(byLabel(en('pic.save')));
    expect(m('[role="alert"]').textContent).toContain(en('media.errGymPictures'));
    expect(chosen()).toEqual([pid(55)]);
  });

  it('the library: failed load with retry, nothing found with clear, offline', async () => {
    const catalog = vi.fn().mockResolvedValueOnce(failed({ kind: 'server' })).mockResolvedValue(ok(LIBRARY));
    const f = fakeRepo(gymMedia(), { catalog });
    await mount(<ExercisePage gym={gym} exerciseId="abs" media={f.repo} sections={noSections.repo} cloudName={null} online />);
    await openLibrary();
    expect(m('.piclib [role="alert"], .piclib .state')).toBeTruthy();
    await click(byLabel(en('state.retry')));
    await flush();
    expect(catalog).toHaveBeenCalledTimes(2);
    await type(m<HTMLInputElement>('#piclib-search'), '');
    expect(all('.piclib .res-card').length).toBeGreaterThan(0);
    await type(m<HTMLInputElement>('#piclib-search'), 'zzzz');
    expect(host.textContent).toContain(en('piclib.none', { query: 'zzzz' }));
    await click(chip(en('piclib.m.legs')));
    await click(byLabel(en('piclib.clear')));
    expect(m<HTMLInputElement>('#piclib-search').value).toBe('');
    expect(chip(en('piclib.m.legs')).getAttribute('aria-pressed')).toBe('false');
    expect(cards()).toHaveLength(3);
    expect(host.textContent).toContain(en('piclib.count', { count: 3 }));

    await act(() => { render(null, host); });
    await mount(<ExercisePage gym={gym} exerciseId="abs" media={f.repo} sections={noSections.repo} cloudName={null} online={false} />);
    expect(host.textContent).toContain(en('pic.searchOffline'));
    expect(byLabel(en('piclib.open')).disabled).toBe(true);
    expect(byLabel(en('pic.save')).disabled).toBe(true);
    expect(byLabel(en('vid.save')).disabled).toBe(true);
  });

  it('the library: forgiving search and the muscle and equipment chips', async () => {
    const f = fakeRepo();
    await mount(<ExercisePage gym={gym} exerciseId="abs" media={f.repo} sections={noSections.repo} cloudName={null} online />);
    await openLibrary();
    await type(m<HTMLInputElement>('#piclib-search'), 'dumbel');
    expect(cards()).toEqual(['Dumbbell Bench Press', 'Incline Dumbbell Press']);
    await type(m<HTMLInputElement>('#piclib-search'), '');
    expect(cards()).toHaveLength(3);
    await click(chip(en('piclib.m.legs')));
    expect(chip(en('piclib.m.legs')).getAttribute('aria-pressed')).toBe('true');
    expect(cards()).toEqual(['Leg Press']);
    await click(chip(en('piclib.m.legs')));
    expect(cards()).toHaveLength(3);
    await click(chip(en('piclib.e.machine')));
    expect(cards()).toEqual(['Leg Press']);
    await click(chip(en('piclib.m.chest')));
    expect(host.textContent).toContain(en('piclib.noneFilters'));
  });

  it('the library: an empty search offers the results without filters, all pictures, or an upload', async () => {
    const f = fakeRepo();
    await mount(<ExercisePage gym={gym} exerciseId="leg_press" media={f.repo} sections={noSections.repo} cloudName="azm-media" online />);
    await openLibrary();
    await click(chip(en('piclib.m.chest')));
    expect(cards()).toHaveLength(0);
    expect(host.textContent).toContain(en('piclib.none', { query: 'Leg Press' }));
    expect(host.textContent).toContain(en('piclib.noneFiltered', { count: 1 }));
    await click(byLabel(en('piclib.clearFilters')));
    expect(cards()).toEqual(['Leg Press']);
    await type(m<HTMLInputElement>('#piclib-search'), 'zzzz');
    expect(host.textContent).toContain(en('piclib.noneHint'));
    expect(host.textContent).not.toContain(en('piclib.clearFilters'));
    await click(all('.piclib-empty button').find((b) => b.textContent === en('up.title')) as HTMLButtonElement);
    await act(() => new Promise((r) => { setTimeout(r, 5); }));
    expect(all('.piclib')).toHaveLength(0);
    expect(document.activeElement?.closest('.piclib')).toBeNull();
    expect(document.activeElement?.tagName).toBe('BUTTON');
    expect(document.activeElement?.className).toContain('up');
  });

  it('the library: View large and Back return focus; Done and Escape close and focus goes back to the button', async () => {
    const f = fakeRepo();
    await mount(<ExercisePage gym={gym} exerciseId="flat_db_press" media={f.repo} sections={noSections.repo} cloudName={null} online />);
    const openBtn = byLabel(en('piclib.open'));
    openBtn.focus();
    await openLibrary();
    await type(m<HTMLInputElement>('#piclib-search'), 'leg press');
    await click(byLabel(en('piclib.viewLargeLabel', { name: 'Leg Press' })));
    expect(all('.piclib-large .pic')).toHaveLength(2);
    expect(m('.piclib-body h3').textContent).toBe('Leg Press');
    await click(byLabel(en('pic.frame', { frame: en('pic.start'), name: 'Leg Press' })));
    expect(chosen()).toEqual([pid(57)]);
    await click(byLabel(en('piclib.back')));
    expect(all('.piclib-large')).toHaveLength(0);
    expect(document.activeElement).toBe(byLabel(en('piclib.viewLargeLabel', { name: 'Leg Press' })));
    expect(all('.res-frame.on')).toHaveLength(1);

    await click(byLabel(en('piclib.done')));
    expect(all('.piclib')).toHaveLength(0);
    expect(document.activeElement).toBe(openBtn);

    await openLibrary();
    await act(() => { document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape', bubbles: true, cancelable: true })); });
    expect(all('.piclib')).toHaveLength(0);
    expect(document.activeElement).toBe(openBtn);
    // The title of a picture chosen in the library names it in the page's list.
    expect(host.textContent).toContain(`Leg Press · ${en('pic.start')}`);
  });
});

describe('ExercisePage: video', () => {
  it('takes a pasted link, shows the id, saves only the id', async () => {
    const f = fakeRepo();
    await mount(<ExercisePage gym={gym} exerciseId="smith_shrug" media={f.repo} sections={noSections.repo} cloudName={null} online />);
    expect(host.textContent).toContain(en('vid.none'));
    const input = m<HTMLInputElement>('#vid-link');
    await type(input, '  https://youtu.be/dQw4w9WgXcQ?si=abc&t=1m30s  ');
    expect(host.textContent).toContain(en('vid.ok', { id: 'dQw4w9WgXcQ' }));
    expect(host.textContent).toContain(en('vid.startsAt', { time: '1:30' }));
    await click(byLabel(en('vid.save')));
    expect(f.saveVideo).toHaveBeenCalledWith(GYM_ID, 'smith_shrug', { id: 'dQw4w9WgXcQ', start: 90, end: null }, false);
    expect(host.textContent).toContain(en('vid.saved'));
    expect(host.textContent).toContain(en('vid.yours'));
    const open = m<HTMLAnchorElement>('a[target="_blank"]');
    expect(open.getAttribute('href')).toBe('https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=90');
    expect(open.getAttribute('rel')).toBe('noopener noreferrer');
  });

  it.each([
    'javascript:alert(1)',
    'https://www.youtube.com/live/dQw4w9WgXcQ',
    'https://youtube.com.evil.example/watch?v=dQw4w9WgXcQ',
    'https://www.youtube.com/watch?v=dQw4w9WgX%63Q',
    '"><img src=x onerror=alert(1)>',
  ])('refuses %s: marked invalid, nothing can be saved', async (link) => {
    const f = fakeRepo();
    await mount(<ExercisePage gym={gym} exerciseId="abs" media={f.repo} sections={noSections.repo} cloudName={null} online />);
    const input = m<HTMLInputElement>('#vid-link');
    await type(input, link);
    expect(input.getAttribute('aria-invalid')).toBe('true');
    expect(host.textContent).toContain(en('vid.bad'));
    expect(byLabel(en('vid.save')).disabled).toBe(true);
    expect(host.querySelector('img:not([src*="/assets/exercises/"])')).toBeNull();
    expect(f.saveVideo).not.toHaveBeenCalled();
  });

  it('the same video again cannot be saved; removing goes back to the library video', async () => {
    const f = fakeRepo(gymMedia([], [['abs', { id: 'dQw4w9WgXcQ', start: null, end: null }]]));
    await mount(<ExercisePage gym={gym} exerciseId="abs" media={f.repo} sections={noSections.repo} cloudName={null} online />);
    await type(m<HTMLInputElement>('#vid-link'), 'https://www.youtube.com/watch?v=dQw4w9WgXcQ');
    expect(host.textContent).toContain(en('vid.same'));
    expect(byLabel(en('vid.save')).disabled).toBe(true);
    await click(byLabel(en('vid.remove')));
    expect(f.removeVideo).toHaveBeenCalledWith(GYM_ID, 'abs');
    expect(host.textContent).toContain(en('vid.removed'));
    expect(host.textContent).toContain(en('vid.library'));
  });

  it('a refused video save shows the fixed message', async () => {
    const saveVideo = vi.fn(() => Promise.resolve(failed({ kind: 'forbidden' })));
    const f = fakeRepo(gymMedia(), { saveVideo });
    await mount(<ExercisePage gym={gym} exerciseId="abs" media={f.repo} sections={noSections.repo} cloudName={null} online />);
    await type(m<HTMLInputElement>('#vid-link'), 'https://youtu.be/dQw4w9WgXcQ');
    await click(byLabel(en('vid.save')));
    expect(m('[role="alert"]').textContent).toContain(en('media.errForbidden'));
  });

  it('works in Arabic (RTL text from the same keys)', async () => {
    const f = fakeRepo();
    await mount(<ExercisePage gym={gym} exerciseId="abs" media={f.repo} sections={noSections.repo} cloudName={null} online />, 'ar');
    expect(m('h1').textContent).toBe('بطن');
    expect(host.textContent).toContain(translate('ar', 'vid.title'));
    expect(m<HTMLInputElement>('#vid-link').getAttribute('dir')).toBe('ltr');
  });
});

// --------------------------------------------------------------- steps ----

const area = (lang: 'ar' | 'en', n: number) => m<HTMLTextAreaElement>(`li[data-step]:nth-child(${n}) textarea[lang="${lang}"]`);
const stepCards = () => all('li[data-step]');
const readSteps = () => all('.step-list .step-card').map((el) => el.textContent);

describe('ExercisePage: steps', () => {
  it('shows the app\'s steps as the default, with the muted caption', async () => {
    const f = fakeRepo();
    await mount(<ExercisePage gym={gym} exerciseId="flat_db_press" media={f.repo} sections={noSections.repo} cloudName={null} online />);
    expect(host.textContent).toContain(en('steps.appCaption'));
    expect(all('.step-list .step-card')).toHaveLength(3);
    expect(host.textContent).toContain('Lie on a flat bench');
    expect([...host.querySelectorAll('button')].some((b) => b.textContent.trim() === en('steps.useApp'))).toBe(false);
  });

  it('shows "No steps yet" for an exercise written into a plan', async () => {
    const f = fakeRepo(gymMedia(), { customExercises: vi.fn(() => Promise.resolve(ok([OWN]))) });
    await mount(<ExercisePage gym={gym} exerciseId="ex-lq3k9a" media={f.repo} sections={noSections.repo} cloudName={null} online />);
    expect(host.textContent).toContain(en('steps.none'));
    expect(host.textContent).not.toContain(en('steps.appCaption'));
  });

  it('shows the gym\'s steps instead, each in the language it was written', async () => {
    const mine: ExerciseStep[] = [{ ar: 'أول خطوة', en: '' }, { ar: '', en: 'Second step' }];
    const f = fakeRepo(gymMedia([], [], ['flat_db_press']), { steps: vi.fn(() => Promise.resolve(ok(mine))) });
    await mount(<ExercisePage gym={gym} exerciseId="flat_db_press" media={f.repo} sections={noSections.repo} cloudName={null} online />);
    expect(f.steps).toHaveBeenCalledWith(GYM_ID, 'flat_db_press');
    expect(host.textContent).not.toContain(en('steps.appCaption'));
    expect(host.textContent).not.toContain('Lie on a flat bench');
    expect(m('.step-card [lang="ar"]').textContent).toBe('أول خطوة');
    expect(all('.step-card [lang="en"]').map((e) => e.textContent)).toEqual(['Second step']);
  });

  it('a failed read shows the error with retry', async () => {
    const steps = vi.fn().mockResolvedValueOnce(failed({ kind: 'server' })).mockResolvedValueOnce(ok([{ ar: '', en: 'Back' }]));
    const f = fakeRepo(gymMedia(), { steps });
    await mount(<ExercisePage gym={gym} exerciseId="abs" media={f.repo} sections={noSections.repo} cloudName={null} online />);
    await click(byLabel(en('state.retry')));
    expect(host.textContent).toContain('Back');
  });

  it('edits: prefilled with the app\'s steps; add, move, remove, then save the exact list', async () => {
    const f = fakeRepo();
    await mount(<ExercisePage gym={gym} exerciseId="abs" media={f.repo} sections={noSections.repo} cloudName={null} online />);
    await click(byLabel(en('steps.editOwn')));
    expect(stepCards().length).toBeGreaterThanOrEqual(2);
    // Not changed yet: nothing to save.
    expect(byLabel(en('steps.save')).disabled).toBe(true);
    const first = stepCards().length;
    // Remove all but two, then rewrite them.
    for (let n = first; n > 2; n--) await click(byLabel(en('steps.remove', { n })));
    await typeArea(area('ar', 1), '  أولاً   ');
    await typeArea(area('en', 1), 'First');
    await typeArea(area('ar', 2), '');
    await typeArea(area('en', 2), 'Second\nline');
    await click(byLabel(en('steps.add')));
    await typeArea(area('en', 3), '<b>Third</b>');
    expect(byLabel(en('steps.later', { n: 3 })).disabled).toBe(true);
    await click(byLabel(en('steps.earlier', { n: 3 })));
    expect(area('en', 2).value).toBe('<b>Third</b>');
    expect(area('en', 3).value).toBe('Second\nline');
    expect(host.textContent).toContain(en('steps.unsaved'));
    await click(byLabel(en('steps.save')));
    expect(f.saveSteps).toHaveBeenCalledWith(GYM_ID, 'abs', [
      { ar: '  أولاً   ', en: 'First' },
      { ar: '', en: '<b>Third</b>' },
      { ar: '', en: 'Second\nline' },
    ]);
    expect(host.textContent).toContain(en('steps.saved'));
    // Shown as text, back in the read view.
    expect(stepCards()).toHaveLength(0);
    expect(readSteps().some((x) => x.includes('<b>Third</b>'))).toBe(true);
    expect(host.querySelector('.step-card b b')).toBeNull();
    expect(host.textContent).not.toContain(en('steps.appCaption'));
  });

  it('blocks Save with the message when a step is too long, empty, or there are too many', async () => {
    const f = fakeRepo(gymMedia(), { customExercises: vi.fn(() => Promise.resolve(ok([OWN]))) });
    await mount(<ExercisePage gym={gym} exerciseId="ex-lq3k9a" media={f.repo} sections={noSections.repo} cloudName={null} online />);
    await click(byLabel(en('steps.edit')));
    await click(byLabel(en('steps.add')));
    expect(byLabel(en('steps.save')).disabled).toBe(true);
    await typeArea(area('en', 1), 'x'.repeat(301));
    expect(m('[role="alert"]').textContent).toContain(en('steps.tooLong', { max: 300 }));
    expect(byLabel(en('steps.save')).disabled).toBe(true);
    await typeArea(area('en', 1), '   ');
    expect(host.textContent).toContain(en('steps.emptyStep'));
    expect(byLabel(en('steps.save')).disabled).toBe(true);
    await typeArea(area('en', 1), 'ok');
    expect(byLabel(en('steps.save')).disabled).toBe(false);
    for (let i = 0; i < 7; i++) await click(byLabel(en('steps.add')));
    expect(stepCards()).toHaveLength(8);
    expect(byLabel(en('steps.add')).disabled).toBe(true);
    expect(host.textContent).toContain(en('steps.max', { max: 8 }));
    expect(f.saveSteps).not.toHaveBeenCalled();
  });

  it('"Use the app\'s steps" asks first, then saves an empty list', async () => {
    const f = fakeRepo(gymMedia([], [], ['abs']), { steps: vi.fn(() => Promise.resolve(ok([{ ar: '', en: 'Mine' }]))) });
    await mount(<ExercisePage gym={gym} exerciseId="abs" media={f.repo} sections={noSections.repo} cloudName={null} online />);
    await click(byLabel(en('steps.useApp')));
    expect(host.textContent).toContain(en('steps.useAppTitle'));
    await click(byLabel(en('steps.cancel')));
    expect(f.saveSteps).not.toHaveBeenCalled();
    await click(byLabel(en('steps.useApp')));
    await click(all('.btn.danger').find((b) => b.textContent === en('steps.useApp') && b.closest('[role="dialog"]')) as HTMLElement);
    expect(f.saveSteps).toHaveBeenCalledWith(GYM_ID, 'abs', []);
    expect(host.textContent).toContain(en('steps.removed'));
    expect(host.textContent).toContain(en('steps.appCaption'));
  });

  it('a refused save keeps the draft with a fixed message, never the server text', async () => {
    const saveSteps = vi.fn(() => Promise.resolve(failed({ kind: 'forbidden', reason: '<b>server said no</b>' })));
    const f = fakeRepo(gymMedia(), { saveSteps });
    await mount(<ExercisePage gym={gym} exerciseId="abs" media={f.repo} sections={noSections.repo} cloudName={null} online />);
    await click(byLabel(en('steps.editOwn')));
    await typeArea(area('en', 1), 'Changed');
    await click(byLabel(en('steps.save')));
    expect(m('[role="alert"]:not(:empty)').textContent).toContain(en('media.errForbidden'));
    expect(host.textContent).not.toContain('server said no');
    expect(area('en', 1).value).toBe('Changed');
    expect(byLabel(en('steps.save')).disabled).toBe(false);
  });

  it('offline: Save is disabled with the reason', async () => {
    const f = fakeRepo();
    await mount(<ExercisePage gym={gym} exerciseId="abs" media={f.repo} sections={noSections.repo} cloudName={null} online={false} />);
    await click(byLabel(en('steps.editOwn')));
    await typeArea(area('en', 1), 'Changed');
    expect(byLabel(en('steps.save')).disabled).toBe(true);
    expect(host.textContent).toContain(en('pic.offlineHint'));
  });

  it('the leave guard covers unsaved steps', async () => {
    const f = fakeRepo();
    const add = vi.spyOn(window, 'addEventListener');
    await mount(<ExercisePage gym={gym} exerciseId="abs" media={f.repo} sections={noSections.repo} cloudName={null} online />);
    expect(add.mock.calls.some((c) => c[0] === 'beforeunload')).toBe(false);
    await click(byLabel(en('steps.editOwn')));
    await typeArea(area('en', 1), 'Changed');
    expect(add.mock.calls.some((c) => c[0] === 'beforeunload')).toBe(true);
  });

  it('works in Arabic: right-to-left Arabic box, left-to-right English box, Arabic labels', async () => {
    const f = fakeRepo();
    await mount(<ExercisePage gym={gym} exerciseId="abs" media={f.repo} sections={noSections.repo} cloudName={null} online />, 'ar');
    expect(host.textContent).toContain(translate('ar', 'steps.appCaption'));
    await click(byLabel(translate('ar', 'steps.editOwn')));
    expect(area('ar', 1).getAttribute('dir')).toBe('rtl');
    expect(area('en', 1).getAttribute('dir')).toBe('ltr');
    expect(area('ar', 1).maxLength).toBe(300);
    expect(host.textContent).toContain(translate('ar', 'steps.label', { n: 1 }));
  });
});

describe('ExercisesPage: steps badge', () => {
  it('marks the exercises with the gym\'s own steps', async () => {
    const f = fakeRepo(gymMedia([], [], ['leg_press']));
    await mount(<ExercisesPage gym={gym} media={f.repo} sections={noSections.repo} cloudName={null} />);
    const badges = all('.ex-row').filter((r) => r.textContent.includes(en('ex.stepsYours')));
    expect(badges).toHaveLength(1);
    expect(badges[0]?.textContent).toContain('Leg Press');
    expect(m('.ex-row .badge.keep:last-of-type')).toBeTruthy();
  });
});

// -------------------------------------------------------------- upload ----

const CLOUD = 'azm-media';
const prepared: PrepareResult = { ok: true, picture: { blob: new Blob(['x'], { type: 'image/webp' }), width: 1600, height: 900, type: 'image/webp' } };
const imageFile = () => new File(['x'], 'photo.jpg', { type: 'image/jpeg' });

async function mountUpload(f: ReturnType<typeof fakeRepo>, opts: { exercise?: string; online?: boolean; lang?: Lang; cloud?: string | null } = {}) {
  await mount(
    <ExercisePage gym={gym} exerciseId={opts.exercise ?? 'flat_db_press'} media={f.repo} sections={noSections.repo} cloudName={opts.cloud === undefined ? CLOUD : opts.cloud} online={opts.online ?? true} />,
    opts.lang ?? 'en',
  );
}
async function choose(file: File) {
  const input = m<HTMLInputElement>('input[type="file"]');
  Object.defineProperty(input, 'files', { value: [file], configurable: true });
  await act(() => { input.dispatchEvent(new Event('change', { bubbles: true })); });
  await flush();
}
const tile = () => m<HTMLButtonElement>('.up-tile');
const noteText = () => m('.up .live-slot').textContent;

describe('ExercisePage: upload your own picture', () => {
  beforeEach(() => {
    vi.mocked(prepareUpload).mockReset();
    vi.mocked(prepareUpload).mockResolvedValue(prepared);
  });

  it('has no upload and no tabs without a picture cloud', async () => {
    await mountUpload(fakeRepo(), { cloud: null });
    expect(all('.up-tile')).toHaveLength(0);
    expect(all('[role="tab"]')).toHaveLength(0);
    expect(all('button')).toContainEqual(expect.objectContaining({ textContent: expect.stringContaining(en('piclib.open')) as string }));
  });

  it('the tile is a real button that opens a file input with the allowed types, plus the two hints', async () => {
    await mountUpload(fakeRepo());
    expect(tile().tagName).toBe('BUTTON');
    expect(tile().textContent).toContain(en('up.tile'));
    const input = m<HTMLInputElement>('input[type="file"]');
    expect(input.accept).toBe('image/jpeg,image/png,image/webp,image/gif,image/heic,image/heif');
    const click = vi.spyOn(input, 'click');
    await act(() => { tile().click(); });
    expect(click).toHaveBeenCalled();
    expect(m('.up').textContent).toContain(en('up.pasteHint'));
    expect(m('.up').textContent).toContain(en('up.faceHint'));
  });

  it('picks, previews with Rotate, uploads, and the picture joins the list as cover (Save is still pressed)', async () => {
    const f = fakeRepo();
    await mountUpload(f);
    await choose(imageFile());
    expect(prepareUpload).toHaveBeenCalledWith(expect.any(File), 0);
    expect(all('.up-tile')).toHaveLength(0);
    expect(m('.up-preview canvas').getAttribute('aria-label')).toBe(en('up.previewLabel'));
    await click(byLabel(en('up.rotate')));
    expect(prepareUpload).toHaveBeenLastCalledWith(expect.any(File), 1);
    await click(byLabel(en('up.rotate')));
    expect(prepareUpload).toHaveBeenLastCalledWith(expect.any(File), 2);
    await click(byLabel(en('up.upload')));
    expect(f.uploadPicture).toHaveBeenCalledWith(GYM_ID, (prepared as { picture: { blob: Blob } }).picture.blob);
    expect(chosen()).toEqual([UP_PUBLIC]);
    expect(all('.pic-badge')[0]?.textContent).toBe(en('pic.cover'));
    expect(m('.pic-card img').getAttribute('src')).toBe(`https://res.cloudinary.com/${CLOUD}/image/upload/c_limit,w_640,f_webp,q_auto/${UP_PUBLIC}`);
    expect(noteText()).toContain(en('up.added'));
    expect(f.savePictures).not.toHaveBeenCalled();
    expect(host.textContent).toContain(en('pic.save'));
    // The tile is back, with focus.
    expect(document.activeElement).toBe(tile());
    await click(byLabel(en('pic.save')));
    expect(f.savePictures).toHaveBeenCalledWith(GYM_ID, 'flat_db_press', [UP_PUBLIC]);
  });

  it('cancel drops the preview and sends nothing', async () => {
    const f = fakeRepo();
    await mountUpload(f);
    await choose(imageFile());
    await click(byLabel(en('up.cancel')));
    expect(all('.up-preview')).toHaveLength(0);
    expect(f.uploadPicture).not.toHaveBeenCalled();
    expect(document.activeElement).toBe(tile());
  });

  it('shows a busy state while uploading and blocks a second press', async () => {
    let finish: (r: Result<UploadedPicture>) => void = () => undefined;
    const uploadPicture = vi.fn(() => new Promise<Result<UploadedPicture>>((resolve) => { finish = resolve; }));
    const f = fakeRepo(gymMedia(), { uploadPicture });
    await mountUpload(f);
    await choose(imageFile());
    await click(byLabel(en('up.upload')));
    expect(m('.up-preview').getAttribute('aria-busy')).toBe('true');
    expect(byLabel(en('up.uploading')).disabled).toBe(true);
    expect(byLabel(en('up.rotate')).disabled).toBe(true);
    await act(() => { finish(ok({ id: UP_ID, publicId: UP_PUBLIC, width: 1, height: 1 })); });
    await flush();
    expect(uploadPicture).toHaveBeenCalledTimes(1);
    expect(chosen()).toEqual([UP_PUBLIC]);
  });

  it('with a full list the picture stays on the shelf only, and says so', async () => {
    const six = [1, 2, 3, 4, 5, 6].map((n) => pid(n));
    const f = fakeRepo(gymMedia([['abs', six]]));
    await mountUpload(f, { exercise: 'abs' });
    await choose(imageFile());
    await click(byLabel(en('up.upload')));
    expect(f.uploadPicture).toHaveBeenCalled();
    expect(chosen()).toEqual(six);
    expect(noteText()).toContain(en('up.addedShelfOnly'));
  });

  it.each([
    ['unsupported_type', { kind: 'invalid', reason: 'unsupported_type' }, 'up.errType'],
    ['too_large', { kind: 'invalid', reason: 'too_large' }, 'up.errTooLarge'],
    ['shelf_full', { kind: 'conflict', reason: 'shelf_full' }, 'up.errShelfFull'],
    ['too_many_uploads', { kind: 'rate_limited', reason: 'too_many_uploads' }, 'up.errToday'],
    ['forbidden', { kind: 'forbidden' }, 'media.errForbidden'],
    ['upload_failed', { kind: 'server', reason: 'upload_failed' }, 'up.errFailed'],
    ['bad_request', { kind: 'invalid', reason: 'bad_request' }, 'media.errInvalid'],
    ['offline', { kind: 'offline' }, 'up.errOffline'],
  ] as const)('a refusal (%s) shows its own fixed message and keeps the preview to retry', async (_name, failure, key) => {
    const uploadPicture = vi.fn(() => Promise.resolve(failed<UploadedPicture>(failure as Failure)));
    const f = fakeRepo(gymMedia(), { uploadPicture });
    await mountUpload(f);
    await choose(imageFile());
    await click(byLabel(en('up.upload')));
    expect(m('.up [role="alert"]').textContent).toContain(en(key, { max: key === 'up.errToday' ? 50 : 100 }));
    expect(all('.up-preview')).toHaveLength(1);
    expect(chosen()).toEqual([]);
  });

  it.each([
    ['unsupported_type', 'up.errType'],
    ['too_large', 'up.errTooLarge'],
    ['cannot_decode', 'up.errDecode'],
  ] as const)('a picture that cannot be prepared (%s) is refused before any request', async (problem, key) => {
    vi.mocked(prepareUpload).mockResolvedValue({ ok: false, problem });
    const f = fakeRepo();
    await mountUpload(f);
    await choose(imageFile());
    expect(m('.up [role="alert"]').textContent).toContain(en(key));
    expect(all('.up-preview')).toHaveLength(0);
    expect(f.uploadPicture).not.toHaveBeenCalled();
  });

  it('when uploads are off the tile goes away quietly', async () => {
    const uploadPicture = vi.fn(() => Promise.resolve(failed<UploadedPicture>({ kind: 'server', reason: 'uploads_off' })));
    const f = fakeRepo(gymMedia(), { uploadPicture });
    await mountUpload(f);
    await choose(imageFile());
    await click(byLabel(en('up.upload')));
    expect(all('.up-tile')).toHaveLength(0);
    expect(all('.up-preview')).toHaveLength(0);
    expect(all('.up [role="alert"]')).toHaveLength(0);
    expect(m('.up').textContent).toContain(en('up.off'));
  });

  it('offline: the tile is disabled and says why', async () => {
    await mountUpload(fakeRepo(), { online: false });
    expect(tile().disabled).toBe(true);
    expect(m('.up').textContent).toContain(en('up.offline'));
  });

  const clipboard = (files: File[], text = '') => {
    const event = new Event('paste', { bubbles: true, cancelable: true });
    Object.defineProperty(event, 'clipboardData', { value: { files, getData: () => text } });
    return event;
  };

  it('pasting an image anywhere on the page starts the upload flow', async () => {
    const f = fakeRepo();
    await mountUpload(f);
    const event = clipboard([new File(['x'], 'image.png', { type: 'image/png' })]);
    await act(() => { document.body.dispatchEvent(event); });
    await flush();
    expect(event.defaultPrevented).toBe(true);
    expect(prepareUpload).toHaveBeenCalledWith(expect.any(File), 0);
    expect(all('.up-preview')).toHaveLength(1);
  });

  it('a paste with no image, or text going into the search box, is left alone', async () => {
    await mountUpload(fakeRepo());
    const text = clipboard([]);
    await act(() => { document.body.dispatchEvent(text); });
    expect(text.defaultPrevented).toBe(false);
    const box = clipboard([new File(['x'], 'a.png', { type: 'image/png' })], 'flat dumbbell');
    await click(byLabel(en('piclib.open')));
    await act(() => { m('#piclib-search').dispatchEvent(box); });
    expect(box.defaultPrevented).toBe(false);
    expect(prepareUpload).not.toHaveBeenCalled();
  });

  it('dropping a picture on the tile starts the flow; dropping something else says it is not a picture', async () => {
    await mountUpload(fakeRepo());
    const drop = (files: File[]) => {
      const event = new Event('drop', { bubbles: true, cancelable: true });
      Object.defineProperty(event, 'dataTransfer', { value: { files } });
      return event;
    };
    await act(() => { tile().dispatchEvent(new Event('dragover', { bubbles: true, cancelable: true })); });
    expect(tile().className).toContain('over');
    await act(() => { tile().dispatchEvent(drop([])); });
    expect(m('.up [role="alert"]').textContent).toContain(en('up.errType'));
    expect(prepareUpload).not.toHaveBeenCalled();
    await act(() => { tile().dispatchEvent(drop([imageFile()])); });
    await flush();
    expect(prepareUpload).toHaveBeenCalledTimes(1);
    expect(all('.up-preview')).toHaveLength(1);
  });
});

describe('ExercisePage: your pictures (the shelf)', () => {
  const tabs = () => all('[role="tab"]');
  const openShelf = () => click(byLabel(en('pic.tabShelf')));

  it('has an accessible tablist: Library first and selected, Your pictures second', async () => {
    await mountUpload(fakeRepo());
    expect(m('[role="tablist"]').getAttribute('aria-label')).toBe(en('pic.tabsLabel'));
    expect(tabs().map((t) => [t.textContent, t.getAttribute('aria-selected')])).toEqual([[en('pic.tabLibrary'), 'true'], [en('pic.tabShelf'), 'false']]);
    expect(m('[role="tabpanel"]').getAttribute('aria-labelledby')).toBe('pic-tab-library');
    expect(byLabel(en('piclib.open'))).toBeTruthy();
    await openShelf();
    expect(tabs().map((t) => t.getAttribute('aria-selected'))).toEqual(['false', 'true']);
    expect(m('[role="tabpanel"]').getAttribute('aria-labelledby')).toBe('pic-tab-shelf');
    expect(all('button').some((b) => b.textContent.includes(en('piclib.open')))).toBe(false);
    // Arrow keys move between the tabs.
    await act(() => { tabs()[1]?.dispatchEvent(new KeyboardEvent('keydown', { key: 'ArrowLeft', bubbles: true, cancelable: true })); });
    expect(tabs()[0]?.getAttribute('aria-selected')).toBe('true');
    expect(document.activeElement).toBe(tabs()[0]);
  });

  it('lists the shelf newest first with the count and "used by"; add puts it in the list', async () => {
    const f = fakeRepo(gymMedia(), { listShelf: vi.fn(() => Promise.resolve(ok([shelfPic(UP_ID, 2), shelfPic(SHELF_2, 0)]))) });
    await mountUpload(f);
    await openShelf();
    expect(f.listShelf).toHaveBeenCalledWith(GYM_ID);
    expect(m('.shelf').textContent).toContain(en('up.shelfCount', { count: 2, max: 100 }));
    const cards = all('.shelf .pic-card');
    expect(cards.map((c) => c.dataset.shelf)).toEqual([UP_ID, SHELF_2]);
    expect(cards[0]?.textContent).toContain(en('up.usedBy', { n: 2 }));
    expect(cards[1]?.textContent).toContain(en('up.unused'));
    await click(byLabel(en('up.addToListLabel', { n: 2 })));
    expect(chosen()).toEqual([`gym-pictures/${SHELF_2}`]);
    // Already in the list: the button says so and is off.
    const inList = all('.shelf .pic-card')[1]?.querySelector('button.btn');
    expect(inList?.textContent).toContain(en('up.inList'));
    expect((inList as HTMLButtonElement).disabled).toBe(true);
  });

  it('with a full list, add is off with the reason', async () => {
    const six = [1, 2, 3, 4, 5, 6].map((n) => pid(n));
    const f = fakeRepo(gymMedia([['abs', six]]), { listShelf: vi.fn(() => Promise.resolve(ok([shelfPic(UP_ID, 0)]))) });
    await mountUpload(f, { exercise: 'abs' });
    await openShelf();
    const add = m<HTMLButtonElement>('.shelf .pic-card button.btn');
    expect(add.disabled).toBe(true);
    expect(add.textContent).toContain(en('up.listFull'));
  });

  it('deleting asks first and says how many exercises use the picture, then removes it everywhere', async () => {
    const f = fakeRepo(gymMedia([['flat_db_press', [UP_PUBLIC, pid(55)]]]), { listShelf: vi.fn(() => Promise.resolve(ok([shelfPic(UP_ID, 3), shelfPic(SHELF_2, 0)]))) });
    await mountUpload(f);
    expect(chosen()).toEqual([UP_PUBLIC, pid(55)]);
    await openShelf();
    await click(byLabel(en('up.delete', { n: 1 })));
    const dialog = m('[role="dialog"]');
    expect(dialog.textContent).toContain(en('up.deleteTitle'));
    expect(dialog.textContent).toContain(en('up.deleteBodyUsed', { n: 3 }));
    expect(f.deletePicture).not.toHaveBeenCalled();
    await click(byLabel(en('up.deleteAction')));
    expect(f.deletePicture).toHaveBeenCalledWith(UP_ID);
    expect(all('.shelf .pic-card').map((c) => c.dataset.shelf)).toEqual([SHELF_2]);
    expect(chosen()).toEqual([pid(55)]);
    expect(m('.shelf .live-slot').textContent).toContain(en('up.deleted'));
    // The saved list lost it too (the database cascades), so nothing is left to save.
    expect(byLabel(en('pic.save')).disabled).toBe(true);
  });

  it('an unused picture is deleted with the short question; cancel keeps it', async () => {
    const f = fakeRepo(gymMedia(), { listShelf: vi.fn(() => Promise.resolve(ok([shelfPic(UP_ID, 0)]))) });
    await mountUpload(f);
    await openShelf();
    await click(byLabel(en('up.delete', { n: 1 })));
    expect(m('[role="dialog"]').textContent).toContain(en('up.deleteBody'));
    await click(byLabel(en('name.cancel')));
    expect(all('[role="dialog"]')).toHaveLength(0);
    expect(f.deletePicture).not.toHaveBeenCalled();
    expect(all('.shelf .pic-card')).toHaveLength(1);
  });

  it('a refused delete keeps the picture and shows the fixed message', async () => {
    const deletePicture = vi.fn(() => Promise.resolve(failed({ kind: 'forbidden' })));
    const f = fakeRepo(gymMedia(), { deletePicture, listShelf: vi.fn(() => Promise.resolve(ok([shelfPic(UP_ID, 0)]))) });
    await mountUpload(f);
    await openShelf();
    await click(byLabel(en('up.delete', { n: 1 })));
    await click(byLabel(en('up.deleteAction')));
    expect(m('.shelf [role="alert"]').textContent).toContain(en('media.errForbidden'));
    expect(all('.shelf .pic-card')).toHaveLength(1);
  });

  it('states: empty, error with retry, offline', async () => {
    const listShelf = vi.fn().mockResolvedValueOnce(failed({ kind: 'server' })).mockResolvedValueOnce(ok([]));
    const f = fakeRepo(gymMedia(), { listShelf });
    await mountUpload(f);
    await openShelf();
    expect(host.textContent).toContain(en('state.errorTitle'));
    await click(byLabel(en('state.retry')));
    expect(host.textContent).toContain(en('up.shelfEmptyTitle'));
    expect(host.textContent).toContain(en('up.shelfCount', { count: 0, max: 100 }));

    await act(() => { render(null, host); });
    const g = fakeRepo(gymMedia(), { listShelf: vi.fn(() => Promise.resolve(ok([shelfPic(UP_ID, 0)]))) });
    await mountUpload(g, { online: false });
    await openShelf();
    expect(host.textContent).toContain(en('up.shelfOffline'));
    expect(byLabel(en('up.delete', { n: 1 })).disabled).toBe(true);
  });

  it('the shelf reloads after an upload while it is open', async () => {
    const listShelf = vi.fn().mockResolvedValueOnce(ok([])).mockResolvedValueOnce(ok([shelfPic(UP_ID, 0)]));
    const f = fakeRepo(gymMedia(), { listShelf });
    await mountUpload(f);
    await openShelf();
    expect(all('.shelf .pic-card')).toHaveLength(0);
    await choose(imageFile());
    await click(byLabel(en('up.upload')));
    expect(listShelf).toHaveBeenCalledTimes(2);
    expect(all('.shelf .pic-card')).toHaveLength(1);
  });

  it('works in Arabic: Arabic tabs, tile, counts and plural "used by"', async () => {
    const f = fakeRepo(gymMedia(), { listShelf: vi.fn(() => Promise.resolve(ok([shelfPic(UP_ID, 2), shelfPic(SHELF_2, 4)]))) });
    await mountUpload(f, { lang: 'ar' });
    expect(tile().textContent).toContain(translate('ar', 'up.tile'));
    expect(m('.up').textContent).toContain(translate('ar', 'up.faceHint'));
    expect(tabs().map((t) => t.textContent)).toEqual([translate('ar', 'pic.tabLibrary'), translate('ar', 'pic.tabShelf')]);
    await click(byLabel(translate('ar', 'pic.tabShelf')));
    const cards = all('.shelf .pic-card');
    expect(cards[0]?.textContent).toContain('مستخدمة في تمرينين');
    expect(cards[1]?.textContent).toContain('مستخدمة في 4 تمارين');
    expect(m('.shelf').textContent).toContain(translate('ar', 'up.shelfCount', { count: 2, max: 100 }));
  });
});

describe('save failure messages', () => {
  it('are fixed keys of both languages', async () => {
    const { saveFailureKey } = await import('../src/exercises/useGymMedia');
    const kinds: Failure[] = [{ kind: 'offline' }, { kind: 'forbidden' }, { kind: 'session_ended' }, { kind: 'rate_limited' }, { kind: 'conflict' }, { kind: 'conflict', reason: 'too_many_videos_in_gym' }, { kind: 'conflict', reason: 'too_many_steps_in_gym' }, { kind: 'conflict', reason: 'too_many_steps' }, { kind: 'invalid' }, { kind: 'server' }];
    for (const k of kinds) {
      const key = saveFailureKey(k);
      expect(translate('en', key)).not.toBe(key);
      expect(translate('ar', key)).not.toBe(key);
    }
  });
});
