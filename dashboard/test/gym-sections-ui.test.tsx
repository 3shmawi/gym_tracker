import type { ComponentChildren } from 'preact';
import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Failure } from '../src/core/failure';
import type { Lang } from '../src/core/prefs';
import { failed, ok } from '../src/core/result';
import type { MediaRepository } from '../src/exercises/media';
import type { GymMedia } from '../src/exercises/types';
import type { ManagedGym } from '../src/gyms/gyms';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import { I18nContext, makeI18n, translate, type MessageKey } from '../src/i18n';
import { ExercisePage } from '../src/pages/ExercisePage';
import { ExerciseSectionsPage } from '../src/pages/ExerciseSectionsPage';
import { ExercisesPage } from '../src/pages/ExercisesPage';
import { ExercisePicker } from '../src/ui/PlanDialogs';
import { fakeSections, gymEx, placement, sampleData, SEC, section } from './fakeSections';

const GYM_ID = 'b0000000-0000-4000-8000-000000000001';
const gym: ManagedGym = { id: GYM_ID, name: 'Power Gym', role: 'captain', permissions: ALL_PERMISSIONS, allTrainees: true, logoPath: null, historyAfterEnd: 'readable', brandColor: null, kind: 'gym', memberCount: 5 };
const noPermission: ManagedGym = { ...gym, permissions: new Set(['members_view']) };
const en = (key: MessageKey, params?: Record<string, string | number>) => translate('en', key, params);

const emptyMedia = (): GymMedia => ({ pictures: new Map(), videos: new Map(), steps: new Set() });
function fakeMedia() {
  const repo = {
    load: vi.fn(() => Promise.resolve(ok(emptyMedia()))),
    catalog: vi.fn(() => Promise.resolve(ok([]))),
    describe: vi.fn(() => Promise.resolve(ok([]))),
    savePictures: vi.fn(() => Promise.resolve(ok(undefined))),
    saveVideo: vi.fn(() => Promise.resolve(ok(undefined))),
    removeVideo: vi.fn(() => Promise.resolve(ok(undefined))),
    steps: vi.fn(() => Promise.resolve(ok([]))),
    saveSteps: vi.fn(() => Promise.resolve(ok(undefined))),
    customExercises: vi.fn(() => Promise.resolve(ok([]))),
  };
  return repo as unknown as MediaRepository;
}

let host: HTMLElement;
beforeEach(() => {
  host = document.createElement('div');
  document.body.appendChild(host);
  window.history.replaceState(null, '', '/');
});
afterEach(async () => {
  await act(() => { render(null, host); });
  host.remove();
  vi.restoreAllMocks();
});

const flush = () => act(async () => { for (let i = 0; i < 6; i++) await Promise.resolve(); });
async function mount(node: ComponentChildren, lang: Lang = 'en') {
  await act(() => { render(<I18nContext.Provider value={makeI18n(lang)}>{node}</I18nContext.Provider>, host); });
  await flush();
}
const all = (selector: string) => [...host.querySelectorAll<HTMLElement>(selector)];
// eslint-disable-next-line @typescript-eslint/no-unnecessary-type-parameters
function q<T extends Element>(selector: string): T {
  const el = host.querySelector<T>(selector);
  if (!el) throw new Error(`missing ${selector}`);
  return el;
}
function button(label: string): HTMLButtonElement {
  const found = [...host.querySelectorAll('button')].find((b) => b.getAttribute('aria-label') === label || b.textContent.trim() === label);
  if (!found) throw new Error(`no button ${label}`);
  return found;
}
const has = (label: string) => [...host.querySelectorAll('button, a')].some((b) => b.getAttribute('aria-label') === label || b.textContent.trim() === label);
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
async function choose(el: HTMLSelectElement, value: string) {
  await act(() => {
    el.value = value;
    el.dispatchEvent(new Event('change', { bubbles: true }));
  });
}
const titles = () => all('.ex-sec-title').map((h) => h.textContent);
const rowNames = (scope: ParentNode = host) => [...scope.querySelectorAll('.ex-row b')].map((b) => b.textContent);

// ------------------------------------------------------- manage sections ----

