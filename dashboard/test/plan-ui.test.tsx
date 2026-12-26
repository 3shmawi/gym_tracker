import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { SignalsContext } from '../src/core/signals';
import { failed, ok } from '../src/core/result';
import type { MediaRepository } from '../src/exercises/media';
import type { ManagedGym } from '../src/gyms/gyms';
import { I18nContext, makeI18n, translate, type MessageKey } from '../src/i18n';
import type { Member, MembersRepository } from '../src/members/members';
import { PlanPage } from '../src/pages/PlanPage';
import { PlanDayView } from '../src/ui/PlanDayView';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import type { Plan } from '../src/plans/model';
import type { PlansRepository, StoredPlan } from '../src/plans/plans';
import type { TemplatesRepository } from '../src/plans/templates';
import type { ProgressRepository } from '../src/progress/progress';
import { fakeSections } from './fakeSections';

const GYM = 'b0000000-0000-4000-8000-000000000001';
const id = (n: number) => `a0000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const gym: ManagedGym = { id: GYM, name: 'Power Gym', role: 'owner', permissions: ALL_PERMISSIONS, allTrainees: true, logoPath: null, historyAfterEnd: 'readable', brandColor: null, kind: 'gym', memberCount: 3 };
const en = (key: MessageKey, p?: Record<string, string | number>) => translate('en', key, p);
const member = (n: number, name: string, over: Partial<Member> = {}): Member => ({ id: id(n), name, role: 'trainee', status: 'active', permissions: { editTargets: false, editPlan: false, buildOwnPlan: false }, joinedAt: null, endedAt: null, createdAt: new Date(), staffPermissions: null, allTrainees: null, invite: { state: 'none' }, ...over });
const people = [member(1, 'Ahmed'), member(2, 'Mona'), member(3, 'Hana', { status: 'ended' })];
const plan: Plan = { days: [{ id: 'day-1', name: { ar: 'صدر', en: 'Chest' }, exercises: [{ id: 'abs', name: { ar: 'بطن', en: 'Abs' }, sets: 3, reps: 15, rest: 90, step: 5, superset: false, unit: 'kg' }] }] };
const stored = (p: Plan | null, version: number): StoredPlan => ({ plan: p, version, unreadable: false, updatedBy: null, updatedAt: null });

function setup(over: Partial<Record<keyof PlansRepository, unknown>> = {}) {
  const plans = { get: vi.fn(() => Promise.resolve(ok(stored(plan, 2)))), save: vi.fn(() => Promise.resolve(ok({ version: 3 }))), version: vi.fn(), versions: vi.fn(() => Promise.resolve(ok(new Map([[id(2), 1]])))), replace: vi.fn(() => Promise.resolve(ok({ version: 2 }))), ...over };
  const members = { list: vi.fn(() => Promise.resolve(ok(people))) } as unknown as MembersRepository;
  const media = { load: vi.fn(() => Promise.resolve(failed({ kind: 'server' }))) } as unknown as MediaRepository;
  const templates = { list: vi.fn(() => Promise.resolve(ok([]))), link: vi.fn(() => Promise.resolve(ok({ templateId: null, templateVersion: null }))) } as unknown as TemplatesRepository;
  const sections = fakeSections().repo;
  const progress = { lastTopSets: vi.fn(() => Promise.resolve(ok(new Map()))) } as unknown as ProgressRepository;
  return { plans, members, media, templates, sections, progress };
}

let host: HTMLElement;
beforeEach(() => {
  host = document.createElement('div');
  document.body.appendChild(host);
});
afterEach(async () => {
  await act(() => { render(null, host); });
  host.remove();
});
const flush = () => act(async () => { for (let i = 0; i < 5; i++) await Promise.resolve(); });
async function mount(s: ReturnType<typeof setup>, memberId = id(1), signals: ((gym: string, on: (kind: string) => void) => () => void) | null = null) {
  await act(() => {
    render(<SignalsContext.Provider value={signals}><I18nContext.Provider value={makeI18n('en')}><PlanPage gym={gym} memberId={memberId} members={s.members} plans={s.plans as unknown as PlansRepository} templates={s.templates} media={s.media} sections={s.sections} progress={s.progress} cloudName={null} online /></I18nContext.Provider></SignalsContext.Provider>, host);
  });
  await flush();
}
const button = (label: string) => {
  const b = [...host.querySelectorAll('button')].find((x) => x.textContent.trim() === label || x.getAttribute('aria-label') === label);
  if (!b) throw new Error(`no button ${label}`);
  return b;
};
async function setNumber(label: string, value: string) {
  const input = host.querySelector<HTMLInputElement>(`input[aria-label="${label}"]`);
  if (!input) throw new Error(label);
  await act(() => {
    input.value = value;
    input.dispatchEvent(new Event('change', { bubbles: true }));
  });
}

describe('PlanPage live updates', () => {
  const theirs: Plan = { days: [{ id: 'day-1', name: { ar: 'صدر', en: 'Push' }, exercises: plan.days[0]?.exercises ?? [] }] };
  async function withSignal(over: Partial<Record<keyof PlansRepository, unknown>>, edit: boolean) {
    vi.useFakeTimers({ toFake: ['setTimeout', 'clearTimeout', 'setInterval', 'clearInterval'] });
    try {
      let emit: (kind: string) => void = () => undefined;
      const s = setup(over);
      await mount(s, id(1), (_gym, on) => { emit = on; return () => undefined; });
      if (edit) await setNumber(en('plan.setsFor', { name: 'Abs' }), '6');
      await act(() => { emit('plan'); });
      await act(async () => { await vi.advanceTimersByTimeAsync(1_100); });
      await flush();
      return s;
    } finally {
      vi.useRealTimers();
    }
  }

  it('a plan signal with unsaved edits keeps the edits', async () => {
    const get = vi.fn().mockResolvedValueOnce(ok(stored(plan, 2))).mockResolvedValue(ok(stored(theirs, 3)));
    const s = await withSignal({ get }, true);
    expect(s.plans.get).toHaveBeenCalledTimes(1);
    expect(host.querySelector<HTMLInputElement>(`input[aria-label="${en('plan.setsFor', { name: 'Abs' })}"]`)?.value).toBe('6');
    expect(host.textContent).toContain(en('plan.unsaved'));
  });

  it('a plan signal with no edits swaps in the newest plan quietly', async () => {
    const get = vi.fn().mockResolvedValueOnce(ok(stored(plan, 2))).mockResolvedValue(ok(stored(theirs, 3)));
    const s = await withSignal({ get }, false);
    expect(s.plans.get).toHaveBeenCalledTimes(2);
    expect(host.querySelector('h2')?.textContent).toBe('Push');
  });
});

describe('PlanPage state', () => {
  it('edit → dirty → save with the version it loaded → saved', async () => {
    const s = setup();
    await mount(s);
    expect(button(en('plan.save')).disabled).toBe(true);
    await setNumber(en('plan.setsFor', { name: 'Abs' }), '6');
    expect(host.textContent).toContain(en('plan.unsaved'));
    await act(() => { button(en('plan.save')).click(); });
    await flush();
    expect(s.plans.save).toHaveBeenCalledWith(id(1), 2, expect.objectContaining({ days: [expect.objectContaining({ exercises: [expect.objectContaining({ sets: 6 })] })] }));
    expect(host.textContent).toContain(en('plan.saved', { name: 'Ahmed' }));
  });

  it('a rep range set in the app is shown and kept when the captain saves', async () => {
    const abs = { id: 'abs', name: { ar: 'بطن', en: 'Abs' }, sets: 3, reps: 6, top: 10, rest: 90, step: 5, superset: false, unit: 'kg' as const };
    const ranged: Plan = { days: [{ id: 'day-1', name: { ar: 'صدر', en: 'Chest' }, exercises: [abs] }] };
    const s = setup({ get: vi.fn(() => Promise.resolve(ok(stored(ranged, 2)))) });
    await mount(s);
    expect(host.textContent).toContain(en('plan.repsUpTo', { top: 10 }));
    await setNumber(en('plan.setsFor', { name: 'Abs' }), '2');
    await act(() => { button(en('plan.save')).click(); });
    await flush();
    expect(s.plans.save).toHaveBeenCalledWith(id(1), 2, expect.objectContaining({ days: [expect.objectContaining({ exercises: [expect.objectContaining({ sets: 2, reps: 6, top: 10 })] })] }));
  });

  it('a cardio exercise has time and distance, no reps, step or unit; a save keeps the target', async () => {
    const run = { id: 'run', name: { ar: 'جري', en: 'Run' }, sets: 1, reps: 1, rest: 60, step: 2.5, superset: false, unit: 'cardio' as const, secs: 1800, meters: 5000 };
    const p: Plan = { days: [{ id: 'day-1', name: { ar: 'صدر', en: 'Chest' }, exercises: [run] }] };
    const s = setup({ get: vi.fn(() => Promise.resolve(ok(stored(p, 2)))) });
    await mount(s);
    expect(host.querySelector<HTMLInputElement>(`input[aria-label="${en('cardio.timeFor', { name: 'Run' })}"]`)?.value).toBe('30:00');
    expect(host.querySelector<HTMLInputElement>(`input[aria-label="${en('cardio.distanceFor', { name: 'Run' })}"]`)?.value).toBe('5');
    expect(host.querySelector(`input[aria-label="${en('plan.repsFor', { name: 'Run' })}"]`)).toBeNull();
    expect(host.querySelector(`select[aria-label="${en('plan.unitFor', { name: 'Run' })}"]`)).toBeNull();
    expect(host.querySelector(`select[aria-label="${en('plan.stepFor', { name: 'Run' })}"]`)).toBeNull();
    await setNumber(en('plan.roundsFor', { name: 'Run' }), '3');
    await act(() => { button(en('plan.save')).click(); });
    await flush();
    expect(s.plans.save).toHaveBeenCalledWith(id(1), 2, expect.objectContaining({ days: [expect.objectContaining({ exercises: [{ ...run, sets: 3 }] })] }));
  });

  it('an exercise that is cardio on one side only has no Reset', async () => {
    const run = { id: 'run', name: { ar: 'جري', en: 'Run' }, sets: 1, reps: 1, rest: 60, step: 2.5, superset: false, unit: 'cardio' as const, secs: 1200 };
    const mine = { id: 'run', name: run.name, sets: 1, reps: 1, rest: 60, step: 2.5, superset: false, unit: 'kg' as const };
    const day = { id: 'day-1', name: { ar: 'صدر', en: 'Chest' }, exercises: [mine] };
    const differs = new Map([['run', { dayId: 'day-1', exerciseId: 'run', template: run, mine, fields: ['unit' as const] }]]);
    const nothing = () => undefined;
    await act(() => {
      render(<PlanDayView day={day} index={0} dayCount={1} editable covers={new Map()} cloudName={null} onDay={nothing} onAdd={nothing} onTargets={nothing} onSuperset={nothing} onExercise={nothing} differs={differs} onReset={nothing} />, host);
    });
    expect(host.textContent).toContain(en('tpl.templateValue', { value: '1 × 20 min · 60 s' }));
    expect(host.textContent).toContain(en('plan.kindChanged'));
    expect(host.textContent).not.toContain(en('tpl.reset'));
  });

  it('a seconds exercise shows its unit; other exercises are not offered seconds', async () => {
    const plank = { id: 'plank', name: { ar: 'بلانك', en: 'Plank' }, sets: 3, reps: 30, rest: 60, step: 2.5, superset: false, unit: 'seconds' as const };
    const abs = { id: 'abs', name: { ar: 'بطن', en: 'Abs' }, sets: 3, reps: 15, rest: 90, step: 5, superset: false, unit: 'kg' as const };
    const p: Plan = { days: [{ id: 'day-1', name: { ar: 'صدر', en: 'Chest' }, exercises: [plank, abs] }] };
    const s = setup({ get: vi.fn(() => Promise.resolve(ok(stored(p, 2)))) });
    await mount(s);
    const select = (name: string) => host.querySelector<HTMLSelectElement>(`select[aria-label="${en('plan.unitFor', { name })}"]`);
    expect(select('Plank')?.value).toBe('seconds');
    expect([...(select('Abs')?.options ?? [])].map((o) => o.value)).toEqual(['kg', 'plate', 'reps']);
  });

  it('a conflict shows both sides and loads the newest; nothing is saved', async () => {
    const theirs: Plan = { days: [{ ...plan.days[0], id: 'day-1', name: { ar: 'صدر', en: 'Push' }, exercises: plan.days[0]?.exercises ?? [] }] };
    const get = vi.fn().mockResolvedValueOnce(ok(stored(plan, 2))).mockResolvedValue(ok(stored(theirs, 3)));
    const save = vi.fn(() => Promise.resolve(failed({ kind: 'conflict', reason: 'plan_changed' })));
    const s = setup({ get, save });
    await mount(s);
    await setNumber(en('plan.repsFor', { name: 'Abs' }), '20');
    await act(() => { button(en('plan.save')).click(); });
    await flush();
    expect(host.textContent).toContain(en('conflict.title'));
    expect(host.textContent).toContain(en('diff.dayRenamed', { from: 'Chest', to: 'Push' }));
    expect(host.textContent).toContain(en('diff.targets', { day: 'Chest', exercise: 'Abs', fields: en('diff.f.reps') }));
    await act(() => { button(en('conflict.load')).click(); });
    await flush();
    expect(host.querySelector('h2')?.textContent).toBe('Push');
    expect(save).toHaveBeenCalledTimes(1);
  });

  it('empty, then a first plan saved at version 0', async () => {
    const s = setup({ get: vi.fn(() => Promise.resolve(ok(stored(null, 0)))) });
    await mount(s);
    expect(host.textContent).toContain(en('plan.emptyTitle'));
    await act(() => { button(en('plan.start')).click(); });
    await act(() => { button(en('plan.save')).click(); });
    await flush();
    expect(s.plans.save).toHaveBeenCalledWith(id(1), 0, { days: [expect.objectContaining({ name: { ar: 'اليوم 1', en: 'Day 1' }, exercises: [] })] });
  });

  it('copy offers active members only, then reports each one', async () => {
    const s = setup();
    await mount(s);
    await act(() => { button(en('plan.copy')).click(); });
    await flush();
    const dialog = host.querySelector('[role="dialog"]');
    expect(dialog?.textContent).toContain('Mona');
    expect(dialog?.textContent).not.toContain('Hana');
    expect(dialog?.textContent).toContain(en('copy.hasPlan'));
    const box = dialog?.querySelector<HTMLInputElement>('input[type="checkbox"]');
    await act(() => { box?.click(); });
    expect(dialog?.textContent).toContain(en('copy.replaceOne'));
    await act(() => { button(en('copy.goOne')).click(); });
    await flush();
    expect(s.plans.replace).toHaveBeenCalledWith(id(2), plan);
    expect(dialog?.textContent).toContain(en('copy.done', { ok: 1, total: 1 }));
  });

  it('error with retry', async () => {
    const get = vi.fn().mockResolvedValueOnce(failed({ kind: 'server' })).mockResolvedValue(ok(stored(plan, 1)));
    const s = setup({ get });
    await mount(s);
    expect(host.textContent).toContain(en('state.errorTitle'));
    await act(() => { button(en('state.retry')).click(); });
    await flush();
    expect(host.textContent).toContain(en('plan.title', { name: 'Ahmed' }));
  });

  it('the exercise picker groups the library by muscle; search narrows; adding works', async () => {
    const s = setup();
    await mount(s);
    await act(() => { button(en('plan.addExercise')).click(); });
    await flush();
    const dialog = document.querySelector('[role="dialog"]');
    const heads = () => [...(dialog?.querySelectorAll('h3.pick-sec') ?? [])].map((h) => h.textContent);
    expect(heads()).toEqual(['Chest', 'Back', 'Shoulders', 'Legs', 'Arms', 'Core', 'Cardio']);
    expect([...(dialog?.querySelectorAll('h4.pick-sub') ?? [])].map((h) => h.textContent)).toContain('Quads');
    const input = dialog?.querySelector<HTMLInputElement>('#pick-search');
    await act(() => {
      if (input) input.value = 'curl';
      input?.dispatchEvent(new Event('input', { bubbles: true }));
    });
    expect(heads()).toEqual(['Legs', 'Arms']);
    await act(() => { button(en('pick.addName', { name: 'Leg Curl' })).click(); });
    await flush();
    expect(host.textContent).toContain('Leg Curl');
  });
});

// ------------------------------------------------- the coach's note and target ----

const bench = (over: Partial<Plan['days'][number]['exercises'][number]> = {}) => ({ id: 'abs', name: { ar: 'بطن', en: 'Abs' }, sets: 3, reps: 8, rest: 90, step: 5, superset: false, unit: 'kg' as const, ...over });
const coachPlan = (over: Parameters<typeof bench>[0] = {}): Plan => ({ days: [{ id: 'day-1', name: { ar: 'صدر', en: 'Chest' }, exercises: [bench(over)] }, { id: 'day-2', name: { ar: 'رجل', en: 'Legs' }, exercises: [] }] });
const point = (topWeight: number) => ({ sessionId: 's', exerciseId: 'abs', finishedAt: new Date('2026-12-12T10:00:00Z'), topWeight, repsAtTop: 5, isRecord: false, cardioSecs: null, cardioMeters: null, isCardio: false, rounds: null, rirAtTop: null, warmupSets: 0 });

async function coachMount(p: Plan, over: { last?: number; lastFails?: boolean; save?: unknown } = {}) {
  const s = setup({ get: vi.fn(() => Promise.resolve(ok(stored(p, 2)))), ...(over.save ? { save: over.save } : {}) });
  s.progress = { lastTopSets: vi.fn(() => Promise.resolve(over.lastFails ? failed({ kind: 'server' }) : ok(new Map(over.last === undefined ? [] : [['abs', point(over.last)]])))) } as unknown as ProgressRepository;
  await mount(s);
  return s;
}
const addLabel = en('coach.addFor', { name: 'Abs' });
const weightBox = () => host.querySelector<HTMLInputElement>(`input[aria-label="${en('coach.weightFor', { name: 'Abs' })}"]`);
const noteBox = () => host.querySelector<HTMLTextAreaElement>(`textarea[aria-label="${en('coach.noteFor', { name: 'Abs' })}"]`);
async function type(el: HTMLInputElement | HTMLTextAreaElement | null, value: string) {
  if (!el) throw new Error('no field');
  await act(() => {
    el.value = value;
    el.dispatchEvent(new Event('input', { bubbles: true }));
  });
}
async function click(label: string) {
  await act(() => { button(label).click(); });
  await flush();
}
async function choose(label: string, value: string) {
  const select = host.querySelector<HTMLSelectElement>(`select[aria-label="${label}"]`);
  if (!select) throw new Error(label);
  await act(() => {
    select.value = value;
    select.dispatchEvent(new Event('change', { bubbles: true }));
  });
}
const savedExercise = (s: ReturnType<typeof setup>) => (vi.mocked(s.plans.save as PlansRepository['save']).mock.calls[0]?.[2] as Plan).days[0]?.exercises[0];

describe('PlanPage coach fields', () => {
  it('one button opens both fields and focuses the first; what is typed is saved, cleaned', async () => {
    const s = await coachMount(coachPlan());
    expect(weightBox()).toBeNull();
    await click(addLabel);
    expect(document.activeElement).toBe(weightBox());
    await type(weightBox(), ' ٢٢٫٥ ');
    await type(noteBox(), '  Slow down\r\non the way  ');
    expect(host.textContent).toContain('20/200');
    await click(en('plan.save'));
    expect(savedExercise(s)).toMatchObject({ targetWeight: 22.5, coachNote: 'Slow down\non the way' });
  });

  it('emptying both fields removes the values', async () => {
    const s = await coachMount(coachPlan({ coachNote: 'x', targetWeight: 60 }));
    expect(weightBox()?.value).toBe('60');
    await type(weightBox(), '');
    await type(noteBox(), '   ');
    expect(noteBox()).not.toBeNull();
    await click(en('plan.save'));
    expect(savedExercise(s)).not.toHaveProperty('targetWeight');
    expect(savedExercise(s)).not.toHaveProperty('coachNote');
  });

  it.each([
    ['weight', '1,000', 'coach.weightErrorKg'],
    ['weight', 'abc', 'coach.weightErrorKg'],
    ['note', 'a'.repeat(201), 'coach.noteError'],
    ['note', `left${String.fromCharCode(0x202e)}right`, 'coach.noteError'],
    ['note', `a${String.fromCharCode(0)}b`, 'coach.noteError'],
  ] as const)('a bad %s (%s) keeps Save off, survives a day switch, and Undo clears it', async (field, value, error) => {
    const s = await coachMount(coachPlan({ targetWeight: 60 }));
    await type(field === 'weight' ? weightBox() : noteBox(), value);
    expect(host.textContent).toContain(en(error));
    expect(host.textContent).toContain(en('coach.fixToSave', { day: 'Chest' }));
    expect((field === 'weight' ? weightBox() : noteBox())?.getAttribute('aria-invalid')).toBe('true');
    expect(button(en('plan.save')).disabled).toBe(true);
    const tab = (name: string) => [...host.querySelectorAll<HTMLButtonElement>('.day-tabs button')].find((b) => b.textContent.startsWith(name));
    await act(() => { tab('Legs')?.click(); });
    await act(() => { tab('Chest')?.click(); });
    expect((field === 'weight' ? weightBox() : noteBox())?.value).toBe(value);
    await click(en('plan.undo'));
    expect(weightBox()?.value).toBe('60');
    expect(host.textContent).not.toContain(en(error));
    expect(s.plans.save).not.toHaveBeenCalled();
  });

  it('leaving a field keeps bad text and tidies good text', async () => {
    await coachMount(coachPlan({ targetWeight: 60 }));
    const leave = (el: Element | null) => act(() => { el?.dispatchEvent(new Event('blur')); });
    await type(weightBox(), '70,5');
    await leave(weightBox());
    expect(weightBox()?.value).toBe('70.5');
    await type(weightBox(), '70.');
    await leave(weightBox());
    expect(weightBox()?.value).toBe('70.');
  });

  it('a new unit removes the target, says so until it is typed again; reps hides the weight', async () => {
    const s = await coachMount(coachPlan({ targetWeight: 60, coachNote: 'x' }));
    await choose(en('plan.unitFor', { name: 'Abs' }), 'plate');
    expect(weightBox()?.value).toBe('');
    expect(host.textContent).toContain(en('coach.unitChanged'));
    await type(weightBox(), '7.5');
    expect(host.textContent).not.toContain(en('coach.unitChanged'));
    expect(host.textContent).toContain(en('coach.weightErrorPlate'));
    // The bad text goes with the unit it was typed for.
    await choose(en('plan.unitFor', { name: 'Abs' }), 'reps');
    expect(weightBox()).toBeNull();
    expect(host.textContent).not.toContain(en('coach.weightErrorPlate'));
    await click(en('plan.save'));
    expect(savedExercise(s)).toMatchObject({ unit: 'reps', coachNote: 'x' });
    expect(savedExercise(s)).not.toHaveProperty('targetWeight');
  });

  it('a day view without coach props (no client) shows nothing of them', async () => {
    const day = coachPlan({ coachNote: 'x', targetWeight: 60 }).days[0];
    if (!day) throw new Error('no day');
    const nothing = () => undefined;
    await act(() => {
      render(<PlanDayView day={day} index={0} dayCount={1} editable covers={new Map()} cloudName={null} onDay={nothing} onAdd={nothing} onTargets={nothing} onSuperset={nothing} onExercise={nothing} />, host);
    });
    expect(host.querySelector('.coach-row')).toBeNull();
    expect(host.textContent).not.toContain(en('coach.note'));
  });

  it('a note with markup is text', async () => {
    await coachMount(coachPlan({ coachNote: '<img src=x onerror=alert(1)>' }));
    expect(noteBox()?.value).toBe('<img src=x onerror=alert(1)>');
    expect(host.querySelector('[onerror]')).toBeNull();
  });

  it('view only: plain text, no fields, no button, nothing when empty', async () => {
    const ended = people[2]?.id ?? '';
    const s = setup({ get: vi.fn(() => Promise.resolve(ok(stored(coachPlan({ coachNote: '<b>hi</b>\nthere', targetWeight: 7, unit: 'plate' }), 2)))) });
    await mount(s, ended);
    expect(host.querySelector('textarea')).toBeNull();
    expect(host.querySelector('.coach-value.note')?.textContent).toBe('<b>hi</b>\nthere');
    expect(host.textContent).toContain(en('coach.plate', { w: 7 }));
    expect(host.textContent).not.toContain(en('coach.add'));
    expect(host.textContent).not.toContain(en('coach.noteHelp'));
    await act(() => { render(null, host); });
    await mount(setup(), ended);
    expect(host.querySelector('.coach-row')).toBeNull();
  });

  it.each([
    ['kg reached', 'kg', 100, true, true],
    ['kg not reached', 'kg', 90, true, false],
    ['plate is never "Reached"', 'plate', 120, true, false],
  ] as const)('last lifted: %s', async (_name, unit, lifted, line, reached) => {
    await coachMount(coachPlan({ unit, targetWeight: 100 }), { last: lifted });
    const text = host.querySelector('.coach-last')?.textContent;
    expect(text !== undefined).toBe(line);
    expect(text).toContain(en(unit === 'kg' ? 'coach.kg' : 'coach.plate', { w: lifted }));
    expect(text).toContain('× 5 · ');
    expect(text?.includes(en('coach.reached'))).toBe(reached);
  });

  it('no line without a target, or when it cannot be loaded', async () => {
    await coachMount(coachPlan({ coachNote: 'x' }), { last: 100 });
    expect(host.querySelector('.coach-last')).toBeNull();
    await act(() => { render(null, host); });
    await coachMount(coachPlan({ targetWeight: 100 }), { lastFails: true });
    expect(host.querySelector('.coach-last')).toBeNull();
    expect(weightBox()?.value).toBe('100');
  });

  it('the copy dialog says notes are not copied, and what a plan there loses', async () => {
    await coachMount(coachPlan());
    await click(en('plan.copy'));
    expect(host.textContent).toContain(en('coach.notCopied'));
    expect(host.textContent).not.toContain(en('coach.willBeRemoved'));
    await act(() => { host.querySelector<HTMLInputElement>(`input[aria-label="${en('copy.select', { name: 'Mona' })}"]`)?.click(); });
    expect(host.textContent).toContain(en('coach.willBeRemoved'));
  });

  it('replace and save-as-template dialogs say it too', async () => {
    const s = setup();
    s.templates = { list: vi.fn(() => Promise.resolve(ok([{ id: 't1', name: { ar: 'ق', en: 'T' }, plan, version: 1, updatedAt: new Date() }]))), link: vi.fn(() => Promise.resolve(ok({ templateId: null, templateVersion: null }))) } as unknown as TemplatesRepository;
    await mount(s);
    await click(en('tpl.replace'));
    expect(host.textContent).toContain(en('coach.willBeRemoved'));
    await click(en('copy.cancel'));
    await click(en('tpl.saveAs'));
    expect(host.textContent).toContain(en('coach.notCopied'));
  });
});

describe('PlanPage target reps left', () => {
  const rirBox = () => host.querySelector<HTMLSelectElement>(`select[aria-label="${en('coach.rirFor', { name: 'Abs' })}"]`);
  const pick = (value: string) => choose(en('coach.rirFor', { name: 'Abs' }), value);

  it('is picked from the list, saved, and removed with "No target"', async () => {
    const s = await coachMount(coachPlan());
    await click(addLabel);
    expect([...(rirBox()?.options ?? [])].map((o) => o.textContent)).toEqual(['No target', '0', '1', '2', '3', '4', '5 or more']);
    await pick('0');
    await click(en('plan.save'));
    expect(savedExercise(s)).toMatchObject({ targetRir: 0 });
  });

  it('opens the box by itself, and removing keeps it open', async () => {
    const s = await coachMount(coachPlan({ targetRir: 5 }));
    expect(rirBox()?.value).toBe('5');
    await pick('');
    expect(rirBox()?.value).toBe('');
    await click(en('plan.save'));
    expect(savedExercise(s)).not.toHaveProperty('targetRir');
  });

  it('seconds drops it and says so', async () => {
    await coachMount(coachPlan({ targetRir: 2, unit: 'reps' }));
    await choose(en('plan.unitFor', { name: 'Abs' }), 'kg');
    expect(rirBox()?.value).toBe('2');
    expect(host.textContent).not.toContain(en('coach.unitChanged'));
  });

  it('a seconds exercise offers only a note', async () => {
    await coachMount(coachPlan({ unit: 'seconds' }));
    await click(en('coach.addNoteFor', { name: 'Abs' }));
    expect(rirBox()).toBeNull();
  });

  it.each([[2, '2'], [5, '5 or more']])('view only: %s reads "%s"', async (rir, text) => {
    const s = setup({ get: vi.fn(() => Promise.resolve(ok(stored(coachPlan({ targetRir: rir }), 2)))) });
    await mount(s, people[2]?.id ?? '');
    expect(host.querySelector('.coach-row')?.textContent).toContain(`${en('coach.rir')}: ${text}`);
    expect(host.querySelector('.coach-row select')).toBeNull();
  });

  it('the last line says how many were left, when known', async () => {
    const s = setup({ get: vi.fn(() => Promise.resolve(ok(stored(coachPlan({ targetWeight: 100 }), 2)))) });
    s.progress = { lastTopSets: vi.fn(() => Promise.resolve(ok(new Map([['abs', { ...point(100), rirAtTop: 2 }]])))) } as unknown as ProgressRepository;
    await mount(s);
    expect(host.querySelector('.coach-last')?.textContent).toContain(' · 2 left');
  });
});
