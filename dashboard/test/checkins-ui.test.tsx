/* eslint-disable @typescript-eslint/unbound-method -- the fake repository's methods are vi.fn spies */
import type { ComponentChildren } from 'preact';
import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { CheckinsTab } from '../src/coaching/CheckinsTab';
import { CheckinsView, type CheckinsViewProps } from '../src/coaching/CheckinsView';
import { CoachWeekView } from '../src/coaching/CoachWeekView';
import { SpaceCheckinDayPanel } from '../src/coaching/SpaceCheckinDayPanel';
import type { Checkin, WeekCheckin } from '../src/coaching/checkins';
import type { CoachClient, CoachingRepository } from '../src/coaching/coaching';
import type { Lang } from '../src/core/prefs';
import { SignalsContext } from '../src/core/signals';
import { ok, failed } from '../src/core/result';
import type { ManagedGym } from '../src/gyms/gyms';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import { I18nContext, makeI18n, messageTables } from '../src/i18n';
import { CoachWeekPage } from '../src/pages/CoachWeekPage';

const GYM_ID = 'b0000000-0000-4000-8000-000000000001';
const id = (n: number) => `a0000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const cid = (n: number) => `c0000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const PERSON = 'd0000000-0000-4000-8000-000000000001';
const photo = (n: number) => `e0000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const coach: ManagedGym = { id: GYM_ID, name: 'Coach Space', role: 'owner', permissions: ALL_PERMISSIONS, allTrainees: true, logoPath: null, historyAfterEnd: 'readable', brandColor: null, kind: 'coach', memberCount: 3 };
const NOW = new Date('2026-12-16T09:00:00Z');

const client = (n: number, over: Partial<CoachClient> = {}): CoachClient => ({ membershipId: id(n), name: `Client ${n}`, status: 'active', joinedAt: new Date('2026-11-01T10:00:00Z'), phone: null, sharesSolo: false, lastWorkoutAt: NOW, hasPlan: true, ...over });
const wk = (n: number, state: WeekCheckin['state'], over: Partial<WeekCheckin> = {}): WeekCheckin => ({ membershipId: id(n), weekStart: '2026-12-12', due: '2026-12-18', state, checkinId: state === 'submitted' ? cid(n) : null, unseen: false, ...over });
const checkin = (over: Partial<Checkin> = {}): Checkin => ({
  id: cid(1), personId: PERSON, membershipId: id(1), weekStart: '2026-12-12', submittedAt: new Date('2026-12-18T10:00:00Z'), mood: 4, energy: 3, sleep: 5, hunger: 2, adherence: 80,
  notes: 'Felt strong.\nSlept badly on Tuesday.', body: { measuredAt: new Date('2026-12-17T08:00:00Z'), values: { weight_kg: 81.46, waist_cm: 90, body_fat_pct: 18 } }, photoIds: [], reply: null, repliedAt: null, seenAt: null, ...over,
});

let host: HTMLElement;
beforeEach(() => {
  host = document.createElement('div');
  document.body.appendChild(host);
});
afterEach(async () => {
  await act(() => { render(null, host); });
  host.remove();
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
const text = () => host.textContent;
const click = async (el: Element | null) => { await act(() => { (el as HTMLElement).click(); }); await settle(); };
async function type(selector: string, value: string) {
  await act(() => {
    const el = q(selector) as HTMLInputElement;
    el.value = value;
    el.dispatchEvent(new Event('input', { bubbles: true }));
  });
  await settle();
}
async function choose(selector: string, value: string) {
  await act(() => {
    const el = q(selector) as HTMLSelectElement;
    el.value = value;
    el.dispatchEvent(new Event('change', { bubbles: true }));
  });
  await settle();
}
const en = (key: keyof typeof messageTables.en, values: Record<string, string | number> = {}) => messageTables.en[key].replace(/\{(\w+)\}/g, (w, k: string) => String(values[k] ?? w));

type Repo = Record<'weekStates' | 'clients' | 'clientCheckins' | 'reply' | 'markSeen' | 'setClientDay' | 'setSpaceDay' | 'photoUrls' | 'checkinDays', ReturnType<typeof vi.fn>>;
function fakeRepo(over: Partial<Repo> = {}) {
  const repo: Repo = {
    weekStates: vi.fn(() => Promise.resolve(ok([]))),
    clients: vi.fn(() => Promise.resolve(ok([]))),
    clientCheckins: vi.fn(() => Promise.resolve(ok([]))),
    reply: vi.fn(() => Promise.resolve(ok({ ok: true, value: undefined }))),
    markSeen: vi.fn(),
    setClientDay: vi.fn(() => Promise.resolve(ok({ ok: true, value: undefined }))),
    setSpaceDay: vi.fn(() => Promise.resolve(ok({ ok: true, value: undefined }))),
    checkinDays: vi.fn(() => Promise.resolve(ok({ spaceDay: 5, clients: new Map<string, number | null>() }))),
    photoUrls: vi.fn((_p: string, ids: string[]) => Promise.resolve(ok(ids.map((p) => `https://files.example/${p}?t=1`)))),
    ...over,
  };
  return repo as unknown as CoachingRepository & Repo;
}

