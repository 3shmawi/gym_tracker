import type { SupabaseClient } from '@supabase/supabase-js';
import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { ok } from '../src/core/result';
import type { MediaRepository } from '../src/exercises/media';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import type { ManagedGym } from '../src/gyms/gyms';
import { I18nContext, makeI18n, translate } from '../src/i18n';
import type { Member } from '../src/members/members';
import * as edit from '../src/plans/edit';
import type { Plan, PlanExercise } from '../src/plans/model';
import type { PlansRepository } from '../src/plans/plans';
import { leftCount } from '../src/progress/left';
import { ProgressRepository, toPoint, toWorkout, weeksFrom, type ExercisePoint, type Progress, type Workout } from '../src/progress/progress';
import { MemberProgress } from '../src/ui/MemberProgress';

const ex = (over: Partial<PlanExercise> = {}): PlanExercise => ({ id: 'abs', name: { ar: 'بطن', en: 'Abs' }, sets: 3, reps: 8, rest: 90, step: 5, superset: false, unit: 'kg', ...over });
const plan = (over: Partial<PlanExercise> = {}): Plan => ({ days: [{ id: 'day-1', name: { ar: 'يوم', en: 'Day' }, exercises: [ex(over)] }] });
const first = (r: edit.EditResult) => (r.ok ? r.plan.days[0]?.exercises[0] : undefined);

describe('setCoachFields: target reps left', () => {
  const set = (p: Plan, rir: number | null) => edit.setCoachFields(p, 'day-1', 'abs', { rir });

  it('sets, removes, and keeps it when not given', () => {
    for (const unit of ['kg', 'plate', 'reps'] as const) for (const v of [0, 5]) expect(first(set(plan({ unit }), v))?.targetRir).toBe(v);
    expect(first(set(plan({ targetRir: 2 }), null))).not.toHaveProperty('targetRir');
    expect(first(edit.setCoachFields(plan({ targetRir: 2 }), 'day-1', 'abs', { note: 'x' }))?.targetRir).toBe(2);
  });

  it('keeps the key order of the other edits', () => {
    const p = plan({ coachNote: 'x', targetWeight: 60, top: 12 });
    const withRir = set(p, 2);
    if (!withRir.ok) throw new Error(withRir.error);
    expect(Object.keys(first(withRir) ?? {})).toEqual(Object.keys(first(edit.setTargets(withRir.plan, 'day-1', 'abs', { sets: 3 })) ?? {}));
  });

  it('refuses what the server would, and units without a target', () => {
    for (const bad of [6, -1, 1.5, Number.NaN]) expect(set(plan(), bad), JSON.stringify(bad)).toEqual({ ok: false, error: 'invalid_coach_field' });
    for (const unit of ['seconds', 'cardio'] as const) expect(set(plan({ unit }), 2), unit).toEqual({ ok: false, error: 'invalid_coach_field' });
  });

  it('goes when the unit becomes seconds', () => {
    expect(first(edit.setTargets(plan({ targetRir: 2 }), 'day-1', 'abs', { unit: 'seconds' }))).not.toHaveProperty('targetRir');
  });
});

describe('progress rows', () => {
  const session = { session_id: 's', day_id: 'day-1', finished_at: '2026-12-10T10:00:00Z', duration_seconds: 100, sets_done: 3, sets_logged: 3, planned_sets: 3, skipped_exercise_ids: [] };
  const point = { session_id: 's', exercise_id: 'abs', finished_at: '2026-12-10T10:00:00Z', top_weight: 100, reps_at_top: 5, is_record: false };
  const hostile = ['2', 9, -1, 1.5, null, {}, true, Number.NaN];

  it('reads warm-ups and reps left', () => {
    expect(toWorkout({ ...session, warmup_sets: 2 })?.warmupSets).toBe(2);
    expect(toPoint({ ...point, warmup_sets: 1, rir_at_top: 0 })).toMatchObject({ warmupSets: 1, rirAtTop: 0 });
  });

  it('missing or bad values are nothing, and never drop the row', () => {
    expect(toWorkout(session)?.warmupSets).toBe(0);
    expect(toPoint(point)).toMatchObject({ warmupSets: 0, rirAtTop: null });
    for (const bad of hostile) expect(toPoint({ ...point, rir_at_top: bad })?.rirAtTop, JSON.stringify(bad)).toBeNull();
    for (const bad of ['2', -1, 1.5, null, {}]) {
      expect(toWorkout({ ...session, warmup_sets: bad })?.warmupSets, JSON.stringify(bad)).toBe(0);
      expect(toPoint({ ...point, warmup_sets: bad })?.warmupSets, JSON.stringify(bad)).toBe(0);
    }
  });

  it('asks the views for the new columns', async () => {
    const columns: string[] = [];
    const query = { eq: () => query, gte: () => query, order: () => query, limit: () => Promise.resolve({ data: [], error: null }), maybeSingle: () => Promise.resolve({ data: null, error: null }) };
    const repo = new ProgressRepository({ from: (table: string) => ({ select: (c: string) => { columns.push(`${table}: ${c}`); return query; } }) } as unknown as SupabaseClient);
    await repo.load('a0000000-0000-4000-8000-000000000001');
    await repo.lastTopSets('a0000000-0000-4000-8000-000000000001');
    expect(columns.filter((c) => c.startsWith('member_session_stats') && c.endsWith(', warmup_sets'))).toHaveLength(1);
    expect(columns.filter((c) => c.startsWith('member_exercise_progress') && c.endsWith(', rir_at_top, warmup_sets'))).toHaveLength(2);
  });
});

