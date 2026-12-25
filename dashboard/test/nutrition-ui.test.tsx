/* eslint-disable @typescript-eslint/unbound-method -- the fake repository's methods are vi.fn spies */
import type { ComponentChildren } from 'preact';
import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { NutritionTab } from '../src/coaching/NutritionTab';
import { NutritionView, type NutritionData, type NutritionViewProps } from '../src/coaching/NutritionView';
import type { CoachingRepository } from '../src/coaching/coaching';
import type { Nutrition, NutritionRepository } from '../src/coaching/nutrition';
import type { Lang } from '../src/core/prefs';
import { failed, ok } from '../src/core/result';
import { SignalsContext } from '../src/core/signals';
import type { ManagedGym } from '../src/gyms/gyms';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import { I18nContext, makeI18n, messageTables } from '../src/i18n';
import type { Member, MembersRepository } from '../src/members/members';
import { MemberPage } from '../src/pages/MemberPage';

const GYM_ID = 'b0000000-0000-4000-8000-000000000001';
const MEMBER = 'a0000000-0000-4000-8000-000000000003';
// A Monday: the week began on Saturday 19.
const TODAY = '2026-12-21';
const coachGym: ManagedGym = { id: GYM_ID, name: 'Coach Space', role: 'owner', permissions: ALL_PERMISSIONS, allTrainees: true, logoPath: null, historyAfterEnd: 'readable', brandColor: null, kind: 'coach', memberCount: 3 };
const body = { targets: { protein_g: 150, carbs_g: 200, fat_g: 60, water_ml: 2500 }, note: 'Eat well', meals: ['kept'] };
const nutrition = (over: Partial<Nutrition> = {}): Nutrition => ({ plan: { version: 2, body }, since: '2026-12-01', days: [{ day: '2026-12-19', followed: 'followed', waterMl: 1500 }, { day: '2026-12-20', followed: null, waterMl: 500 }], ...over });
const data = (over: Partial<NutritionData> = {}): NutritionData => ({ ...nutrition(), today: TODAY, ...over });

let host: HTMLElement;
beforeEach(() => {
  vi.useFakeTimers({ toFake: ['Date'] });
  vi.setSystemTime(new Date(`${TODAY}T12:00:00`));
  host = document.createElement('div');
  document.body.appendChild(host);
});
afterEach(async () => {
  await act(() => { render(null, host); });
  host.remove();
  vi.useRealTimers();
  vi.restoreAllMocks();
});
const settle = async () => { for (let i = 0; i < 8; i++) await act(async () => { await Promise.resolve(); }); };
async function mount(node: ComponentChildren, lang: Lang = 'en') {
  await act(() => { render(null, host); });
  await act(() => { render(<I18nContext.Provider value={makeI18n(lang)}>{node}</I18nContext.Provider>, host); });
  await settle();
}
const q = (s: string) => host.querySelector<HTMLElement>(s);
const qa = (s: string) => [...host.querySelectorAll<HTMLElement>(s)];
const id = (name: string) => q(`[data-testid=nutrition-${name}]`);
const value = (name: string) => (id(name) as HTMLInputElement).value;
const disabled = (name: string) => (id(name) as HTMLButtonElement).disabled;
const click = async (el: Element | null) => { await act(() => { (el as HTMLElement).click(); }); await settle(); };
async function fill(name: string, next: string) {
  await act(() => {
    const el = id(name) as HTMLInputElement;
    el.value = next;
    el.dispatchEvent(new Event('input', { bubbles: true }));
  });
}
const en = (k: keyof typeof messageTables.en) => messageTables.en[k];

function props(over: Partial<NutritionViewProps> = {}): NutritionViewProps {
  return { online: true, clientName: 'Mona Ali', data: { state: 'ready', value: data() }, onRetry: vi.fn(), onSave: vi.fn(() => Promise.resolve({ ok: true as const, version: 3 })), onLoadLatest: vi.fn(() => Promise.resolve(data())), ...over };
}
const view = (over: Partial<NutritionViewProps> = {}, lang: Lang = 'en') => mount(<NutritionView {...props(over)} />, lang);