describe('ExerciseSectionsPage', () => {
  const mountPage = (f = fakeSections(sampleData()), over: { online?: boolean; gym?: ManagedGym } = {}) =>
    mount(<ExerciseSectionsPage gym={over.gym ?? gym} sections={f.repo} online={over.online ?? true} />);

  it('lists the sections with their sub-sections', async () => {
    await mountPage();
    expect(all('.sec-list > li')).toHaveLength(3);
    expect(host.textContent).toContain('Warm-up');
    expect(host.textContent).toContain('Cardio');
    expect(host.textContent).toContain(en('gs.count', { count: 4, max: 50 }));
  });

  it('shows the empty state when there are no sections', async () => {
    await mountPage(fakeSections());
    expect(host.textContent).toContain(en('gs.emptyTitle'));
    expect(has(en('gs.add'))).toBe(true);
  });

  it('shows an error with a retry when the load fails', async () => {
    let fail = true;
    const f = fakeSections(sampleData(), { load: vi.fn(() => Promise.resolve(fail ? failed({ kind: 'server' }) : ok(sampleData()))) });
    await mountPage(f);
    expect(host.textContent).toContain(en('state.errorTitle'));
    fail = false;
    await click(button(en('state.retry')));
    expect(host.textContent).toContain('Warm-up');
  });

  it('disables every change while offline', async () => {
    await mountPage(fakeSections(sampleData()), { online: false });
    expect(button(en('gs.add')).disabled).toBe(true);
    expect(button(en('gs.deleteName', { name: 'Warm-up' })).disabled).toBe(true);
    expect(button(en('gs.moveUp', { name: 'Glutes' })).disabled).toBe(true);
    expect(host.textContent).toContain(en('plan.offlineHint'));
  });

  it('is not found without the permission', async () => {
    await mountPage(fakeSections(sampleData()), { gym: noPermission });
    expect(host.textContent).toContain(en('state.notFoundTitle'));
    expect(has(en('gs.add'))).toBe(false);
  });

  it('adds a section after the last one, with both names', async () => {
    const f = fakeSections(sampleData());
    await mountPage(f);
    await click(button(en('gs.add')));
    await type(q<HTMLInputElement>('#name-ar'), 'سلم');
    await type(q<HTMLInputElement>('#name-en'), 'Stretching');
    await click(button(en('name.save')));
    expect(f.addSection).toHaveBeenCalledWith(GYM_ID, null, { ar: 'سلم', en: 'Stretching' }, 4);
    expect(f.load).toHaveBeenCalledTimes(2);
    expect(host.querySelector('.scrim')).toBeNull();
    expect(host.textContent).toContain(en('gs.saved'));
  });

  it('one language is enough: it fills the other', async () => {
    const f = fakeSections(sampleData());
    await mountPage(f);
    await click(button(en('gs.add')));
    await type(q<HTMLInputElement>('#name-en'), 'Mobility');
    await click(button(en('name.save')));
    expect(f.addSection).toHaveBeenCalledWith(GYM_ID, null, { ar: 'Mobility', en: 'Mobility' }, 4);
  });

  it('refuses an empty or too long name in the dialog', async () => {
    const f = fakeSections(sampleData());
    await mountPage(f);
    await click(button(en('gs.add')));
    await click(button(en('name.save')));
    expect(f.addSection).not.toHaveBeenCalled();
    expect(host.textContent).toContain(en('name.empty'));
    await type(q<HTMLInputElement>('#name-en'), 'x'.repeat(41));
    expect(button(en('name.save')).disabled).toBe(true);
    expect(host.textContent).toContain(en('name.tooLong'));
  });

  it('renders hostile names as text', async () => {
    const data = sampleData();
    data.sections.push(section('51000000-0000-4000-8000-000000000009', null, '<img src=x onerror=alert(1)>', "'; drop table x; --", 4));
    await mountPage(fakeSections(data));
    expect(host.querySelector('img')).toBeNull();
    expect(host.textContent).toContain('<img src=x onerror=alert(1)>');
  });

  it('adds a sub-section to one section', async () => {
    const f = fakeSections(sampleData());
    await mountPage(f);
    await click(button(en('gs.addSubTo', { name: 'Warm-up' })));
    await type(q<HTMLInputElement>('#name-en'), 'Mobility');
    await click(button(en('name.save')));
    expect(f.addSection).toHaveBeenCalledWith(GYM_ID, SEC.warm, { ar: 'Mobility', en: 'Mobility' }, 2);
  });

  it('renames with both names prefilled', async () => {
    const f = fakeSections(sampleData());
    await mountPage(f);
    await click(button(en('gs.renameName', { name: 'Glutes' })));
    expect(q<HTMLInputElement>('#name-en').value).toBe('Glutes');
    expect(q<HTMLInputElement>('#name-ar').value).toBe('مؤخرة');
    await type(q<HTMLInputElement>('#name-en'), 'Glutes & hips');
    await click(button(en('name.save')));
    expect(f.renameSection).toHaveBeenCalledWith(GYM_ID, SEC.glutes, { ar: 'مؤخرة', en: 'Glutes & hips' });
  });

  it('moves a section up or down among its siblings; the ends cannot move', async () => {
    const f = fakeSections(sampleData());
    await mountPage(f);
    expect(button(en('gs.moveUp', { name: 'Warm-up' })).disabled).toBe(true);
    expect(button(en('gs.moveDown', { name: 'Empty one' })).disabled).toBe(true);
    await click(button(en('gs.moveUp', { name: 'Glutes' })));
    expect(f.moveSection).toHaveBeenCalledWith(GYM_ID, SEC.glutes, 'up', expect.arrayContaining([expect.objectContaining({ id: SEC.warm }), expect.objectContaining({ id: SEC.glutes }), expect.objectContaining({ id: SEC.empty })]));
    await click(button(en('gs.moveDown', { name: 'Warm-up' })));
    expect(f.moveSection).toHaveBeenLastCalledWith(GYM_ID, SEC.warm, 'down', expect.any(Array));
  });

  it('deletes an empty section after a confirmation', async () => {
    const f = fakeSections(sampleData());
    await mountPage(f);
    await click(button(en('gs.deleteName', { name: 'Empty one' })));
    expect(host.textContent).toContain(en('gs.deleteTitle', { name: 'Empty one' }));
    await click(button(en('name.cancel')));
    expect(f.deleteSection).not.toHaveBeenCalled();
    await click(button(en('gs.deleteName', { name: 'Empty one' })));
    await click(all('.dialog button.danger')[0] as HTMLElement);
    expect(f.deleteSection).toHaveBeenCalledWith(GYM_ID, SEC.empty);
  });

  it('says to empty a section that is not empty', async () => {
    const f = fakeSections(sampleData(), { deleteSection: vi.fn(() => Promise.resolve(failed({ kind: 'invalid', reason: 'section_not_empty' } satisfies Failure))) });
    await mountPage(f);
    await click(button(en('gs.deleteName', { name: 'Warm-up' })));
    await click(all('.dialog button.danger')[0] as HTMLElement);
    expect(host.textContent).toContain('Empty the section first: move its exercises and sub-sections out.');
    expect(f.load).toHaveBeenCalledTimes(1);
  });

  it('shows a fixed message for a failed save, never the server text', async () => {
    const f = fakeSections(sampleData(), { addSection: vi.fn(() => Promise.resolve(failed({ kind: 'conflict', reason: 'too_many_sections' }))) });
    await mountPage(f);
    await click(button(en('gs.add')));
    await type(q<HTMLInputElement>('#name-en'), 'One more');
    await click(button(en('name.save')));
    expect(host.textContent).toContain(en('gs.limitSections'));
  });

  it('stops offering to add at 50 sections', async () => {
    const data = sampleData();
    for (let i = 0; i < 46; i++) data.sections.push(section(`51000000-0000-4000-8000-${String(100 + i).padStart(12, '0')}`, null, `S${String(i)}`, '', 10 + i));
    await mountPage(fakeSections(data));
    expect(button(en('gs.add')).disabled).toBe(true);
    expect(host.textContent).toContain(en('gs.limitSections'));
  });

  it('works in Arabic with the Arabic names first', async () => {
    await mount(<ExerciseSectionsPage gym={gym} sections={fakeSections(sampleData()).repo} online />, 'ar');
    expect(host.textContent).toContain('إحماء');
    expect(host.textContent).toContain(translate('ar', 'gs.add'));
  });
});