describe('CoachWeekView check-ins', () => {
  const view = (checkins: CoachWeekViewChecks, lang: Lang = 'en', onRetryCheckins = vi.fn()) =>
    mount(<CoachWeekView gymId={GYM_ID} now={NOW} clients={{ state: 'ready', value: [client(1), client(2), client(3), client(4), client(5)] }} checkins={checkins} onRetry={vi.fn()} onRetryCheckins={onRetryCheckins} />, lang);
  type CoachWeekViewChecks = Parameters<typeof CoachWeekView>[0]['checkins'];
  const rows = [wk(1, 'submitted', { unseen: true }), wk(2, 'submitted'), wk(3, 'open'), wk(4, 'not_yet', { due: '2026-12-19' }), wk(5, 'missed')];

  it('counts submitted, waiting, not yet and missed, and lists each client with the state', async () => {
    await view({ state: 'ready', value: rows });
    expect(q('[data-testid=coach-ci-count-submitted] b')?.textContent).toBe('2');
    expect(q('[data-testid=coach-ci-count-open] b')?.textContent).toBe('1');
    expect(q('[data-testid=coach-ci-count-not_yet] b')?.textContent).toBe('1');
    expect(q('[data-testid=coach-ci-count-missed] b')?.textContent).toBe('1');
    expect(q('[data-testid=coach-ci-count-open]')?.textContent).toContain(en('coach.ci.count.open'));
    const list = qa('[data-testid=coach-checkin-row]');
    expect(list.map((r) => r.dataset.state)).toEqual(['submitted', 'submitted', 'open', 'not_yet', 'missed']);
    expect(list[2]?.textContent).toContain(en('coach.ci.dueOn', { day: 'Friday' }));
    expect(list[3]?.textContent).toContain(en('coach.ci.dueOn', { day: 'Saturday' }));
  });
  it('marks an unseen check-in with a dot and the word "New" (not colour alone), first in its group', async () => {
    await view({ state: 'ready', value: [wk(2, 'submitted'), wk(1, 'submitted', { unseen: true })] });
    const list = qa('[data-testid=coach-checkin-row]');
    expect(list[0]?.querySelector('[data-testid=coach-ci-new]')?.textContent).toBe(en('coach.ci.new'));
    expect(list[0]?.querySelector('.dot-mark')?.getAttribute('aria-hidden')).toBe('true');
    expect(list[0]?.textContent).toContain('Client 1');
    expect(list[1]?.querySelector('[data-testid=coach-ci-new]')).toBeNull();
  });
  it('links only a submitted row to the client\'s Check-ins tab at that week', async () => {
    await view({ state: 'ready', value: rows });
    const list = qa('[data-testid=coach-checkin-row]');
    const link = list[0]?.querySelector('a');
    expect(link?.getAttribute('href')).toBe(`/g/${GYM_ID}/members/${id(1)}/checkins/2026-12-12`);
    expect(link?.getAttribute('aria-label')).toBe(en('coach.ci.open', { name: 'Client 1' }));
    for (const row of list.slice(2)) expect(row.querySelector('a')).toBeNull();
  });
  it('shows loading, and an error that retries without hiding the rest of the week', async () => {
    await view({ state: 'loading' });
    expect(q('[aria-busy=true]')).not.toBeNull();
    const retry = vi.fn();
    await view({ state: 'failed', failure: { kind: 'offline' } }, 'en', retry);
    expect(q('[data-testid=coach-checkins-failed]')?.textContent).toContain(en('coach.ci.loadFailed'));
    expect(q('[data-testid=coach-week-header]')).not.toBeNull();
    await click(q('[data-testid=coach-checkins-failed] button'));
    expect(retry).toHaveBeenCalled();
  });
  it('renders in Arabic with the Arabic words', async () => {
    await view({ state: 'ready', value: rows }, 'ar');
    expect(q('[data-testid=coach-checkins] h2')?.textContent).toBe(messageTables.ar['coach.ci.title']);
    expect(q('[data-testid=coach-ci-count-missed]')?.textContent).toContain(messageTables.ar['coach.ci.count.missed']);
    expect(q('[data-testid=coach-ci-new]')?.textContent).toBe(messageTables.ar['coach.ci.new']);
    expect(qa('[data-testid=coach-checkin-row]')[2]?.textContent).toContain('الجمعة');
  });
  it('the page loads the states beside the clients, and a failing check-in read keeps the clients', async () => {
    const repo = fakeRepo({ clients: vi.fn(() => Promise.resolve(ok([client(1)]))), weekStates: vi.fn(() => Promise.resolve(ok([wk(1, 'submitted', { unseen: true })]))) });
    await mount(<CoachWeekPage gym={coach} coaching={repo} push={null} online />);
    expect(repo.weekStates).toHaveBeenCalledWith(GYM_ID);
    expect(q('[data-testid=coach-ci-count-submitted] b')?.textContent).toBe('1');
    const bad = fakeRepo({ clients: vi.fn(() => Promise.resolve(ok([client(1)]))), weekStates: vi.fn(() => Promise.resolve(failed({ kind: 'server' }))) });
    await mount(<CoachWeekPage gym={coach} coaching={bad} push={null} online />);
    expect(q('[data-testid=coach-checkins-failed]')).not.toBeNull();
    expect(q('[data-testid=coach-week-header]')).not.toBeNull();
  });
  it('the page reloads on a `checkins` signal and ignores other kinds', async () => {
    vi.useFakeTimers();
    try {
      let push: (kind: string) => void = () => undefined;
      const subscribe = (_gym: string, cb: (kind: string) => void) => { push = cb; return () => undefined; };
      const repo = fakeRepo({ clients: vi.fn(() => Promise.resolve(ok([client(1)]))) });
      await mount(<SignalsContext.Provider value={subscribe}><CoachWeekPage gym={coach} coaching={repo} push={null} online /></SignalsContext.Provider>);
      expect(repo.weekStates).toHaveBeenCalledTimes(1);
      push('requests');
      await act(async () => { await vi.advanceTimersByTimeAsync(1200); });
      expect(repo.weekStates).toHaveBeenCalledTimes(1);
      push('checkins');
      await act(async () => { await vi.advanceTimersByTimeAsync(1200); });
      expect(repo.weekStates).toHaveBeenCalledTimes(2);
    } finally {
      vi.useRealTimers();
    }
  });
});