describe('NutritionView: targets', () => {
  it('fills the fields and says what the client sees; nothing to save yet', async () => {
    await view();
    expect(['protein', 'carbs', 'fat', 'water', 'note'].map(value)).toEqual(['150', '200', '60', '2.5', 'Eat well']);
    expect(id('kcal')?.textContent).toBe('1,940 kcal from these numbers. The client sees 1,940.');
    expect(disabled('save')).toBe(true);
    expect(id('discard')).toBeNull();
    expect(id('none')).toBeNull();
    expect(id('note')?.getAttribute('dir')).toBe('auto');
    expect(id('protein')?.getAttribute('dir')).toBe('ltr');
    expect(q('label[for=nut-note]')?.textContent).toBe('Note for Mona Ali, 8 of 500');
  });
  it('starts empty with no plan, and hides the calories until the three macros parse', async () => {
    await view({ data: { state: 'ready', value: data({ plan: null }) } });
    expect(id('none')?.textContent).toBe('No targets yet.');
    expect(id('kcal')).toBeNull();
    await fill('protein', '150');
    await fill('carbs', '200');
    expect(id('kcal')).toBeNull();
    await fill('fat', '6x');
    expect(id('kcal')).toBeNull();
    await fill('fat', '60');
    expect(id('kcal')).not.toBeNull();
  });
  it('saves over the base version, keeps unknown keys, and says so', async () => {
    const onSave = vi.fn(() => Promise.resolve({ ok: true as const, version: 3 }));
    await view({ onSave });
    await fill('protein', '١٦٠');
    await fill('note', '');
    await click(id('save'));
    expect(onSave).toHaveBeenCalledWith(2, { targets: { protein_g: 160, carbs_g: 200, fat_g: 60, water_ml: 2500 }, meals: ['kept'] });
    expect(id('notice')?.textContent).toBe('Plan saved. Mona Ali sees it the next time their app syncs.');
    expect(value('protein')).toBe('160');
    expect(disabled('save')).toBe(true);
  });
  it('refuses bad numbers without a call', async () => {
    const onSave = vi.fn();
    await view({ onSave });
    for (const [protein, message] of [['10', 'nutrition.err.low'], ['abc', 'nutrition.err.protein']] as const) {
      await fill('carbs', '0');
      await fill('fat', '0');
      await fill('protein', protein);
      await click(id('save'));
      expect(id('problem')?.textContent).toBe(en(message));
    }
    await fill('protein', '1000');
    await fill('carbs', '600');
    await click(id('save'));
    expect(id('problem')?.textContent).toBe('The highest you can save is 6,000 kcal.');
    expect(onSave).not.toHaveBeenCalled();
  });
  it('discards to the saved values when the reload after a save has not arrived', async () => {
    await view();
    await fill('protein', '160');
    await click(id('save'));
    await fill('protein', '170');
    await click(id('discard'));
    expect(value('protein')).toBe('160');
    expect(id('discard')).toBeNull();
  });
  it('discards back to what is stored', async () => {
    await view();
    await fill('protein', '1');
    await click(id('discard'));
    expect(value('protein')).toBe('150');
    expect(id('discard')).toBeNull();
  });
  it('keeps the typed values on plan_changed until "Load the latest"', async () => {
    const latest = data({ plan: { version: 5, body: { targets: { protein_g: 120, carbs_g: 200, fat_g: 60 } } } });
    const onSave = vi.fn(() => Promise.resolve({ ok: false as const, changed: true, message: '' }));
    await view({ onSave, onLoadLatest: vi.fn(() => Promise.resolve(latest)) });
    await fill('protein', '170');
    await click(id('save'));
    expect(id('conflict')?.textContent).toContain('This plan changed somewhere else.');
    expect(value('protein')).toBe('170');
    await click(id('latest'));
    expect(value('protein')).toBe('120');
    expect(id('conflict')).toBeNull();
  });
  it('shows a failed save and keeps the values', async () => {
    await view({ onSave: vi.fn(() => Promise.resolve({ ok: false as const, changed: false, message: 'Nope' })) });
    await fill('protein', '170');
    await click(id('save'));
    expect(id('failure')?.textContent).toBe('Nope');
    expect(value('protein')).toBe('170');
  });
  it('is disabled offline and says so', async () => {
    await view({ online: false });
    await fill('protein', '170');
    expect(disabled('save')).toBe(true);
    expect(id('offline')?.textContent).toBe(en('nutrition.offline'));
  });
  it('shows loading, and an error with retry', async () => {
    await view({ data: { state: 'loading' } });
    expect(id('targets')).toBeNull();
    const onRetry = vi.fn();
    await view({ data: { state: 'failed', failure: { kind: 'server' } }, onRetry });
    await click(q('[data-testid=nutrition-tab] button'));
    expect(onRetry).toHaveBeenCalled();
  });
});