// ------------------------------------------------------- exercises page ----

describe('ExercisesPage with the gym\'s own sections', () => {
  const mountList = (f = fakeSections(sampleData()), over: { gym?: ManagedGym; lang?: Lang } = {}) =>
    mount(<ExercisesPage gym={over.gym ?? gym} media={fakeMedia()} sections={f.repo} cloudName={null} />, over.lang);

  it('shows the gym\'s sections first, then the built-in ones, with the new buttons', async () => {
    await mountList();
    expect(titles().slice(0, 4)).toEqual(['Warm-up', 'Glutes', 'Empty one', 'Chest']);
    expect(has(en('gs.newExercise'))).toBe(true);
    expect(has(en('gs.manage'))).toBe(true);
    const rowOf = all('.ex-row').find((r) => r.textContent.includes('Rowing machine'));
    expect(rowOf?.textContent).toContain(en('gs.gymBadge'));
    expect(rowOf?.getAttribute('href')).toBe(`/g/${GYM_ID}/exercises/gx_rowing01`);
    // A sub-section has its own heading; an empty gym section says so.
    expect(all('.ex-sub').map((h) => h.textContent)).toContain('Cardio');
    expect(all('details')[2]?.textContent).toContain(en('gs.sectionEmpty'));
  });

  it('counts the gym exercises in the summary', async () => {
    await mountList();
    expect(host.textContent).toContain(en('ex.summary', { shown: 45, total: 45, pictures: 0, videos: 0 }));
  });

  it('adds the gym\'s sections to the jump chips', async () => {
    await mountList();
    const chips = all('.chip').map((c) => c.textContent);
    expect(chips[0]).toContain('Warm-up');
    expect(chips.some((c) => c.includes('Glutes'))).toBe(true);
  });

  it('puts a moved library exercise into the gym section and a hidden one in a collapsed "Hidden"', async () => {
    const data = { ...sampleData(), placements: [placement('abs', SEC.glutes), placement('plank', null, true)] };
    await mountList(fakeSections(data));
    const glutes = all('details').find((d) => d.querySelector('.ex-sec-title')?.textContent === 'Glutes');
    expect(rowNames(glutes as HTMLElement)).toEqual(['Hip bridge', 'Abs']);
    const hidden = all('details').find((d) => d.querySelector('.ex-sec-title')?.textContent === en('gs.hidden')) as HTMLDetailsElement;
    expect(hidden.open).toBe(false);
    expect(rowNames(hidden)).toEqual(['Plank']);
    expect(titles()).not.toContain('Core');
  });

  it('shows gym sections that are empty only when nothing is searched or filtered', async () => {
    await mountList();
    expect(titles()).toContain('Empty one');
    await type(q<HTMLInputElement>('#exercise-search'), 'hip');
    expect(titles()).toEqual(['Glutes']);
    await type(q<HTMLInputElement>('#exercise-search'), '');
    await click([...host.querySelectorAll('.seg button')].find((b) => b.textContent.startsWith(en('ex.tabNoVideo'))) as HTMLElement);
    expect(titles()).not.toContain('Empty one');
  });

  it('finds a gym exercise by its Arabic name', async () => {
    await mountList();
    await type(q<HTMLInputElement>('#exercise-search'), 'Hip bridge ع');
    expect(rowNames()).toEqual(['Hip bridge']);
  });

  it('does not list an archived gym exercise', async () => {
    const data = sampleData();
    data.exercises.push(gymEx('gx_archived1', SEC.glutes, 'Old move', { archived: true }));
    await mountList(fakeSections(data));
    expect(host.textContent).not.toContain('Old move');
  });

  it('has no new buttons without the permission', async () => {
    await mountList(fakeSections(sampleData()), { gym: noPermission });
    expect(has(en('gs.newExercise'))).toBe(false);
    expect(has(en('gs.manage'))).toBe(false);
  });

  it('shows the phase 1 list with a small retry when the gym\'s sections fail', async () => {
    let fail = true;
    const f = fakeSections(sampleData(), { load: vi.fn(() => Promise.resolve(fail ? failed({ kind: 'server' }) : ok(sampleData()))) });
    await mountList(f);
    expect(all('.ex-row')).toHaveLength(43);
    expect(titles()[0]).toBe('Chest');
    expect(host.textContent).toContain(en('gs.loadFailed'));
    expect(button(en('gs.newExercise')).disabled).toBe(true);
    fail = false;
    await click(button(en('gs.retry')));
    expect(titles()[0]).toBe('Warm-up');
    expect(host.textContent).not.toContain(en('gs.loadFailed'));
  });

  it('puts the Arabic names of the gym\'s sections first in Arabic', async () => {
    await mountList(fakeSections(sampleData()), { lang: 'ar' });
    expect(titles().slice(0, 3)).toEqual(['إحماء', 'مؤخرة', 'فاضي']);
  });

  it('renders hostile gym names as text', async () => {
    const data = sampleData();
    data.exercises.push(gymEx('gx_hostile01', SEC.glutes, '<img src=x onerror=alert(1)>'));
    await mountList(fakeSections(data));
    expect(host.querySelector('.ex-row img:not([src*="/assets/exercises/"])')).toBeNull();
    expect(host.textContent).toContain('<img src=x onerror=alert(1)>');
  });
});