describe('CheckinsView', () => {
  const base = (over: Partial<CheckinsViewProps> = {}): CheckinsViewProps => ({
    coaching: fakeRepo(), online: true, clientName: 'Client 1', checkins: { state: 'ready', value: [checkin()] }, work: { state: 'none' }, dayNow: 5, daySetting: null, focusWeek: undefined,
    onRetry: vi.fn(), onReply: vi.fn(() => Promise.resolve(null)), onDay: vi.fn(() => Promise.resolve(null)), ...over,
  });
  const show = (over: Partial<CheckinsViewProps> = {}, lang: Lang = 'en') => mount(<CheckinsView {...base(over)} />, lang);

  it('shows the week, mood with a word, the scales, adherence, notes (with new lines) and the body numbers', async () => {
    await show();
    expect(q('[data-testid=checkin] h3')?.textContent).toBe(en('coach.ci.weekOf', { date: '12 Dec 2026' }));
    expect(q('[data-testid=checkin-mood]')?.textContent).toContain(en('coach.ci.mood.4'));
    expect(q('[data-testid=checkin-mood] [aria-hidden=true]')).not.toBeNull();
    expect(q('[data-testid=checkin]')?.textContent).toContain(en('coach.ci.scale', { n: 5 }));
    expect(q('[data-testid=checkin-adherence]')?.textContent).toBe('80%');
    const notes = q('[data-testid=checkin-notes]');
    expect(notes?.textContent).toBe('Felt strong.\nSlept badly on Tuesday.');
    expect(notes?.getAttribute('dir')).toBe('auto');
    const body = q('[data-testid=checkin-body]')?.textContent ?? '';
    expect(body).toContain('81.5 kg');
    expect(body).toContain('90 cm');
    expect(body).toContain('18%');
    expect(body).toContain('Weight');
  });
  it('leaves out what the client did not send or took back', async () => {
    await show({ checkins: { state: 'ready', value: [checkin({ energy: null, sleep: null, hunger: null, adherence: null, notes: null, body: null, photoIds: [] })] } });
    expect(q('[data-testid=checkin-notes]')).toBeNull();
    expect(q('[data-testid=checkin-body]')).toBeNull();
    expect(q('[data-testid=checkin-photos]')).toBeNull();
    expect(q('[data-testid=checkin-adherence]')).toBeNull();
    expect(text()).not.toContain(en('coach.ci.energy'));
  });
  it('shows hostile text as text: markup, injection and bidi-looking strings never become elements', async () => {
    const hostile = '<img src=x onerror="window.__pwned=1"> <script>window.__pwned=2</script> \'"; drop table x; -- {{7*7}}';
    await show({ checkins: { state: 'ready', value: [checkin({ notes: hostile, reply: `\u200Fأهلا ${hostile}`, repliedAt: NOW })] } });
    expect(q('[data-testid=checkin-notes]')?.textContent).toBe(hostile);
    expect(q('[data-testid=checkin-reply-text]')?.textContent).toContain('<img src=x');
    expect(host.querySelector('img')).toBeNull();
    expect(host.querySelector('script')).toBeNull();
    expect((window as unknown as { __pwned?: number }).__pwned).toBeUndefined();
  });
  it('shows "Logged 3 of 4 planned", or just the count when there is no plan, or a note when it failed', async () => {
    await show({ work: { state: 'ready', workouts: () => ({ done: 3, planned: 4 }) } });
    expect(q('[data-testid=checkin-work]')?.textContent).toContain(en('coach.ci.logged', { done: 3, planned: 4 }));
    await show({ work: { state: 'ready', workouts: () => ({ done: 2, planned: null }) } });
    expect(q('[data-testid=checkin-work]')?.textContent).toContain(en('coach.ci.loggedNoPlan', { done: 2 }));
    await show({ work: { state: 'failed' } });
    expect(q('[data-testid=checkin-work]')).toBeNull();
    expect(text()).toContain(en('coach.ci.workoutsFailed'));
  });

  describe('photos', () => {
    const withPhotos = (n: number, coaching = fakeRepo()) => show({ coaching, checkins: { state: 'ready', value: [checkin({ photoIds: [photo(1), photo(2), photo(3)].slice(0, n) })] } });
    it('asks for the signed URLs of the check-in\'s own photo ids and shows thumbnails with alt text', async () => {
      const coaching = fakeRepo();
      await withPhotos(3, coaching);
      expect(coaching.photoUrls).toHaveBeenCalledWith(PERSON, [photo(1), photo(2), photo(3)]);
      const imgs = qa('[data-testid=checkin-photo] img');
      expect(imgs.map((i) => i.getAttribute('alt'))).toEqual([1, 2, 3].map((n) => en('coach.ci.photoAlt', { n, date: '12 Dec 2026' })));
      expect(imgs[0]?.getAttribute('src')).toBe(`https://files.example/${photo(1)}?t=1`);
      expect(imgs[0]?.getAttribute('referrerpolicy')).toBe('no-referrer');
      expect(qa('a[href*="files.example"]')).toHaveLength(0);
    });
    it('shows a placeholder for a photo that can\'t be shown, and for all when the call fails', async () => {
      await withPhotos(2, fakeRepo({ photoUrls: vi.fn(() => Promise.resolve(ok([`https://files.example/a`, null]))) }));
      expect(qa('[data-testid=checkin-photo]')).toHaveLength(1);
      expect(q('[data-testid=checkin-photo-broken]')?.textContent).toContain(en('coach.ci.photoBroken'));
      await withPhotos(2, fakeRepo({ photoUrls: vi.fn(() => Promise.resolve(failed({ kind: 'offline' }))) }));
      expect(qa('[data-testid=checkin-photo-broken]')).toHaveLength(2);
    });
    it('opens a larger view in a dialog that closes with Escape and with the button, and asks for a fresh URL', async () => {
      const coaching = fakeRepo();
      await withPhotos(1, coaching);
      await click(q('[data-testid=checkin-photo]'));
      const dialog = q('[role=dialog]');
      expect(dialog?.getAttribute('aria-modal')).toBe('true');
      expect(dialog?.querySelector('img.ci-big')?.getAttribute('src')).toContain('files.example');
      expect(coaching.photoUrls).toHaveBeenCalledTimes(2);
      await act(() => { document.dispatchEvent(new KeyboardEvent('keydown', { key: 'Escape' })); });
      expect(q('[role=dialog]')).toBeNull();
      await click(q('[data-testid=checkin-photo]'));
      await click(q('[data-testid=checkin-photo-close]'));
      expect(q('[role=dialog]')).toBeNull();
    });
  });

  describe('reply box', () => {
    it('refuses an empty reply and a reply over 1000 characters, with a counter, before any call', async () => {
      const onReply = vi.fn(() => Promise.resolve(null));
      await show({ onReply });
      expect(q('[data-testid=checkin-reply-count]')?.textContent).toBe('0 / 1000');
      await click(q('[data-testid=checkin-reply-save]'));
      expect(q('[data-testid=checkin-reply-error]')?.textContent).toContain(en('coach.ci.err.empty'));
      await type('[data-testid=checkin-reply-input]', '   \n  ');
      await click(q('[data-testid=checkin-reply-save]'));
      expect(q('[data-testid=checkin-reply-error]')?.textContent).toContain(en('coach.ci.err.empty'));
      await type('[data-testid=checkin-reply-input]', 'x'.repeat(1001));
      expect(q('[data-testid=checkin-reply-count]')?.textContent).toBe('1001 / 1000');
      await click(q('[data-testid=checkin-reply-save]'));
      expect(q('[data-testid=checkin-reply-error]')?.textContent).toContain(en('coach.ci.err.long'));
      await type('[data-testid=checkin-reply-input]', `a${String.fromCharCode(0x202e)}b`);
      await click(q('[data-testid=checkin-reply-save]'));
      expect(q('[data-testid=checkin-reply-error]')?.textContent).toContain(en('coach.ci.err.chars'));
      expect(onReply).not.toHaveBeenCalled();
    });
    it('saves the trimmed text, then shows the reply with an Edit button, and edits it', async () => {
      const onReply = vi.fn((...[,]: [Checkin, string]) => Promise.resolve<string | null>(null));
      await show({ onReply });
      await type('[data-testid=checkin-reply-input]', '  Great work!  ');
      expect(q('textarea')?.getAttribute('dir')).toBe('auto');
      await click(q('[data-testid=checkin-reply-save]'));
      expect(onReply).toHaveBeenCalledWith(expect.objectContaining({ id: cid(1) }), 'Great work!');
      expect(q('[data-testid=checkin-reply-error]')).toBeNull();
      // The page hands the saved reply back; "Edit reply" brings the text into the box.
      await show({ onReply, checkins: { state: 'ready', value: [checkin({ reply: 'Great work!', repliedAt: NOW })] } });
      expect(q('[data-testid=checkin-reply-shown]')).not.toBeNull();
      await click(q('[data-testid=checkin-reply-edit]'));
      expect((q('[data-testid=checkin-reply-input]') as HTMLTextAreaElement).value).toBe('Great work!');
    });
    it('shows an existing reply with "Edit reply", and a refusal inline without losing the text', async () => {
      const onReply = vi.fn(() => Promise.resolve('That was not accepted.'));
      await show({ onReply, checkins: { state: 'ready', value: [checkin({ reply: 'Keep it up', repliedAt: new Date('2026-12-19T10:00:00Z') })] } });
      expect(q('[data-testid=checkin-reply-text]')?.textContent).toBe('Keep it up');
      expect(q('[data-testid=checkin-reply-edit]')?.textContent).toBe(en('coach.ci.edit'));
      expect(q('[data-testid=checkin]')?.textContent).toContain(en('coach.ci.replied', { date: '19 Dec 2026' }));
      await click(q('[data-testid=checkin-reply-edit]'));
      await type('[data-testid=checkin-reply-input]', 'Keep it up, champ');
      await click(q('[data-testid=checkin-reply-save]'));
      expect(q('[data-testid=checkin-reply-error]')?.textContent).toContain('That was not accepted.');
      expect((q('[data-testid=checkin-reply-input]') as HTMLTextAreaElement).value).toBe('Keep it up, champ');
    });
    it('disables saving and editing while offline', async () => {
      await show({ online: false });
      expect((q('[data-testid=checkin-reply-save]') as HTMLButtonElement).disabled).toBe(true);
      await show({ online: false, checkins: { state: 'ready', value: [checkin({ reply: 'Hi' })] } });
      expect((q('[data-testid=checkin-reply-edit]') as HTMLButtonElement).disabled).toBe(true);
    });
  });

  describe('check-in day', () => {
    it('shows the day check-ins open on, and saves a weekday or the space default', async () => {
      const onDay = vi.fn((...[,]: [number | null]) => Promise.resolve<string | null>(null));
      await show({ onDay });
      expect(q('[data-testid=checkin-day-now]')?.textContent).toBe(en('coach.ci.day.hint', { day: 'Friday' }));
      const options = qa('[data-testid=checkin-day-select] option').map((o) => o.textContent);
      expect(options).toEqual([en('coach.ci.day.change'), en('coach.ci.day.default'), 'Saturday', 'Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday']);
      await choose('[data-testid=checkin-day-select]', '6');
      expect(onDay).toHaveBeenLastCalledWith(6);
      expect(q('[data-testid=checkin-day-ok]')?.textContent).toContain(en('coach.ci.day.saved'));
      await choose('[data-testid=checkin-day-select]', 'default');
      expect(onDay).toHaveBeenLastCalledWith(null);
      expect(q('[data-testid=checkin-day-ok]')?.textContent).toContain(en('coach.ci.day.savedDefault'));
    });
    it('shows a known setting: no prompt, the space day in the default label, Arabic too', async () => {
      await show({ daySetting: { own: null, space: 5 } });
      expect(qa('[data-testid=checkin-day-select] option')[0]?.textContent).toBe(en('coach.ci.day.defaultWith', { day: 'Friday' }));
      expect((q('[data-testid=checkin-day-select]') as HTMLSelectElement).value).toBe('default');
      await show({ daySetting: { own: 0, space: 5 } }, 'ar');
      expect((q('[data-testid=checkin-day-select]') as HTMLSelectElement).value).toBe('0');
      expect(qa('[data-testid=checkin-day-select] option')[0]?.textContent).toBe(messageTables.ar['coach.ci.day.defaultWith'].replace('{day}', 'الجمعة'));
    });
    it('shows a refusal, and is disabled offline', async () => {
      await show({ onDay: vi.fn(() => Promise.resolve('No.')) });
      await choose('[data-testid=checkin-day-select]', '1');
      expect(q('[data-testid=checkin-day-error]')?.textContent).toContain('No.');
      await show({ online: false });
      expect((q('[data-testid=checkin-day-select]') as HTMLSelectElement).disabled).toBe(true);
    });
  });

  describe('states', () => {
    it('says when the first check-in opens', async () => {
      await show({ checkins: { state: 'ready', value: [] }, dayNow: 5 });
      expect(q('[data-testid=checkin-empty]')?.textContent).toContain(en('coach.ci.empty', { day: 'Friday' }));
      await show({ checkins: { state: 'ready', value: [] }, dayNow: null });
      expect(q('[data-testid=checkin-empty]')?.textContent).toContain(en('coach.ci.emptyNoDay'));
    });
    it('shows loading, and an error with a retry (offline wording too)', async () => {
      await show({ checkins: { state: 'loading' } });
      expect(q('[aria-busy=true]')).not.toBeNull();
      const onRetry = vi.fn();
      await show({ checkins: { state: 'failed', failure: { kind: 'offline' } }, onRetry });
      expect(text()).toContain(en('state.offline'));
      await click(q('button.btn.pri'));
      expect(onRetry).toHaveBeenCalled();
    });
    it('renders in Arabic, right to left, with Arabic words and Western digits', async () => {
      await show({ work: { state: 'ready', workouts: () => ({ done: 3, planned: 4 }) }, checkins: { state: 'ready', value: [checkin({ reply: null })] } }, 'ar');
      expect(q('[data-testid=checkin] h3')?.textContent).toBe(messageTables.ar['coach.ci.weekOf'].replace('{date}', '12 ديسمبر 2026'));
      expect(q('[data-testid=checkin-mood]')?.textContent).toContain(messageTables.ar['coach.ci.mood.4']);
      expect(q('[data-testid=checkin-work]')?.textContent).toContain('3');
      expect(q('[data-testid=checkin-day-now]')?.textContent).toContain('الجمعة');
      expect(qa('[data-testid=checkin-day-select] option').map((o) => o.textContent)[2]).toBe('السبت');
      expect(q('textarea')?.getAttribute('dir')).toBe('auto');
      expect(text()).not.toMatch(/[٠-٩]/);
    });
  });
});