describe('NutritionView: this week', () => {
  it('says when the client does not share', async () => {
    await view({ data: { state: 'ready', value: data({ since: null }) } });
    expect(id('unshared')?.textContent).toBe("Mona Ali doesn't share this with you. They choose it in their app.");
    expect(id('day')).toBeNull();
  });
  it('lists Saturday to today with answers and water, never red', async () => {
    await view();
    expect(qa('[data-testid=nutrition-day]').map((li) => li.textContent)).toEqual(['SatFollowed1.5 L', 'SunNot logged0.5 L', 'MonNothing yet']);
    expect(qa('.nut-muted')).toHaveLength(2);
    expect(q('[data-testid=nutrition-week] .errt')).toBeNull();
    expect(id('since')?.textContent).toBe('Shared since 1 Dec 2026.');
  });
  it('words partly and not followed, and starts at the share', async () => {
    await view({ data: { state: 'ready', value: data({ since: '2026-12-20', days: [{ day: '2026-12-20', followed: 'partly', waterMl: null }, { day: TODAY, followed: 'not_followed', waterMl: null }] }) } });
    expect(qa('[data-testid=nutrition-day]').map((li) => li.textContent)).toEqual(['SunPartly', 'MonNot followed']);
  });
  it('uses Arabic with Western digits', async () => {
    await view({}, 'ar');
    expect(id('day')?.textContent).toContain('التزم');
    expect(id('day')?.textContent).toContain('1.5 لتر');
    expect(id('kcal')?.textContent).toContain('1,940 سعرة');
  });
});

function fakeRepo(first: Nutrition = nutrition()) {
  return { load: vi.fn(() => Promise.resolve(ok(first))), save: vi.fn(() => Promise.resolve(ok({ ok: true as const, version: 3 }))) } as unknown as NutritionRepository;
}

describe('NutritionTab', () => {
  let signal: (kind: string) => void = () => undefined;
  const tab = (repo: NutritionRepository) => (
    <SignalsContext.Provider value={(_gym, onKind) => { signal = onKind; return () => undefined; }}>
      <NutritionTab gym={coachGym} membershipId={MEMBER} clientName="Mona Ali" nutrition={repo} />
    </SignalsContext.Provider>
  );
  const refresh = async () => {
    await act(async () => {
      signal('nutrition');
      await new Promise((done) => setTimeout(done, 1100));
    });
    await settle();
  };

  it('loads from Saturday', async () => {
    const repo = fakeRepo();
    await mount(tab(repo));
    expect(repo.load).toHaveBeenCalledWith(MEMBER, '2026-12-19');
    expect(value('protein')).toBe('150');
  });
  it('refreshes an untouched form, and never overwrites unsaved changes', async () => {
    const repo = fakeRepo();
    await mount(tab(repo));
    const next = (protein: number, version: number) => ok(nutrition({ plan: { version, body: { targets: { protein_g: protein, carbs_g: 200, fat_g: 60 } } } }));
    vi.mocked(repo.load).mockResolvedValueOnce(next(120, 3));
    await refresh();
    expect(value('protein')).toBe('120');
    await fill('protein', '170');
    vi.mocked(repo.load).mockResolvedValueOnce(next(90, 4));
    await refresh();
    expect(value('protein')).toBe('170');
    await click(id('save'));
    // The base version is the one the coach started from.
    expect(repo.save).toHaveBeenCalledWith(MEMBER, 3, expect.anything());
  });
  it('a reload under an open meal dialog keeps the base it was opened on', async () => {
    const meals = [{ id: 'm1', name: 'Lunch', options: [{ id: 'o1', name: 'Rice' }] }];
    const at = (version: number, name: string) => nutrition({ plan: { version, body: { targets: { protein_g: 150, carbs_g: 200, fat_g: 60 }, meals: [{ ...meals[0], name }] } } });
    const repo = fakeRepo(at(2, 'Lunch'));
    await mount(tab(repo));
    await click(id('option-edit'));
    vi.mocked(repo.load).mockResolvedValueOnce(ok(at(3, 'Dinner')));
    await refresh();
    await act(() => {
      const el = q('[data-testid=meal-name]') as HTMLInputElement;
      el.value = 'Brunch';
      el.dispatchEvent(new Event('input', { bubbles: true }));
    });
    await click(q('[data-testid=meal-done]'));
    await click(id('save'));
    expect(repo.save).toHaveBeenCalledWith(MEMBER, 2, expect.anything());
  });
  it('keeps the screen when a quiet reload fails', async () => {
    const repo = fakeRepo();
    await mount(tab(repo));
    vi.mocked(repo.load).mockResolvedValueOnce(failed({ kind: 'server' }));
    await refresh();
    expect(value('protein')).toBe('150');
  });
  it('shows plan_changed from the server, then loads the latest', async () => {
    const repo = fakeRepo();
    vi.mocked(repo.save).mockResolvedValueOnce(ok({ ok: false, error: 'plan_changed' }));
    await mount(tab(repo));
    await fill('protein', '170');
    await click(id('save'));
    expect(id('conflict')).not.toBeNull();
    await click(id('latest'));
    expect(value('protein')).toBe('150');
  });
  it('shows an error with retry', async () => {
    const repo = fakeRepo();
    vi.mocked(repo.load).mockResolvedValueOnce(failed({ kind: 'server' }));
    await mount(tab(repo));
    await click(q('[data-testid=nutrition-tab] button'));
    expect(value('protein')).toBe('150');
  });
});