describe('New exercise', () => {
  const open = async (f = fakeSections(sampleData())) => {
    await mount(<ExercisesPage gym={gym} media={fakeMedia()} sections={f.repo} cloudName={null} />);
    await click(button(en('gs.newExercise')));
    return f;
  };

  it('offers the gym\'s sections (sub-sections indented) and the plan\'s defaults', async () => {
    await open();
    const select = q<HTMLSelectElement>('#newex-section');
    expect([...select.options].map((o) => o.textContent.trim())).toEqual([en('gs.pickSection'), 'Warm-up', 'Cardio', 'Glutes', 'Empty one']);
    expect([...select.options][2]?.textContent.startsWith(' ')).toBe(true);
    expect(q<HTMLSelectElement>('#newex-sets').value).toBe('3');
    expect(q<HTMLInputElement>('#newex-reps').value).toBe('12');
    expect(q<HTMLSelectElement>('#newex-rest').value).toBe('90');
    expect(q<HTMLSelectElement>('#newex-step').value).toBe('2.5');
    expect(q<HTMLSelectElement>('#newex-unit').value).toBe('kg');
    expect([...q<HTMLSelectElement>('#newex-unit').options].map((o) => o.value)).toEqual(['kg', 'plate', 'reps', 'seconds']);
  });

  it('saves, then opens the new exercise\'s page', async () => {
    const f = await open();
    await type(q<HTMLInputElement>('#newex-ar'), 'تمرين جديد');
    await type(q<HTMLInputElement>('#newex-en'), 'Sled push');
    await choose(q<HTMLSelectElement>('#newex-section'), SEC.cardio);
    await choose(q<HTMLSelectElement>('#newex-sets'), '4');
    await type(q<HTMLInputElement>('#newex-reps'), '20');
    await choose(q<HTMLSelectElement>('#newex-rest'), '60');
    await choose(q<HTMLSelectElement>('#newex-step'), '5');
    await choose(q<HTMLSelectElement>('#newex-unit'), 'plate');
    await click(button(en('gs.create')));
    expect(f.addExercise).toHaveBeenCalledTimes(1);
    const [gymId, input, sections, position] = f.addExercise.mock.calls[0] as unknown as [string, Record<string, unknown>, unknown[], number];
    expect(gymId).toBe(GYM_ID);
    expect(input).toEqual({ sectionId: SEC.cardio, name: { ar: 'تمرين جديد', en: 'Sled push' }, sets: 4, reps: 20, rest: 60, step: 5, unit: 'plate' });
    expect(sections).toHaveLength(4);
    expect(position).toBe(2);
    expect(window.location.pathname).toBe(`/g/${GYM_ID}/exercises/gx_new0001`);
  });

  it('asks for a name and a section before saving', async () => {
    const f = await open();
    await click(button(en('gs.create')));
    expect(f.addExercise).not.toHaveBeenCalled();
    expect(host.textContent).toContain(en('name.empty'));
    expect(host.textContent).toContain(en('gs.errSection'));
  });

  it('refuses hostile numbers and names without a request', async () => {
    const f = await open();
    await type(q<HTMLInputElement>('#newex-en'), 'x'.repeat(41));
    await choose(q<HTMLSelectElement>('#newex-section'), SEC.glutes);
    await click(button(en('gs.create')));
    expect(host.textContent).toContain(en('name.tooLong'));
    await type(q<HTMLInputElement>('#newex-en'), 'Fine');
    for (const bad of ['0', '101', '1.5', '', '-3', 'abc']) {
      await type(q<HTMLInputElement>('#newex-reps'), bad);
      await click(button(en('gs.create')));
    }
    expect(f.addExercise).not.toHaveBeenCalled();
    expect(host.textContent).toContain(en('gs.errReps'));
  });

  it('keeps the dialog open with a fixed message when the save fails', async () => {
    const f = fakeSections(sampleData(), { addExercise: vi.fn(() => Promise.resolve(failed({ kind: 'conflict', reason: 'too_many_gym_exercises' }))) });
    await open(f);
    await type(q<HTMLInputElement>('#newex-en'), 'Fine');
    await choose(q<HTMLSelectElement>('#newex-section'), SEC.glutes);
    await click(button(en('gs.create')));
    expect(host.textContent).toContain(en('gs.limitExercises'));
    expect(window.location.pathname).toBe('/');
    expect(button(en('gs.create')).disabled).toBe(false);
  });

  it('says to add a section first when the gym has none, with a link to Manage sections', async () => {
    await open(fakeSections());
    expect(host.textContent).toContain(en('gs.noSections'));
    expect(q<HTMLAnchorElement>('.dialog a').getAttribute('href')).toBe(`/g/${GYM_ID}/exercises/sections`);
    expect(host.querySelector('#newex-en')).toBeNull();
  });
});