describe('CheckinsTab', () => {
  const tab = (repo: CoachingRepository, week?: string) => mount(<CheckinsTab gym={coach} membershipId={id(1)} clientName="Client 1" coaching={repo} week={week} />);
  it('loads the check-ins and the day, and marks the newest unseen one seen', async () => {
    const repo = fakeRepo({ clientCheckins: vi.fn(() => Promise.resolve(ok([checkin({ id: cid(2), weekStart: '2026-12-19', seenAt: null }), checkin({ id: cid(1), seenAt: null })]))), weekStates: vi.fn(() => Promise.resolve(ok([wk(1, 'open')]))) });
    await tab(repo);
    expect(repo.clientCheckins).toHaveBeenCalledWith(id(1));
    expect(qa('[data-testid=checkin]').map((c) => c.dataset.week)).toEqual(['2026-12-19', '2026-12-12']);
    expect(repo.markSeen).toHaveBeenCalledTimes(1);
    expect(repo.markSeen).toHaveBeenCalledWith(cid(2));
    expect(q('[data-testid=checkin-day-now]')?.textContent).toContain('Friday');
  });
  it('marks the week it was opened at, and nothing when everything was seen', async () => {
    const repo = fakeRepo({ clientCheckins: vi.fn(() => Promise.resolve(ok([checkin({ id: cid(2), weekStart: '2026-12-19', seenAt: null }), checkin({ id: cid(1), seenAt: null })]))) });
    await tab(repo, '2026-12-12');
    expect(repo.markSeen).toHaveBeenCalledWith(cid(1));
    const seen = fakeRepo({ clientCheckins: vi.fn(() => Promise.resolve(ok([checkin({ seenAt: NOW })]))) });
    await tab(seen);
    expect(seen.markSeen).not.toHaveBeenCalled();
  });
  it('replies through the repository and shows the reply; a refusal shows the server\'s answer as our own text', async () => {
    let reply: string | null = null;
    const repo = fakeRepo({ clientCheckins: vi.fn(() => Promise.resolve(ok([checkin({ seenAt: NOW, reply, repliedAt: reply ? NOW : null })]))), reply: vi.fn((...[, t]: [string, string]) => { reply = t; return Promise.resolve(ok({ ok: true, value: undefined })); }) });
    await tab(repo);
    await type('[data-testid=checkin-reply-input]', 'Well done');
    await click(q('[data-testid=checkin-reply-save]'));
    expect(repo.reply).toHaveBeenCalledWith(cid(1), 'Well done');
    expect(q('[data-testid=checkin-reply-text]')?.textContent).toBe('Well done');
    const refusing = fakeRepo({ clientCheckins: vi.fn(() => Promise.resolve(ok([checkin({ seenAt: NOW })]))), reply: vi.fn(() => Promise.resolve(ok({ ok: false, error: 'not_found' }))) });
    await tab(refusing);
    await type('[data-testid=checkin-reply-input]', 'Well done');
    await click(q('[data-testid=checkin-reply-save]'));
    expect(q('[data-testid=checkin-reply-error]')?.textContent).toContain(messageTables.en['fail.notFound']);
  });
  it('sets the client\'s day, and shows the weekday it set', async () => {
    const repo = fakeRepo({ weekStates: vi.fn(() => Promise.resolve(ok([wk(1, 'open')]))) });
    await tab(repo);
    await choose('[data-testid=checkin-day-select]', '2');
    expect(repo.setClientDay).toHaveBeenCalledWith(id(1), 2);
    expect(q('[data-testid=checkin-day-now]')?.textContent).toContain('Tuesday');
  });
  it('shows the saved day of the client: own day selected, the space default named, and keeps the new value after a save', async () => {
    let saved: number | null = 2;
    const own = fakeRepo({ checkinDays: vi.fn(() => Promise.resolve(ok({ spaceDay: 5, clients: new Map([[id(1), saved]]) }))), setClientDay: vi.fn((...[, d]: [string, number | null]) => { saved = d; return Promise.resolve(ok({ ok: true, value: undefined })); }) });
    await tab(own);
    const sel = () => q('[data-testid=checkin-day-select]') as HTMLSelectElement;
    expect(sel().value).toBe('2');
    expect(qa('[data-testid=checkin-day-select] option').map((o) => o.textContent)).toEqual([en('coach.ci.day.defaultWith', { day: 'Friday' }), 'Saturday', 'Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday']);
    await choose('[data-testid=checkin-day-select]', '6');
    expect(own.setClientDay).toHaveBeenCalledWith(id(1), 6);
    expect(sel().value).toBe('6');
    await choose('[data-testid=checkin-day-select]', 'default');
    expect(sel().value).toBe('default');
    const dflt = fakeRepo({ checkinDays: vi.fn(() => Promise.resolve(ok({ spaceDay: 1, clients: new Map([[id(1), null]]) }))) });
    await tab(dflt);
    expect(sel().value).toBe('default');
    expect(qa('[data-testid=checkin-day-select] option')[0]?.textContent).toBe(en('coach.ci.day.defaultWith', { day: 'Monday' }));
  });
  it('keeps the old prompt when the days can\'t be read', async () => {
    await tab(fakeRepo({ checkinDays: vi.fn(() => Promise.resolve(failed({ kind: 'server' }))) }));
    expect(qa('[data-testid=checkin-day-select] option').map((o) => o.textContent).slice(0, 2)).toEqual([en('coach.ci.day.change'), en('coach.ci.day.default')]);
  });
  it('shows an error with a retry that loads again', async () => {
    const clientCheckins = vi.fn().mockResolvedValueOnce(failed({ kind: 'server' })).mockResolvedValue(ok([checkin({ seenAt: NOW })]));
    await tab(fakeRepo({ clientCheckins }));
    expect(text()).toContain(en('state.errorTitle'));
    await click(q('button.btn.pri'));
    expect(q('[data-testid=checkin]')).not.toBeNull();
  });
  it('reloads on a `checkins` signal', async () => {
    vi.useFakeTimers();
    try {
      let push: (kind: string) => void = () => undefined;
      const subscribe = (_gym: string, cb: (kind: string) => void) => { push = cb; return () => undefined; };
      const repo = fakeRepo({ clientCheckins: vi.fn(() => Promise.resolve(ok([checkin({ seenAt: NOW })]))) });
      await mount(<SignalsContext.Provider value={subscribe}><CheckinsTab gym={coach} membershipId={id(1)} clientName="C" coaching={repo} /></SignalsContext.Provider>);
      expect(repo.clientCheckins).toHaveBeenCalledTimes(1);
      push('checkins');
      await act(async () => { await vi.advanceTimersByTimeAsync(1200); });
      expect(repo.clientCheckins).toHaveBeenCalledTimes(2);
    } finally {
      vi.useRealTimers();
    }
  });
  it('compares the week with the plan from the progress and plan repositories', async () => {
    const finished = (iso: string) => ({ finishedAt: new Date(iso) });
    const progress = { load: vi.fn(() => Promise.resolve(ok({ recent: [finished('2026-12-13T10:00:00Z'), finished('2026-12-15T10:00:00Z'), finished('2026-12-17T10:00:00Z'), finished('2026-12-05T10:00:00Z')] }))) };
    const plans = { get: vi.fn(() => Promise.resolve(ok({ plan: { days: [{}, {}, {}, {}] } }))) };
    const repo = fakeRepo({ clientCheckins: vi.fn(() => Promise.resolve(ok([checkin({ seenAt: NOW })]))) });
    await mount(<CheckinsTab gym={coach} membershipId={id(1)} clientName="C" coaching={repo} work={{ progress: progress as never, plans: plans as never }} />);
    expect(progress.load).toHaveBeenCalledWith(id(1));
    expect(plans.get).toHaveBeenCalledWith(id(1));
    expect(q('[data-testid=checkin-work]')?.textContent).toContain(en('coach.ci.logged', { done: 3, planned: 4 }));
  });
});