describe('Member page: Nutrition tab', () => {
  const member: Member = { id: MEMBER, name: 'Sara Ali', role: 'trainee', status: 'active', permissions: { editTargets: false, editPlan: false, buildOwnPlan: false }, joinedAt: new Date('2026-10-12T10:00:00Z'), endedAt: null, createdAt: new Date('2026-10-01T10:00:00Z'), staffPermissions: null, allTrainees: null, invite: { state: 'none' } };
  const members = { list: vi.fn(() => Promise.resolve(ok([member]))) } as unknown as MembersRepository;
  const coaching = { clients: vi.fn(() => Promise.resolve(ok([]))), clientCheckins: vi.fn(() => Promise.resolve(ok([]))), weekStates: vi.fn(() => Promise.resolve(ok([]))), checkinDays: vi.fn(() => Promise.resolve(ok({ spaceDay: 5, clients: new Map() }))), markSeen: vi.fn() } as unknown as CoachingRepository;
  const memberPage = (g: ManagedGym, repo: NutritionRepository | undefined, tabName?: 'nutrition') => <MemberPage gym={g} memberId={MEMBER} members={members} loadLogo={() => Promise.resolve(null)} coaching={coaching} {...(repo ? { nutrition: repo } : {})} {...(tabName ? { tab: tabName } : {})} />;

  it('adds the tab after Overview and opens it from its path', async () => {
    await mount(memberPage(coachGym, fakeRepo(), 'nutrition'));
    expect(qa('[data-testid=member-tabs] a').map((a) => a.textContent)).toEqual(['Overview', 'Nutrition', 'Check-ins']);
    expect(q('[data-testid=member-tab-nutrition]')?.getAttribute('aria-current')).toBe('page');
    expect(q('[data-testid=member-tab-overview]')?.getAttribute('aria-current')).toBeNull();
    expect(q('[data-testid=nutrition-tab]')).not.toBeNull();
    expect(q('#member-name')).toBeNull();
  });
  it('has no tab on a gym, for a captain, or without the repository (the overview shows)', async () => {
    for (const [g, repo] of [[{ ...coachGym, kind: 'gym' as const }, fakeRepo()], [{ ...coachGym, role: 'captain' as const }, fakeRepo()], [coachGym, undefined]] as const) {
      await mount(memberPage(g, repo, 'nutrition'));
      expect(q('[data-testid=member-tab-nutrition]')).toBeNull();
      expect(q('[data-testid=nutrition-tab]')).toBeNull();
      expect(q('#member-name')).not.toBeNull();
    }
  });
});