// --------------------------------------------------------- section card ----

describe('ExercisePage: the Section card', () => {
  const page = (exerciseId: string, f = fakeSections(sampleData()), over: { online?: boolean; media?: MediaRepository } = {}) =>
    mount(<ExercisePage gym={gym} exerciseId={exerciseId} media={over.media ?? fakeMedia()} sections={f.repo} cloudName={null} online={over.online ?? true} />);

  it('shows where a library exercise is, with the built-in path', async () => {
    await page('barbell_squat');
    expect(q('#gs-card-title').textContent).toBe(en('gs.card.title'));
    expect(host.textContent).toContain(en('gs.card.in', { where: 'Legs › Quads' }));
  });

  it('shows a core exercise (one target) without a sub-section, and a plan-written one as written by you', async () => {
    await page('abs');
    expect(host.textContent).toContain(en('gs.card.in', { where: 'Core' }));
    await mount(<ExercisePage gym={gym} exerciseId="ex-zzzz" media={(() => { const m = fakeMedia(); (m.load as ReturnType<typeof vi.fn>).mockResolvedValue(ok({ ...emptyMedia(), pictures: new Map([['ex-zzzz', ['exercises/ek-0055-tension']]]) })); return m; })()} sections={fakeSections(sampleData()).repo} cloudName={null} online />);
    expect(host.textContent).toContain(en('gs.card.in', { where: en('plan.ownExercise') }));
  });

  it('moves a library exercise into a gym section, and into a sub-section', async () => {
    const f = fakeSections(sampleData());
    await page('barbell_squat', f);
    expect(button(en('gs.card.move')).disabled).toBe(true);
    await choose(q<HTMLSelectElement>('#gs-move'), SEC.cardio);
    await click(button(en('gs.card.move')));
    expect(f.place).toHaveBeenCalledWith(GYM_ID, 'barbell_squat', SEC.cardio);
    expect(f.load).toHaveBeenCalledTimes(2);
    expect(host.textContent).toContain(en('gs.saved'));
  });

  it('shows the gym section it was moved to, and goes back to its own', async () => {
    const f = fakeSections({ ...sampleData(), placements: [placement('barbell_squat', SEC.cardio)] });
    await page('barbell_squat', f);
    expect(host.textContent).toContain(en('gs.card.in', { where: 'Warm-up › Cardio' }));
    expect(q<HTMLSelectElement>('#gs-move').value).toBe(SEC.cardio);
    expect(button(en('gs.card.move')).disabled).toBe(true);
    await click(button(en('gs.card.back')));
    expect(f.unplace).toHaveBeenCalledWith(GYM_ID, 'barbell_squat');
  });

  it('has no "back" button for an exercise in its own section', async () => {
    await page('barbell_squat');
    expect(has(en('gs.card.back'))).toBe(false);
  });

  it('hides a library exercise from the gym\'s list and shows it again', async () => {
    const f = fakeSections(sampleData());
    await page('barbell_squat', f);
    await click(button(en('gs.card.hide')));
    expect(f.hide).toHaveBeenCalledWith(GYM_ID, 'barbell_squat', true);
    const hidden = fakeSections({ ...sampleData(), placements: [placement('barbell_squat', null, true)] });
    await page('barbell_squat', hidden);
    expect(host.textContent).toContain(en('gs.card.hiddenNow'));
    await click(button(en('gs.card.show')));
    expect(hidden.hide).toHaveBeenCalledWith(GYM_ID, 'barbell_squat', false);
  });

  it('offers a link to Manage sections when the gym has none', async () => {
    await page('barbell_squat', fakeSections());
    expect(host.textContent).toContain(en('gs.card.noSections'));
    expect(host.querySelector('#gs-move')).toBeNull();
    expect(has(en('gs.card.hide'))).toBe(true);
  });

  it('shows a fixed message when a move fails', async () => {
    const f = fakeSections(sampleData(), { place: vi.fn(() => Promise.resolve(failed({ kind: 'forbidden' }))) });
    await page('barbell_squat', f);
    await choose(q<HTMLSelectElement>('#gs-move'), SEC.glutes);
    await click(button(en('gs.card.move')));
    expect(host.textContent).toContain(en('gs.errForbidden'));
  });

  it('disables changes offline', async () => {
    await page('barbell_squat', fakeSections(sampleData()), { online: false });
    expect(button(en('gs.card.hide')).disabled).toBe(true);
    expect(host.textContent).toContain(en('plan.offlineHint'));
  });

  it('keeps the pictures, video and steps usable when the card cannot load, with a retry', async () => {
    let fail = true;
    const f = fakeSections(sampleData(), { load: vi.fn(() => Promise.resolve(fail ? failed({ kind: 'server' }) : ok(sampleData()))) });
    await page('barbell_squat', f);
    expect(host.textContent).toContain(en('gs.loadFailed'));
    expect(button(en('piclib.open'))).toBeTruthy();
    fail = false;
    await click(button(en('gs.retry')));
    expect(host.textContent).toContain(en('gs.card.in', { where: 'Legs › Quads' }));
  });

  describe('a gym exercise', () => {
    it('opens by its id, with the gym badge, the Section card and the media cards', async () => {
      await page('gx_rowing01');
      expect(q('h1').textContent).toBe('Rowing machine');
      expect(host.textContent).toContain(en('gs.gymBadge'));
      expect(host.textContent).toContain(en('gs.card.in', { where: 'Warm-up › Cardio' }));
      expect(q<HTMLInputElement>('#gx-en').value).toBe('Rowing machine');
      expect(button(en('piclib.open'))).toBeTruthy();
    });

    it('is not found when unknown (or another gym\'s)', async () => {
      await page('gx_otherg001');
      expect(host.textContent).toContain(en('state.notFoundTitle'));
    });

    it('shows an error with a retry when its sections cannot load', async () => {
      const f = fakeSections(sampleData(), { load: vi.fn(() => Promise.resolve(failed({ kind: 'server' }))) });
      await page('gx_rowing01', f);
      expect(host.textContent).toContain(en('state.errorTitle'));
    });

    it('edits names, targets and section, and saves them', async () => {
      const f = fakeSections(sampleData());
      await page('gx_rowing01', f);
      expect(button(en('name.save')).disabled).toBe(true);
      await type(q<HTMLInputElement>('#gx-en'), 'Rowing');
      await choose(q<HTMLSelectElement>('#gx-section'), SEC.glutes);
      await choose(q<HTMLSelectElement>('#gx-sets'), '5');
      await type(q<HTMLInputElement>('#gx-reps'), '8');
      await choose(q<HTMLSelectElement>('#gx-unit'), 'seconds');
      await click(button(en('name.save')));
      expect(f.updateExercise).toHaveBeenCalledTimes(1);
      const call = f.updateExercise.mock.calls[0] as unknown as [string, string, Record<string, unknown>];
      expect(call.slice(0, 2)).toEqual([GYM_ID, 'gx_rowing01']);
      expect(call[2]).toEqual({ sectionId: SEC.glutes, name: { ar: 'Rowing machine ع', en: 'Rowing' }, sets: 5, reps: 8, rest: 60, step: 1, unit: 'seconds' });
      expect(host.textContent).toContain(en('gs.saved'));
    });

    it('does not save an invalid draft', async () => {
      const f = fakeSections(sampleData());
      await page('gx_rowing01', f);
      await type(q<HTMLInputElement>('#gx-reps'), '0');
      await click(button(en('name.save')));
      expect(f.updateExercise).not.toHaveBeenCalled();
      expect(host.textContent).toContain(en('gs.errReps'));
    });

    it('archives after a confirmation that says plans keep it', async () => {
      const f = fakeSections(sampleData());
      await page('gx_rowing01', f);
      await click(button(en('gs.card.archive')));
      expect(host.textContent).toContain('Plans that use it keep it; it leaves the list and the plan editor.');
      await click(button(en('name.cancel')));
      expect(f.archiveExercise).not.toHaveBeenCalled();
      await click(button(en('gs.card.archive')));
      await click(all('.dialog button.danger')[0] as HTMLElement);
      expect(f.archiveExercise).toHaveBeenCalledWith(GYM_ID, 'gx_rowing01');
    });

    it('deletes after a confirmation, then goes back to the list', async () => {
      const f = fakeSections(sampleData());
      await page('gx_rowing01', f);
      await click(button(en('gs.card.delete')));
      expect(host.textContent).toContain(en('gs.card.deleteBody'));
      await click(button(en('name.cancel')));
      expect(f.deleteExercise).not.toHaveBeenCalled();
      await click(button(en('gs.card.delete')));
      await click(all('.dialog button.danger')[0] as HTMLElement);
      expect(f.deleteExercise).toHaveBeenCalledWith(GYM_ID, 'gx_rowing01');
      expect(window.location.pathname).toBe(`/g/${GYM_ID}/exercises`);
    });

    it('stays on the page and says why when the delete fails', async () => {
      const f = fakeSections(sampleData(), { deleteExercise: vi.fn(() => Promise.resolve(failed({ kind: 'forbidden' }))) });
      window.history.replaceState(null, '', `/g/${GYM_ID}/exercises/gx_rowing01`);
      await page('gx_rowing01', f);
      await click(button(en('gs.card.delete')));
      await click(all('.dialog button.danger')[0] as HTMLElement);
      expect(window.location.pathname).toBe(`/g/${GYM_ID}/exercises/gx_rowing01`);
      expect(host.textContent).toContain(en('gs.errForbidden'));
    });

    it('can delete an archived one', async () => {
      const data = sampleData();
      data.exercises.push(gymEx('gx_archived1', SEC.glutes, 'Old move', { archived: true }));
      const f = fakeSections(data);
      await page('gx_archived1', f);
      await click(button(en('gs.card.delete')));
      await click(all('.dialog button.danger')[0] as HTMLElement);
      expect(f.deleteExercise).toHaveBeenCalledWith(GYM_ID, 'gx_archived1');
    });

    it('has no delete while offline', async () => {
      await page('gx_rowing01', fakeSections(sampleData()), { online: false });
      expect(button(en('gs.card.delete')).disabled).toBe(true);
    });

    it('an archived one is shown read-only with a note', async () => {
      const data = sampleData();
      data.exercises.push(gymEx('gx_archived1', SEC.glutes, 'Old move', { archived: true }));
      await page('gx_archived1', fakeSections(data));
      expect(host.textContent).toContain(en('gs.card.archived'));
      expect(host.querySelector('#gx-en')).toBeNull();
    });

    it('saves pictures for it like for any exercise', async () => {
      const media = fakeMedia();
      const frame = (f: 'tension' | 'relaxation') => ({ publicId: `exercises/ek-0055-${f}`, exerciseKey: 'ek-0055', frame: f, title: 'Dumbbell Bench Press' });
      (media.catalog as ReturnType<typeof vi.fn>).mockResolvedValue(ok([{ exerciseKey: 'ek-0055', title: 'Dumbbell Bench Press', frames: [frame('tension'), frame('relaxation')], muscles: ['chest'], equipment: ['dumbbell'], tokens: ['dumbbell', 'bench', 'press'], titleTokens: ['dumbbell', 'bench', 'press'] }]));
      await page('gx_rowing01', fakeSections(sampleData()), { media });
      await click(button(en('piclib.open')));
      await flush();
      await type(q<HTMLInputElement>('#piclib-search'), 'bench');
      await click(button(en('pic.addBothLabel', { name: 'Dumbbell Bench Press' })));
      await click(button(en('piclib.done')));
      await click(button(en('pic.save')));
      expect((media as unknown as Record<string, ReturnType<typeof vi.fn>>).savePictures).toHaveBeenCalledWith(GYM_ID, 'gx_rowing01', ['exercises/ek-0055-tension', 'exercises/ek-0055-relaxation']);
    });
  });
});