describe('SpaceCheckinDayPanel', () => {
  const days = (spaceDay: number) => vi.fn(() => Promise.resolve(ok({ spaceDay, clients: new Map<string, number | null>() })));
  const select = () => q('[data-testid=space-checkin-day-select]') as HTMLSelectElement;
  it('disables the select while the saved day loads', async () => {
    let release: (v: unknown) => void = () => undefined;
    const repo = fakeRepo({ checkinDays: vi.fn(() => new Promise((resolve) => { release = resolve; })) });
    await mount(<SpaceCheckinDayPanel gym={coach} coaching={repo} online />);
    expect(repo.checkinDays).toHaveBeenCalledWith(GYM_ID);
    expect(select().disabled).toBe(true);
    await act(() => { release(ok({ spaceDay: 3, clients: new Map() })); });
    await settle();
    expect(select().disabled).toBe(false);
  });
  it('selects the saved day, shows "Now: Wednesday", lists the days from Saturday and saves a new one', async () => {
    const repo = fakeRepo({ checkinDays: days(3) });
    await mount(<SpaceCheckinDayPanel gym={coach} coaching={repo} online />);
    expect(qa('[data-testid=space-checkin-day-select] option').map((o) => o.textContent)).toEqual(['Saturday', 'Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday']);
    expect(select().value).toBe('3');
    expect(q('[data-testid=space-checkin-day-now]')?.textContent).toBe(en('coach.ci.space.current', { day: 'Wednesday' }));
    await choose('[data-testid=space-checkin-day-select]', '4');
    expect(repo.setSpaceDay).toHaveBeenCalledWith(GYM_ID, 4);
    expect(q('[data-testid=space-checkin-day-ok]')?.textContent).toContain(en('coach.ci.space.saved', { day: 'Thursday' }));
    expect(select().value).toBe('4');
    expect(q('[data-testid=space-checkin-day-now]')?.textContent).toBe(en('coach.ci.space.current', { day: 'Thursday' }));
  });
  it('goes back to the known day when a save fails', async () => {
    const repo = fakeRepo({ checkinDays: days(3), setSpaceDay: vi.fn(() => Promise.resolve(failed({ kind: 'offline' }))) });
    await mount(<SpaceCheckinDayPanel gym={coach} coaching={repo} online />);
    await choose('[data-testid=space-checkin-day-select]', '1');
    expect(q('[data-testid=space-checkin-day-error]')).not.toBeNull();
    expect(select().value).toBe('3');
    expect(q('[data-testid=space-checkin-day-now]')?.textContent).toContain('Wednesday');
  });
  it('keeps the prompt when the saved day can\'t be read, and saves like before', async () => {
    const repo = fakeRepo({ checkinDays: vi.fn(() => Promise.resolve(failed({ kind: 'server' }))) });
    await mount(<SpaceCheckinDayPanel gym={coach} coaching={repo} online />);
    expect(qa('[data-testid=space-checkin-day-select] option').map((o) => o.textContent)).toEqual([en('coach.ci.space.choose'), 'Saturday', 'Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday']);
    expect(q('[data-testid=space-checkin-day-now]')).toBeNull();
    expect(select().disabled).toBe(false);
    await choose('[data-testid=space-checkin-day-select]', '4');
    expect(repo.setSpaceDay).toHaveBeenCalledWith(GYM_ID, 4);
    expect(q('[data-testid=space-checkin-day-ok]')?.textContent).toContain(en('coach.ci.space.saved', { day: 'Thursday' }));
  });
  it('shows a refusal or a failed call, and is disabled offline; Arabic works', async () => {
    await mount(<SpaceCheckinDayPanel gym={coach} coaching={fakeRepo({ setSpaceDay: vi.fn(() => Promise.resolve(ok({ ok: false, error: 'invalid' }))) })} online />);
    await choose('[data-testid=space-checkin-day-select]', '1');
    expect(q('[data-testid=space-checkin-day-error]')?.textContent).toContain(messageTables.en['coach.err.invalid']);
    await mount(<SpaceCheckinDayPanel gym={coach} coaching={fakeRepo({ setSpaceDay: vi.fn(() => Promise.resolve(failed({ kind: 'offline' }))) })} online />);
    await choose('[data-testid=space-checkin-day-select]', '1');
    expect(q('[data-testid=space-checkin-day-error]')).not.toBeNull();
    await mount(<SpaceCheckinDayPanel gym={coach} coaching={fakeRepo()} online={false} />, 'ar');
    expect(select().disabled).toBe(true);
    expect(q('h2')?.textContent).toBe(messageTables.ar['coach.ci.space.title']);
    expect(q('[data-testid=space-checkin-day-now]')?.textContent).toBe(messageTables.ar['coach.ci.space.current'].replace('{day}', 'الجمعة'));
  });
});