describe('words', () => {
  it('counts warm-ups with the right plural in both languages', () => {
    expect(translate('en', 'prog.warmups', { n: 1 })).toBe('1 warm-up set, not counted');
    expect(translate('en', 'prog.warmups', { n: 2 })).toBe('2 warm-up sets, not counted');
    expect(translate('ar', 'prog.warmups', { n: 2 })).toBe('مجموعتين تسخين، مش محسوبين');
    expect(translate('ar', 'prog.warmups', { n: 3 })).toBe('3 مجموعات تسخين، مش محسوبة');
  });

  it('5 is "5+", kept in one piece', () => {
    expect(leftCount('en', 2)).toBe('2');
    expect(leftCount('ar', 5)).toBe('\u20665+\u2069');
  });

  it('never says RIR or RPE', () => {
    for (const lang of ['en', 'ar'] as const) {
      for (const key of ['coach.rir', 'coach.rirHelp', 'coach.rirMax', 'prog.left', 'prog.colLeft', 'prog.leftNote', 'diff.f.targetRir'] as const) expect(translate(lang, key)).not.toMatch(/\b(RIR|RPE)\b/i);
    }
  });
});

describe('MemberProgress', () => {
  const gym: ManagedGym = { id: 'b0000000-0000-4000-8000-000000000001', name: 'Power Gym', role: 'owner', permissions: ALL_PERMISSIONS, allTrainees: true, logoPath: null, historyAfterEnd: 'readable', brandColor: null, kind: 'gym', memberCount: 1 };
  const member: Member = { id: 'a0000000-0000-4000-8000-000000000001', name: 'Ahmed', role: 'trainee', status: 'active', permissions: { editTargets: false, editPlan: false, buildOwnPlan: false }, joinedAt: null, endedAt: null, createdAt: new Date(), staffPermissions: null, allTrainees: null, invite: { state: 'none' } };
  const at = new Date();
  const point = (over: Partial<ExercisePoint> = {}): ExercisePoint => ({ sessionId: 's1', exerciseId: 'abs', finishedAt: at, topWeight: 100, repsAtTop: 5, isRecord: false, cardioSecs: null, cardioMeters: null, isCardio: false, rounds: null, rirAtTop: null, warmupSets: 0, ...over });
  let host: HTMLElement;
  beforeEach(() => {
    host = document.createElement('div');
    document.body.appendChild(host);
  });
  afterEach(async () => {
    await act(() => { render(null, host); });
    host.remove();
  });

  async function mount(points: ExercisePoint[], warmupSets = 0) {
    const workout: Workout = { id: 's1', dayId: 'day-1', finishedAt: at, durationSeconds: 3000, leftOpen: false, setsDone: 3, setsLogged: 3, plannedSets: 3, skippedExerciseIds: [], warmupSets };
    const value: Progress = { summary: { level: 'beginner', bestLevel: 'beginner', streakWeeks: 1, comeback: false, weeksToNext: 3, workoutsTotal: 1, firstWorkoutAt: at, lastWorkoutAt: at }, weeks: weeksFrom([workout], at, 0).slice(-1), workouts: [workout], recent: [workout], points };
    const progress = { load: vi.fn(() => Promise.resolve(ok(value))) } as unknown as ProgressRepository;
    const plans = { get: vi.fn(() => Promise.resolve(ok({ plan: plan(), version: 1, unreadable: false, updatedBy: null, updatedAt: null }))) } as unknown as PlansRepository;
    const media = { load: vi.fn(() => Promise.resolve(ok({ pictures: new Map(), videos: new Map(), steps: new Set() }))), customExercises: vi.fn(() => Promise.resolve(ok([]))) } as unknown as MediaRepository;
    await act(() => { render(<I18nContext.Provider value={makeI18n('en')}><MemberProgress gym={gym} member={member} progress={progress} plans={plans} media={media} cloudName={null} /></I18nContext.Provider>, host); });
    await act(async () => { for (let i = 0; i < 5; i++) await Promise.resolve(); });
  }
  const headers = () => [...host.querySelectorAll('details.tbl:last-of-type thead th, .stack > details.tbl thead th')].map((th) => th.textContent);

  it('without warm-ups or answers, nothing new shows', async () => {
    await mount([point()]);
    expect(host.textContent).not.toContain('Reps left');
    expect(host.textContent).not.toMatch(/warm-up/i);
    expect(host.textContent).not.toMatch(/(\d|\u2069) left\b/);
  });

  it('shows the columns, the note, the tip and the warm-up line', async () => {
    await mount([point({ rirAtTop: 5, warmupSets: 2 }), point({ sessionId: 's2', finishedAt: new Date(at.getTime() - 86_400_000) })], 2);
    expect(headers()).toEqual(expect.arrayContaining(['Reps left', 'Warm-up sets']));
    const cells = [...host.querySelectorAll('td[data-label="Reps left"]')].map((td) => td.textContent);
    expect(cells).toEqual(['5+', '—']);
    expect(host.textContent).toContain('2 warm-up sets, not counted');
    expect(host.textContent).toContain('Reps left: the fewest left among the sets at the top weight.');
    expect([...host.querySelectorAll('title')].map((x) => x.textContent).join('|') + host.textContent).toContain('\u20665+\u2069 left');
  });
});
