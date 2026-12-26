import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { ok } from '../src/core/result';
import type { MediaRepository } from '../src/exercises/media';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import type { ManagedGym } from '../src/gyms/gyms';
import { I18nContext, makeI18n, translate, type MessageKey } from '../src/i18n';
import type { Member, MembersRepository } from '../src/members/members';
import { PlanPage } from '../src/pages/PlanPage';
import { resetToTemplate, targetDiffs } from '../src/plans/templateDiff';
import type { Plan, PlanExercise } from '../src/plans/model';
import type { PlansRepository } from '../src/plans/plans';
import type { TemplatesRepository } from '../src/plans/templates';
import type { ExercisePoint, Progress, ProgressRepository } from '../src/progress/progress';
type Lang = 'en' | 'ar';
import { MemberProgress } from '../src/ui/MemberProgress';
import { fakeSections } from './fakeSections';

const GYM = 'b0000000-0000-4000-8000-000000000001';
const id = (n: number) => `a0000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const gym: ManagedGym = { id: GYM, name: 'Power Gym', role: 'owner', permissions: ALL_PERMISSIONS, allTrainees: true, logoPath: null, historyAfterEnd: 'readable', brandColor: null, kind: 'gym', memberCount: 2 };
const en = (key: MessageKey, p?: Record<string, string | number>) => translate('en', key, p);
const member = (n: number, name: string, over: Partial<Member> = {}): Member => ({ id: id(n), name, role: 'trainee', status: 'active', permissions: { editTargets: false, editPlan: false, buildOwnPlan: false }, joinedAt: null, endedAt: null, createdAt: new Date(), staffPermissions: null, allTrainees: null, invite: { state: 'none' }, ...over });
const people = [member(1, 'Ahmed'), member(3, 'Hana', { status: 'ended' })];
const run = (over: Partial<PlanExercise> = {}): PlanExercise => ({ id: 'ex-run', name: { ar: 'جري', en: 'Run' }, sets: 1, reps: 1, rest: 60, step: 2.5, superset: false, unit: 'cardio', secs: 1800, meters: 5000, ...over });
/** Without the default 30 minutes and 5 km. */
const planRun = (target: Partial<PlanExercise>): PlanExercise => ({
  ...(Object.fromEntries(Object.entries(run()).filter(([k]) => k !== 'secs' && k !== 'meters')) as unknown as PlanExercise),
  ...target,
});
const planOf = (...exercises: PlanExercise[]): Plan => ({ days: [{ id: 'day-1', name: { ar: 'يوم', en: 'Day' }, exercises }] });
const point = (over: Partial<ExercisePoint> = {}): ExercisePoint => ({ sessionId: 's1', exerciseId: 'ex-run', finishedAt: new Date('2026-12-12T10:00:00Z'), topWeight: 0, repsAtTop: 1, isRecord: false, cardioSecs: 1780, cardioMeters: 5000, isCardio: true, rounds: 1, rirAtTop: null, warmupSets: 0, ...over });
const media = { load: vi.fn(() => Promise.resolve(ok({ pictures: new Map(), videos: new Map(), steps: new Set() }))), customExercises: vi.fn(() => Promise.resolve(ok([]))), describe: vi.fn() } as unknown as MediaRepository;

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

async function mount(plan: Plan, { memberId = id(1), last = [], lang = 'en' }: { memberId?: string; last?: ExercisePoint[]; lang?: Lang } = {}) {
  const save = vi.fn<PlansRepository['save']>(() => Promise.resolve(ok({ version: 3 })));
  const plans = { get: vi.fn(() => Promise.resolve(ok({ plan, version: 2, unreadable: false, updatedBy: null, updatedAt: null }))), save } as unknown as PlansRepository;
  const members = { list: vi.fn(() => Promise.resolve(ok(people))) } as unknown as MembersRepository;
  const templates = { list: vi.fn(() => Promise.resolve(ok([]))), link: vi.fn(() => Promise.resolve(ok({ templateId: null, templateVersion: null }))) } as unknown as TemplatesRepository;
  const progress = { lastTopSets: vi.fn(() => Promise.resolve(ok(new Map(last.map((p) => [p.exerciseId, p]))))) } as unknown as ProgressRepository;
  await act(() => {
    render(<I18nContext.Provider value={makeI18n(lang)}><PlanPage gym={gym} memberId={memberId} members={members} plans={plans} templates={templates} media={media} sections={fakeSections().repo} progress={progress} cloudName={null} online /></I18nContext.Provider>, host);
  });
  await flush();
  return save;
}

const q = (selector: string) => host.querySelector<HTMLInputElement>(selector);
const field = (key: MessageKey) => q(`input[aria-label="${en(key, { name: 'Run' })}"]`);
const time = () => field('cardio.timeFor');
const distance = () => field('cardio.distanceFor');
const unit = () => q(`select[aria-label="${en('cardio.unitFor', { name: 'Run' })}"]`);
const button = (label: string) => {
  const b = [...host.querySelectorAll('button')].find((x) => x.textContent.trim() === label || x.getAttribute('aria-label') === label);
  if (!b) throw new Error(`no button ${label}`);
  return b;
};
const click = async (label: string) => {
  await act(() => { button(label).click(); });
  await flush();
};
const send = async (el: Element | null, value: string | null, ...events: string[]) => {
  if (!el) throw new Error('no field');
  // Typed once; the events that follow read what the field then shows.
  if (value !== null) (el as HTMLInputElement).value = value;
  for (const name of events) {
    await act(() => {
      el.dispatchEvent(new Event(name, { bubbles: name !== 'blur' }));
    });
  }
};
const type = (el: Element | null, value: string) => send(el, value, 'input', 'change', 'blur');
const saved = (save: Awaited<ReturnType<typeof mount>>) => save.mock.calls[0]?.[2].days[0]?.exercises[0];

describe('a cardio exercise in the plan', () => {
  it('has time, distance and km/m, rounds; no weight; the help and the last result', async () => {
    await mount(planOf(run()), { last: [point()] });
    expect(time()?.value).toBe('30:00');
    expect(distance()?.value).toBe('5');
    expect(distance()?.type).toBe('text');
    expect(distance()?.inputMode).toBe('decimal');
    // A phone's number pad has no colon.
    expect(time()?.inputMode).toBe('text');
    expect(unit()?.value).toBe('km');
    expect(q('td[data-label="Rounds"]')).not.toBeNull();
    // The target as text in the row, its fields in the line under it; no empty step and unit.
    expect(q('td[data-label="Target"]')?.textContent).toBe('5 km in under 30 min');
    expect(q('.coach-row .cardio-line input')).not.toBeNull();
    expect(q('td[data-label="Weight step"]')).toBeNull();
    expect(host.textContent).toContain(en('cardio.newApp'));
    expect(q('.coach-last')?.textContent).toBe('Last: 5 km · 29:40 · 12 Dec 2026');
    await click(en('coach.addNoteFor', { name: 'Run' }));
    expect(q('textarea')).not.toBeNull();
    expect(host.textContent).not.toContain(en('coach.weight'));
  });

  it.each(['stair_climber', 'jump_rope'])('%s asks for a time only', async (exId) => {
    const save = await mount(planOf(planRun({ id: exId, secs: 1800 })));
    expect(distance()).toBeNull();
    expect(unit()).toBeNull();
    await type(time(), '');
    expect(q('[role="alert"].errt')?.textContent).toContain(en('cardio.timeFormat'));
    expect(button(en('plan.save')).disabled).toBe(true);
    await type(time(), '8:00');
    await click(en('plan.save'));
    expect(saved(save)).toMatchObject({ id: exId, secs: 480 });
  });

  it('a distance saved before on a time-only exercise stays visible, and can be cleared', async () => {
    const save = await mount(planOf(run({ id: 'jump_rope' })));
    expect(distance()?.value).toBe('5');
    await type(distance(), '');
    expect(distance()).toBeNull();
    await click(en('plan.save'));
    expect(saved(save)).not.toHaveProperty('meters');
  });

  it('writes a typed target when the field is left, and saves it', async () => {
    const save = await mount(planOf(run()));
    await type(time(), '٣١:٣٠');
    await type(distance(), '7,25');
    expect(time()?.value).toBe('31:30');
    expect(distance()?.value).toBe('7.25');
    await click(en('plan.save'));
    expect(saved(save)).toEqual(run({ secs: 1890, meters: 7250 }));
  });

  it('emptying a field turns it off; the last one keeps the stored value and Save off', async () => {
    const save = await mount(planOf(run()));
    await type(time(), '');
    expect(time()?.value).toBe('');
    await type(distance(), '');
    expect(q('[role="alert"].errt')?.textContent).toContain(en('cardio.needOne'));
    expect(distance()?.getAttribute('aria-invalid')).toBe('true');
    expect(distance()?.getAttribute('aria-describedby')).toBe(q('[role="alert"].errt')?.id);
    expect(button(en('plan.save')).disabled).toBe(true);
    expect(host.textContent).toContain(en('cardio.fixToSave', { day: 'Day' }));
    await click(en('plan.undo'));
    expect([time()?.value, distance()?.value]).toEqual(['30:00', '5']);
    expect(save).not.toHaveBeenCalled();
  });

  it.each(['1,000', 'far', '0', '<img src=x onerror=alert(1)>', '9'.repeat(400)])('invalid distance %s stays, with a message, and is not saved', async (text) => {
    const save = await mount(planOf(run()));
    await type(distance(), text);
    expect(distance()?.value).toBe(text);
    expect(distance()?.getAttribute('aria-invalid')).toBe('true');
    expect(q('[role="alert"].errt')).not.toBeNull();
    expect(button(en('plan.save')).disabled).toBe(true);
    expect(q('[onerror]')).toBeNull();
    expect(save).not.toHaveBeenCalled();
  });

  it('a value still being typed is saved too, never dropped', async () => {
    const save = await mount(planOf(run()));
    await send(time(), '45', 'input');
    expect(button(en('plan.save')).disabled).toBe(false);
    await click(en('plan.save'));
    expect(saved(save)).toEqual(run({ secs: 2700 }));
  });

  it('Undo clears what was typed, readable or not', async () => {
    await mount(planOf(run()));
    await type(time(), '25:00');
    await type(distance(), 'abc');
    await click(en('plan.undo'));
    expect(time()?.value).toBe('30:00');
    expect(distance()?.value).toBe('5');
    expect(host.querySelector('[role="alert"]')).toBeNull();
  });

  it('changes km to m and back, keeping the distance', async () => {
    const save = await mount(planOf(run({ meters: 2004, inMeters: true })));
    expect(distance()?.value).toBe('2004');
    await send(unit(), 'km', 'change');
    expect(distance()?.value).toBe('2');
    await send(unit(), 'm', 'change');
    expect(distance()?.value).toBe('2000');
    await click(en('plan.save'));
    expect(saved(save)).toEqual(run({ meters: 2000, inMeters: true }));
  });

  it('adds from the library with its own target, and an own cardio exercise', async () => {
    const save = await mount(planOf());
    await click(en('plan.addExercise'));
    await click(en('pick.addName', { name: 'Rowing machine' }));
    await click(en('plan.addExercise'));
    await click(en('pick.own'));
    await type(q('#own-en'), 'Sled');
    expect(host.textContent).toContain(en('pick.kindHint'));
    await act(() => { q('input[name="own-kind"]:not(:checked)')?.click(); });
    await click(en('pick.addOwn'));
    await click(en('plan.save'));
    const added = save.mock.calls[0]?.[2].days[0]?.exercises ?? [];
    expect(added[0]).toMatchObject({ id: 'rowing_machine', unit: 'cardio', sets: 1, reps: 1, rest: 60, meters: 2000, inMeters: true });
    expect(added[0]).not.toHaveProperty('secs');
    expect(added[1]).toMatchObject({ unit: 'cardio', sets: 1, reps: 1, rest: 60, secs: 1200 });
    for (const e of added) {
      expect(e).not.toHaveProperty('top');
      expect(e).not.toHaveProperty('targetWeight');
    }
  });

  it('staff who only read it keep the text', async () => {
    await mount(planOf(run()), { memberId: id(3) });
    expect(time()).toBeNull();
    expect(host.textContent).toContain('5 km in under 30 min');
    expect(host.textContent).toContain(en('cardio.newApp'));
  });

  it('works in Arabic', async () => {
    await mount(planOf(run()), { lang: 'ar', last: [point()] });
    expect(host.textContent).toContain(translate('ar', 'cardio.newApp'));
    expect(q('td[data-label="الجولات"]')).not.toBeNull();
    expect(q('.coach-last bdi')?.textContent).toBe('5 كم · 29:40');
  });

  it('Reset brings back the template target, the other way round too', () => {
    const template = planOf(planRun({ meters: 2000, inMeters: true }));
    const mine = planOf(planRun({ secs: 900 }));
    const diff = targetDiffs(mine, template).get('day-1/ex-run');
    if (!diff) throw new Error('no diff');
    const reset = resetToTemplate(mine, diff);
    expect(reset.ok && reset.plan.days[0]?.exercises[0]).toEqual({ id: 'ex-run', name: run().name, sets: 1, reps: 1, rest: 60, step: 2.5, superset: false, unit: 'cardio', meters: 2000, inMeters: true });
  });
});

describe('member progress with cardio', () => {
  const summary = { level: 'beginner' as const, bestLevel: 'beginner' as const, streakWeeks: 0, comeback: false, weeksToNext: 4, workoutsTotal: 3, firstWorkoutAt: null, lastWorkoutAt: null };
  const at = (day: number) => new Date(Date.UTC(2026, 11, day));
  async function show(points: ExercisePoint[], plan = planOf(run()), lang: Lang = 'en') {
    const data: Progress = { summary, weeks: [], workouts: [], recent: [], points };
    const progress = { load: vi.fn(() => Promise.resolve(ok(data))) } as unknown as ProgressRepository;
    const plans = { get: vi.fn(() => Promise.resolve(ok({ plan }))) } as unknown as PlansRepository;
    await act(() => {
      render(<I18nContext.Provider value={makeI18n(lang)}><MemberProgress gym={gym} member={member(1, 'Ahmed')} progress={progress} plans={plans} media={media} cloudName={null} /></I18nContext.Provider>, host);
    });
    await flush();
  }
  const rows = () => [...host.querySelectorAll('tbody tr')].map((r) => r.textContent);

  it('shows the latest and best round with pace and rounds; only cardio is not empty; no records', async () => {
    await show([point({ sessionId: 'a', finishedAt: at(1), cardioSecs: 1860, rounds: 3 }), point({ sessionId: 'b', finishedAt: at(5), cardioMeters: 4000, cardioSecs: 1500, rounds: 2, isRecord: true })]);
    expect(host.textContent).not.toContain(en('prog.exTitle'));
    expect(host.textContent).not.toContain(en('prog.records', { count: 1 }));
    expect(rows()[0]).toContain('4 km · 25:00 · 6:15 /km');
    expect(rows()[0]).toContain('5 km · 31:00 · 6:12 /km');
    expect(host.querySelector('path.line')?.closest('svg')?.getAttribute('aria-label')).toBe(en('prog.cardioChartKm', { exercise: 'Run', first: 5, last: 4 }));
    expect(host.querySelector('rect.record')).toBeNull();
  });

  it('draws minutes when no workout has a distance, and says Done for a bare set', async () => {
    await show([point({ sessionId: 'a', finishedAt: at(1), cardioMeters: null, cardioSecs: 600 }), point({ sessionId: 'b', finishedAt: at(2), cardioMeters: null, cardioSecs: null, topWeight: 20 })]);
    expect(rows()[0]).toContain(en('cardio.done'));
    expect(host.querySelector('path.line')?.closest('svg')?.getAttribute('aria-label')).toBe(en('prog.cardioChartMin', { exercise: 'Run', first: 10, last: 10 }));
  });

  it('only bare sets: no chart, "Done" in the table', async () => {
    await show([point({ cardioMeters: null, cardioSecs: null })]);
    expect(host.querySelector('.chart path.line')).toBeNull();
    expect(rows().at(-1)).toContain(en('cardio.done'));
  });

  it('keeps weights and cardio apart', async () => {
    await show([point(), point({ exerciseId: 'flat_db_press', isCardio: false, cardioSecs: null, cardioMeters: null, topWeight: 20, repsAtTop: 8 })], planOf(run()), 'ar');
    expect(host.textContent).toContain(translate('ar', 'prog.exTitle'));
    expect(host.textContent).toContain(translate('ar', 'prog.cardioTitle'));
    expect(host.textContent).toContain('أرقام الوزن القياسية');
    expect([...host.querySelectorAll('#ex-pick option')].map((o) => o.getAttribute('value'))).toEqual(['flat_db_press']);
    expect([...host.querySelectorAll('#cardio-pick option')].map((o) => o.getAttribute('value'))).toEqual(['ex-run']);
  });
});