// -------------------------------------------------------- plan picker ----

describe('ExercisePicker with the gym\'s sections', () => {
  const picker = (data: ReturnType<typeof sampleData> | null, onPick = vi.fn()) =>
    mount(<ExercisePicker dayName="Day 1" inDay={new Set()} gymSections={data} onPick={onPick} onOwn={vi.fn()} onClose={vi.fn()} />);

  it('lists the gym\'s sections first, with its exercises, and adds one with its targets and unit', async () => {
    const onPick = vi.fn();
    await picker(sampleData(), onPick);
    expect(all('.pick-sec').map((h) => h.textContent).slice(0, 3)).toEqual(['Warm-up', 'Glutes', 'Chest']);
    expect(all('.pick-sub').map((h) => h.textContent)).toContain('Cardio');
    expect(host.textContent).toContain(en('gs.gymBadge'));
    await click(button(en('pick.addName', { name: 'Rowing machine' })));
    expect(onPick).toHaveBeenCalledWith({ id: 'gx_rowing01', en: 'Rowing machine', ar: 'Rowing machine ع', sets: 4, reps: 20, rest: 60, step: 1, unit: 'plate', gym: true });
  });

  it('adds a library exercise as before (kg)', async () => {
    const onPick = vi.fn();
    await picker(sampleData(), onPick);
    await click(button(en('pick.addName', { name: 'Abs' })));
    expect(onPick).toHaveBeenCalledWith(expect.objectContaining({ id: 'abs', unit: 'kg', gym: false }));
  });

  it('has no Hidden section and leaves out hidden and archived exercises; moved ones sit in their section', async () => {
    const data = sampleData();
    data.exercises.push(gymEx('gx_archived1', SEC.glutes, 'Old move', { archived: true }));
    data.placements.push(placement('plank', null, true), placement('abs', SEC.glutes));
    await picker(data);
    expect(host.textContent).not.toContain(en('gs.hidden'));
    expect(host.textContent).not.toContain('Plank');
    expect(host.textContent).not.toContain('Old move');
    const glutes = all('section').find((s) => s.querySelector('.pick-sec')?.textContent === 'Glutes');
    expect([...(glutes?.querySelectorAll('li b') ?? [])].map((b) => b.textContent)).toEqual(['Hip bridge', 'Abs']);
  });

  it('shows the muscle grouping only when the gym\'s sections could not load', async () => {
    await picker(null);
    expect(all('.pick-sec')[0]?.textContent).toBe('Chest');
  });

  it('searches the gym\'s exercises too', async () => {
    await picker(sampleData());
    await type(q<HTMLInputElement>('#pick-search'), 'rowing');
    expect([...host.querySelectorAll('.pick-row b')].map((b) => b.textContent)).toContain('Rowing machine');
  });
});
