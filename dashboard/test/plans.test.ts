/* eslint-disable @typescript-eslint/no-explicit-any, @typescript-eslint/no-unsafe-return, @typescript-eslint/no-unsafe-assignment, @typescript-eslint/no-unsafe-member-access -- hostile bodies are built as untyped JSON on purpose */
import type { SupabaseClient } from '@supabase/supabase-js';
import { describe, expect, it } from 'vitest';
import { diffPlans } from '../src/plans/diff';
import * as edit from '../src/plans/edit';
import { bodyBytes, cleanPlanName, coachNoteOk, LIMITS, nameFrom, nameProblem, newPlanId, parsePlan, parseTargetWeight, planIds, planProblem, targetRirOk, targetWeightOk, toBody, withoutCoachFields, type Plan, type PlanExercise } from '../src/plans/model';
import { PlansRepository, toStoredPlan } from '../src/plans/plans';
import { cardioTarget, changeLine, editErrorKey, planFailureKey } from '../src/plans/text';
import { makeI18n } from '../src/i18n';

const M = 'a0000000-0000-4000-8000-000000000001';
const ex = (id: string, over: Partial<PlanExercise> = {}): PlanExercise => ({ id, name: { ar: `ت ${id}`, en: `Ex ${id}` }, sets: 3, reps: 12, rest: 90, step: 2.5, superset: false, unit: 'kg', ...over });
const plan = (): Plan => ({
  days: [
    { id: 'day-1', name: { ar: 'صدر', en: 'Chest' }, exercises: [ex('flat_db_press'), ex('pec_deck', { superset: true }), ex('abs', { step: 5, reps: 15 })] },
    { id: 'day-2', name: { ar: 'رجل', en: 'Legs' }, exercises: [ex('leg_press', { unit: 'plate' })] },
  ],
});
const ok = (r: edit.EditResult): Plan => {
  if (!r.ok) throw new Error(r.error);
  return r.plan;
};
const day0 = (p: Plan) => {
  const d = p.days[0];
  if (!d) throw new Error('no day');
  return d;
};
// Built so no raw direction character sits in the source.
const RLO = String.fromCharCode(0x202e);

describe('names (PlanNames in the app, plan_name_ok on the server)', () => {
  it('cleans to one line and removes direction overrides', () => {
    expect(cleanPlanName(`  Bench\n\tPress${RLO}  `)).toBe('Bench Press');
    expect(cleanPlanName(`a${String.fromCharCode(0)}b`)).toBe('a b');
    expect(cleanPlanName(42)).toBe('');
  });
  it('checks length in characters (an emoji counts once)', () => {
    expect(nameProblem('x'.repeat(40))).toBeNull();
    expect(nameProblem('x'.repeat(41))).toBe('too_long');
    expect(nameProblem('💪'.repeat(40))).toBeNull();
    expect(nameProblem('   ')).toBe('empty');
    expect(nameProblem('   ', false)).toBeNull();
  });
  it('one language fills the other; hostile text stays text', () => {
    expect(nameFrom('', 'Leg Day')).toEqual({ ar: 'Leg Day', en: 'Leg Day' });
    expect(nameFrom("'; DROP TABLE plans; --", '<script>x</script>')).toEqual({ ar: "'; DROP TABLE plans; --", en: '<script>x</script>' });
    expect(nameFrom('', '')).toBeNull();
    expect(nameFrom('x'.repeat(41), 'ok')).toBeNull();
  });
});

describe('the plan body', () => {
  it('round-trips the app JSON exactly; unit only when not kg', () => {
    const body = toBody(plan());
    expect(JSON.stringify(body.days[1])).toBe('{"id":"day-2","name":{"ar":"رجل","en":"Legs"},"exercises":[{"id":"leg_press","name":{"ar":"ت leg_press","en":"Ex leg_press"},"sets":3,"reps":12,"rest":90,"step":2.5,"superset":false,"unit":"plate"}]}');
    expect(JSON.stringify(body)).not.toContain('"unit":"kg"');
    expect(parsePlan(body)).toEqual(plan());
  });

  it('reads only what plan_problem accepts', () => {
    const good = toBody(plan()) as any;
    const bad = (change: (b: any) => void) => {
      const b = structuredClone(good);
      change(b);
      return parsePlan(b);
    };
    expect(bad((b) => { b.extra = 1; })).toBeNull();
    expect(bad((b) => { b.days[0].color = 'red'; })).toBeNull();
    expect(bad((b) => { b.days[0].exercises[0].note = 'x'; })).toBeNull();
    expect(bad((b) => { b.days[0].exercises[0].unit = 'lb'; })).toBeNull();
    expect(bad((b) => { b.days[0].exercises[0].sets = 2.5; })).toBeNull();
    expect(bad((b) => { b.days[0].exercises[0].step = '2.5'; })).toBeNull();
    expect(bad((b) => { b.days[0].id = '../x'; })).toBeNull();
    expect(bad((b) => { b.days[1].id = 'day-1'; })).toBeNull();
    expect(bad((b) => { b.days = []; })).toBeNull();
    expect(parsePlan(null)).toBeNull();
    expect(parsePlan('{"days":[]}')).toBeNull();
  });

  it('reports problems in the server\'s words', () => {
    const p = plan();
    expect(planProblem(p)).toBeNull();
    expect(planProblem({ days: [] })).toBe('bad day count');
    expect(planProblem({ days: Array.from({ length: 15 }, (_, i) => ({ id: `d${i}`, name: { ar: 'a', en: 'a' }, exercises: [] })) })).toBe('bad day count');
    expect(planProblem({ days: [{ ...day0(p), name: { ar: 'a  b', en: 'x' } }] })).toBe('bad day name');
    expect(planProblem({ days: [{ ...day0(p), exercises: Array.from({ length: 31 }, (_, i) => ex(`e${i}`)) }] })).toBe('too many exercises');
    expect(planProblem({ days: [{ ...day0(p), exercises: [ex('a', { sets: 11 })] }] })).toBe('sets out of range');
    expect(planProblem({ days: [{ ...day0(p), exercises: [ex('a', { reps: 0 })] }] })).toBe('reps out of range');
    expect(planProblem({ days: [{ ...day0(p), exercises: [ex('a', { rest: 601 })] }] })).toBe('rest out of range');
    expect(planProblem({ days: [{ ...day0(p), exercises: [ex('a', { step: 0 })] }] })).toBe('step out of range');
    expect(planProblem({ days: [{ ...day0(p), exercises: [ex('a', { step: Number.NaN })] }] })).toBe('step out of range');
    expect(planProblem({ days: [{ ...day0(p), exercises: [ex('a b')] }] })).toBe('bad exercise id');
  });

  it('counts the size like the server (jsonb text) and refuses over 64 KB', () => {
    expect(bodyBytes({ days: [{ id: 'd', name: { ar: 'a', en: 'b' }, exercises: [] }] })).toBe('{"days": [{"id": "d", "name": {"ar": "a", "en": "b"}, "exercises": []}]}'.length);
    const big: Plan = { days: Array.from({ length: 14 }, (_, d) => ({ id: `day-${d}`, name: { ar: 'ي'.repeat(40), en: 'D'.repeat(40) }, exercises: Array.from({ length: 30 }, (_, i) => ex(`ex-${d}-${i}`, { name: { ar: 'ت'.repeat(40), en: 'E'.repeat(40) } })) })) };
    expect(bodyBytes(big)).toBeGreaterThan(LIMITS.maxBodyBytes);
    expect(planProblem(big)).toBe('too large');
    const typical: Plan = { days: Array.from({ length: 6 }, (_, d) => ({ id: `day-${d}`, name: { ar: 'يوم', en: 'Day' }, exercises: Array.from({ length: 10 }, (_, i) => ex(`ex-${d}-${i}`)) })) };
    expect(planProblem(typical)).toBeNull();
  });

  it('a rep range (top, migration 0024): read, kept on save, checked like the server', () => {
    const withRange = (top: unknown) => {
      const b = structuredClone(toBody(plan())) as any;
      b.days[0].exercises[0].top = top;
      return b;
    };
    const p = parsePlan(withRange(16));
    expect(p?.days[0]?.exercises[0]?.top).toBe(16);
    // Kept exactly when the captain saves; absent when there is no range.
    expect(JSON.stringify(toBody(p as Plan).days[0])).toContain('"superset":false,"top":16}');
    expect(JSON.stringify(toBody(plan()))).not.toContain('"top"');
    // What the server refuses, the dashboard refuses to read.
    for (const bad of [11, 101, 12.5, '16', true, null, '16; drop table plans; --']) {
      expect(parsePlan(withRange(bad)), String(bad)).toBeNull();
    }
    expect(parsePlan(withRange(12))?.days[0]?.exercises[0]?.top).toBe(12);
    const d = day0(plan());
    expect(planProblem({ days: [{ ...d, exercises: [ex('a', { top: 11 })] }] })).toBe('top out of range');
    expect(planProblem({ days: [{ ...d, exercises: [ex('a', { top: 101 })] }] })).toBe('top out of range');
    expect(planProblem({ days: [{ ...d, exercises: [ex('a', { top: 16 })] }] })).toBeNull();
  });

  it('the seconds unit (a plank, migration 0025): read and kept, never offered', () => {
    const b = structuredClone(toBody(plan())) as any;
    b.days[0].exercises[0].unit = 'seconds';
    const p = parsePlan(b);
    expect(p?.days[0]?.exercises[0]?.unit).toBe('seconds');
    expect(JSON.stringify(toBody(p as Plan).days[0])).toContain('"unit":"seconds"');
    for (const bad of ['SECONDS', 'sec', 1]) {
      const c = structuredClone(b);
      c.days[0].exercises[0].unit = bad;
      expect(parsePlan(c), String(bad)).toBeNull();
    }
  });

  it('editing reps keeps a rep range valid; null clears it', () => {
    const ranged: Plan = { days: [{ ...day0(plan()), exercises: [ex('a', { reps: 6, top: 10 })] }] };
    const one = (p: Plan) => day0(p).exercises[0];
    expect(one(ok(edit.setTargets(ranged, 'day-1', 'a', { sets: 2 })))).toMatchObject({ reps: 6, top: 10 });
    expect(one(ok(edit.setTargets(ranged, 'day-1', 'a', { reps: 12 })))).toMatchObject({ reps: 12, top: 12 });
    expect(one(ok(edit.setTargets(ranged, 'day-1', 'a', { reps: 8 })))).toMatchObject({ reps: 8, top: 10 });
    expect(one(ok(edit.setTargets(ranged, 'day-1', 'a', { top: null })))).not.toHaveProperty('top');
    expect(one(ok(edit.setTargets(ranged, 'day-1', 'a', { top: 500 })))).toMatchObject({ top: 100 });
    expect(edit.setTargets(ranged, 'day-1', 'a', { top: Number.NaN }).ok).toBe(false);
    expect(one(ok(edit.setTargets(plan(), 'day-1', 'flat_db_press', { reps: 8 })))).not.toHaveProperty('top');
  });

  it('new ids are time-based, never reused, and accepted by the tables', () => {
    const taken = planIds(plan());
    const a = newPlanId('ex', taken, 1_762_800_000_000);
    expect(a).toMatch(/^ex-[a-z0-9]{1,20}$/);
    expect(newPlanId('ex', new Set([a]), 1_762_800_000_000)).toBe(`${a}-2`);
    expect(newPlanId('day', taken, 1_762_800_000_001)).not.toBe(newPlanId('day', taken, 1_762_800_000_000));
  });
});

describe('editing (EditPlan in the app)', () => {
  it('days: add, rename, move, delete; never the last one; at most 14', () => {
    let p = ok(edit.addDay(plan(), { ar: 'كتف', en: 'Shoulders' }, 'day-3'));
    expect(p.days.map((d) => d.id)).toEqual(['day-1', 'day-2', 'day-3']);
    p = ok(edit.moveDay(p, 'day-3', -1));
    expect(p.days.map((d) => d.id)).toEqual(['day-1', 'day-3', 'day-2']);
    expect(ok(edit.moveDay(p, 'day-1', -1))).toBe(p);
    p = ok(edit.renameDay(p, 'day-3', { ar: 'كتف 2', en: 'Shoulders 2' }));
    expect(p.days[1]?.name.en).toBe('Shoulders 2');
    expect(edit.renameDay(p, 'day-3', { ar: '', en: '' })).toEqual({ ok: false, error: 'invalid_name' });
    p = ok(edit.deleteDay(p, 'day-3'));
    expect(edit.deleteDay({ days: [day0(p)] }, 'day-1')).toEqual({ ok: false, error: 'last_day' });
    expect(edit.addDay(p, { ar: 'x', en: 'x' }, 'day-1')).toEqual({ ok: false, error: 'duplicate' });
    const full: Plan = { days: Array.from({ length: 14 }, (_, i) => ({ id: `d${i}`, name: { ar: 'a', en: 'a' }, exercises: [] })) };
    expect(edit.addDay(full, { ar: 'x', en: 'x' }, 'new')).toEqual({ ok: false, error: 'too_many' });
  });

  it('a gym exercise is added with its id, targets and unit', () => {
    const p = ok(edit.addExercise(plan(), 'day-2', { id: 'gx_m3k9w2a1', name: { ar: 'تجديف', en: 'Rowing' }, sets: 4, reps: 20, rest: 60, step: 1, unit: 'plate' }));
    expect(p.days[1]?.exercises.at(-1)).toMatchObject({ id: 'gx_m3k9w2a1', sets: 4, reps: 20, rest: 60, step: 1, unit: 'plate' });
  });
  it('exercises: library defaults, clamps, no duplicate id in a day, at most 30', () => {
    let p = ok(edit.addExercise(plan(), 'day-2', { id: 'barbell_squat', name: { ar: 'بار', en: 'Squat' }, sets: 3, reps: 12, rest: 120, step: 5 }));
    expect(p.days[1]?.exercises.at(-1)).toMatchObject({ id: 'barbell_squat', rest: 120, step: 5, unit: 'kg', superset: false });
    expect(edit.addExercise(p, 'day-2', { id: 'barbell_squat', name: { ar: 'x', en: 'x' } })).toEqual({ ok: false, error: 'duplicate' });
    p = ok(edit.addExercise(p, 'day-2', { id: 'ex-abc', name: { ar: 'x', en: 'x' }, sets: 99, rest: -5, step: 999 }));
    expect(p.days[1]?.exercises.at(-1)).toMatchObject({ sets: 10, rest: 0, step: 2.5 });
    const full: Plan = { days: [{ id: 'd', name: { ar: 'a', en: 'a' }, exercises: Array.from({ length: 30 }, (_, i) => ex(`e${i}`)) }] };
    expect(edit.addExercise(full, 'd', { id: 'x', name: { ar: 'x', en: 'x' } })).toEqual({ ok: false, error: 'too_many' });
  });

  it('targets are clamped; a bad weight step is refused', () => {
    const p = ok(edit.setTargets(plan(), 'day-1', 'abs', { sets: 0, reps: 500, rest: 601.4, unit: 'reps' }));
    expect(p.days[0]?.exercises[2]).toMatchObject({ sets: 1, reps: 100, rest: 600, unit: 'reps' });
    expect(edit.setTargets(plan(), 'day-1', 'abs', { step: 0 }).ok).toBe(false);
    expect(edit.setTargets(plan(), 'day-1', 'abs', { step: 51 }).ok).toBe(false);
    expect(edit.setTargets(plan(), 'day-1', 'abs', { sets: Number.NaN }).ok).toBe(false);
    expect(edit.setTargets(plan(), 'day-1', 'nope', { sets: 3 })).toEqual({ ok: false, error: 'not_found' });
  });

  it('the last exercise never keeps "superset with next"', () => {
    let p = ok(edit.setSuperset(plan(), 'day-1', 'abs', true));
    expect(p.days[0]?.exercises[2]?.superset).toBe(false);
    // pec_deck (paired with abs) moves to the end: its pairing ends.
    p = ok(edit.moveExercise(plan(), 'day-1', 'pec_deck', 1));
    expect(p.days[0]?.exercises.map((e) => [e.id, e.superset])).toEqual([['flat_db_press', false], ['abs', false], ['pec_deck', false]]);
    // Deleting the partner ends it too.
    p = ok(edit.deleteExercise(plan(), 'day-1', 'abs'));
    expect(p.days[0]?.exercises.at(-1)).toMatchObject({ id: 'pec_deck', superset: false });
  });

  it('ids never change: rename keeps the id, a first plan is valid', () => {
    const p = ok(edit.renameExercise(plan(), 'day-1', 'flat_db_press', { ar: 'جديد', en: 'New' }));
    expect(p.days[0]?.exercises[0]?.id).toBe('flat_db_press');
    expect(planProblem(edit.firstPlan({ ar: 'اليوم 1', en: 'Day 1' }, 'day-x'))).toBeNull();
  });
});

describe('what changed (conflict view)', () => {
  it('matches by id: renames, adds, removes, moves, targets', () => {
    const before = plan();
    let after = ok(edit.renameDay(before, 'day-2', { ar: 'رجلين', en: 'Leg day' }));
    after = ok(edit.setTargets(after, 'day-1', 'abs', { reps: 20 }));
    after = ok(edit.deleteExercise(after, 'day-1', 'flat_db_press'));
    after = ok(edit.addDay(after, { ar: 'كتف', en: 'Shoulders' }, 'day-3'));
    after = ok(edit.moveDay(after, 'day-2', -1));
    const kinds = diffPlans(before, after).map((c) => c.kind);
    expect(kinds).toEqual(expect.arrayContaining(['day_renamed', 'targets_changed', 'exercise_removed', 'day_added', 'days_reordered']));
    expect(diffPlans(before, before)).toEqual([]);
    expect(diffPlans(null, before).filter((c) => c.kind === 'day_added')).toHaveLength(2);
  });
  it('reads in both languages', () => {
    const changes = diffPlans(plan(), ok(edit.setTargets(plan(), 'day-1', 'abs', { reps: 20, sets: 4 })));
    expect(changeLine(makeI18n('en'), (changes[0] ?? { kind: 'days_reordered' }))).toBe('Chest: Ex abs: sets, reps');
    expect(changeLine(makeI18n('ar'), (changes[0] ?? { kind: 'days_reordered' }))).toBe('صدر: ت abs: المجموعات، العدّات');
  });
});

// ---------------------------------------------------------- coach fields ----

const NBSP = String.fromCharCode(0x00a0);
const BOM = String.fromCharCode(0xfeff);
const LS = String.fromCharCode(0x2028);
const coached = (over: Partial<PlanExercise> = {}): Plan => ({
  days: [{ id: 'day-1', name: { ar: 'صدر', en: 'Chest' }, exercises: [ex('flat_db_press', { coachNote: 'Knees out\npause 1 s', targetWeight: 72.55, ...over })] }],
});
const first = (p: Plan) => day0(p).exercises[0];

describe('coach note and target weight (migration 0066)', () => {
  it('round-trips the body; written only when set', () => {
    const p = coached({ top: 14 });
    const body = toBody(p);
    expect(JSON.stringify(body)).toContain('"superset":false,"coach_note":"Knees out\\npause 1 s","target_weight":72.55,"top":14}');
    expect(parsePlan(body)).toStrictEqual(p);
    expect(JSON.stringify(parsePlan(body))).toBe(JSON.stringify(p));
    expect(JSON.stringify(toBody(plan()))).not.toMatch(/coach_note|target_weight/);
  });

  it('a malformed value is dropped, never the whole plan', () => {
    const read = (key: string, value: unknown) => {
      const body = toBody(coached()) as any;
      body.days[0].exercises[0][key] = value;
      const parsed = parsePlan(body);
      if (!parsed) throw new Error('unreadable');
      return first(parsed);
    };
    for (const v of [null, 5, ['a'], '', '  ', 'x'.repeat(201)]) expect(read('coach_note', v), JSON.stringify(v)).not.toHaveProperty('coachNote');
    for (const v of [null, '100', 0, -1, 1000.5, 1.005, {}]) expect(read('target_weight', v), JSON.stringify(v)).not.toHaveProperty('targetWeight');
  });

  it('the note: 1 to 200 characters, trimmed, plain text', () => {
    expect(coachNoteOk('ش'.repeat(200))).toBe(true);
    expect(coachNoteOk('💪'.repeat(200))).toBe(true);
    expect(coachNoteOk('ش'.repeat(201))).toBe(false);
    expect(coachNoteOk('💪'.repeat(201))).toBe(false);
    for (const bad of ['', ' a', 'a ', `${NBSP}a`, `a${NBSP}`, `a${BOM}`, 'a\n', `a${LS}b`, `a${RLO}b`, 'a\tb', 'a\rb']) expect(coachNoteOk(bad), JSON.stringify(bad)).toBe(false);
    const html = '<script>alert(1)</script>';
    expect(first(parsePlan(toBody(coached({ coachNote: html }))) ?? plan())?.coachNote).toBe(html);
    expect(planProblem(coached({ coachNote: ' x' }))).toBe('bad coach note');
  });

  it('the target weight follows the unit', () => {
    for (const v of [0.01, 0.07, 72.55, 100, 1000]) expect(targetWeightOk(v, 'kg'), String(v)).toBe(true);
    for (const v of [0, -1, 1.005, 1000.01, Number.NaN, Number.POSITIVE_INFINITY]) expect(targetWeightOk(v, 'kg'), String(v)).toBe(false);
    expect(targetWeightOk(1, 'plate')).toBe(true);
    expect(targetWeightOk(1000, 'plate')).toBe(true);
    for (const v of [0, 7.5, 1001]) expect(targetWeightOk(v, 'plate'), String(v)).toBe(false);
    expect(targetWeightOk(5, 'reps')).toBe(false);
    expect(targetWeightOk(5, 'seconds')).toBe(false);
    expect(planProblem(coached({ unit: 'reps' }))).toBe('target weight out of range');
  });

  it('a change of targets keeps the key order, so an undone edit is no change', () => {
    const p = coached({ top: 14 });
    const back = ok(edit.setTargets(ok(edit.setTargets(p, 'day-1', 'flat_db_press', { sets: 4 })), 'day-1', 'flat_db_press', { sets: 3 }));
    expect(JSON.stringify(back)).toBe(JSON.stringify(p));
  });

  it('a new unit drops the target weight and keeps the note; the same unit keeps both', () => {
    const changed = first(ok(edit.setTargets(coached(), 'day-1', 'flat_db_press', { unit: 'plate' })));
    expect(changed).not.toHaveProperty('targetWeight');
    expect(changed?.coachNote).toBe('Knees out\npause 1 s');
    expect(first(ok(edit.setTargets(coached(), 'day-1', 'flat_db_press', { unit: 'kg' })))?.targetWeight).toBe(72.55);
  });

  it('setCoachFields sets, keeps and clears; refuses what the server would', () => {
    const set = (p: Plan, v: edit.CoachValues) => edit.setCoachFields(p, 'day-1', 'flat_db_press', v);
    const bare = withoutCoachFields(coached({ top: 14 }));
    const full = ok(set(bare, { weight: 72.55, note: 'Knees out\npause 1 s' }));
    expect(JSON.stringify(full)).toBe(JSON.stringify(coached({ top: 14 })));
    expect(first(ok(set(full, { weight: 80 })))).toMatchObject({ coachNote: 'Knees out\npause 1 s', targetWeight: 80 });
    expect(JSON.stringify(ok(set(full, { note: null, weight: null })))).toBe(JSON.stringify(bare));
    for (const bad of [{ note: '' }, { note: ' x' }, { note: 'x'.repeat(201) }, { weight: 0 }, { weight: 1.005 }]) {
      expect(set(full, bad)).toEqual({ ok: false, error: 'invalid_coach_field' });
    }
    expect(edit.setCoachFields(full, 'day-1', 'nope', { note: 'x' })).toEqual({ ok: false, error: 'not_found' });
  });

  it('the change list names the field and never shows the note', () => {
    const before = withoutCoachFields(coached());
    const [change] = diffPlans(before, coached({ coachNote: 'secret words' }));
    if (!change) throw new Error('no change');
    expect(changeLine(makeI18n('en'), change)).toBe('Chest: Ex flat_db_press: coach note, target weight');
    expect(changeLine(makeI18n('ar'), change)).toBe('صدر: ت flat_db_press: ملاحظة الكوتش، الوزن المستهدف');
  });

  it('a copy to another client leaves both out', async () => {
    const { client, calls } = fake((call) => (call.rpc ? { data: { version: 3 }, error: null } : { data: { version: 2 }, error: null }));
    expect(await new PlansRepository(client).replace(M, coached())).toMatchObject({ ok: true });
    expect(calls.find((c) => c.rpc)?.args).toMatchObject({ p_body: toBody(withoutCoachFields(coached())) });
    expect(JSON.stringify(calls.find((c) => c.rpc)?.args)).not.toMatch(/coach_note|target_weight/);
  });
});

describe('target reps left (rir)', () => {
  const rirPlan = (over: Partial<PlanExercise> = {}) => coached({ targetRir: 2, ...over });
  const set = (p: Plan, t: edit.Targets) => first(ok(edit.setTargets(p, 'day-1', 'flat_db_press', t)));

  it('round-trips after target_weight; written only when set', () => {
    const p = rirPlan({ top: 14 });
    expect(JSON.stringify(toBody(p))).toContain('"target_weight":72.55,"target_rir":2,"top":14}');
    expect(JSON.stringify(parsePlan(toBody(p)))).toBe(JSON.stringify(p));
    expect(JSON.stringify(toBody(plan()))).not.toContain('target_rir');
  });

  it('a malformed value is dropped; the units with none', () => {
    for (const v of [null, '2', 2.5, -1, 6, true, {}]) {
      const body = toBody(rirPlan()) as any;
      body.days[0].exercises[0].target_rir = v;
      const parsed = parsePlan(body);
      if (!parsed) throw new Error('unreadable');
      expect(first(parsed), JSON.stringify(v)).not.toHaveProperty('targetRir');
    }
    for (const unit of ['kg', 'plate', 'reps'] as const) for (const v of [0, 5]) expect(targetRirOk(v, unit), `${unit} ${String(v)}`).toBe(true);
    for (const unit of ['seconds', 'cardio'] as const) expect(targetRirOk(2, unit), unit).toBe(false);
    expect(planProblem(rirPlan({ targetRir: 6 }))).toBe('target rir out of range');
    expect(planProblem({ days: [{ ...day0(plan()), exercises: [ex('flat_db_press', { unit: 'seconds', targetRir: 2 })] }] })).toBe('target rir out of range');
  });

  it('stays through unit changes and coach edits, goes for seconds and copies', () => {
    expect(set(rirPlan(), { unit: 'plate' })?.targetRir).toBe(2);
    expect(set(rirPlan(), { unit: 'reps' })?.targetRir).toBe(2);
    expect(set(rirPlan(), { unit: 'seconds' })).not.toHaveProperty('targetRir');
    const p = rirPlan({ top: 14 });
    const back = ok(edit.setTargets(ok(edit.setTargets(p, 'day-1', 'flat_db_press', { sets: 4 })), 'day-1', 'flat_db_press', { sets: 3 }));
    expect(JSON.stringify(back)).toBe(JSON.stringify(p));
    const coachedAgain = ok(edit.setCoachFields(p, 'day-1', 'flat_db_press', { note: 'Knees out\npause 1 s' }));
    expect(JSON.stringify(coachedAgain)).toBe(JSON.stringify(p));
    expect(first(withoutCoachFields(p))).not.toHaveProperty('targetRir');
  });

  it('the change list names it', () => {
    const [change] = diffPlans(coached(), rirPlan());
    if (!change) throw new Error('no change');
    expect(changeLine(makeI18n('en'), change)).toBe('Chest: Ex flat_db_press: reps left');
    expect(changeLine(makeI18n('ar'), change)).toBe('صدر: ت flat_db_press: العدات الباقية');
  });
});

// ------------------------------------------------------------ repository ----

interface Call { table?: string; rpc?: string; args?: unknown; columns?: string; filters: [string, string, unknown][] }
function fake(answer: (call: Call, n: number) => { data: unknown; error: unknown }) {
  const calls: Call[] = [];
  const builder = (call: Call): any => {
    const b: any = {
      select: (c: string) => ((call.columns = c), b),
      eq: (c: string, v: unknown) => (call.filters.push(['eq', c, v]), b),
      in: (c: string, v: unknown) => (call.filters.push(['in', c, v]), b),
      limit: () => b,
      overrideTypes: () => b,
      maybeSingle: () => b,
      then: (resolve: (v: unknown) => void) => {
        calls.push(call);
        resolve(answer(call, calls.length));
      },
    };
    return b;
  };
  const client = {
    from: (table: string) => builder({ table, filters: [] }),
    rpc: (rpc: string, args: unknown) => builder({ rpc, args, filters: [] }),
  } as unknown as SupabaseClient;
  return { client, calls };
}

describe('cardio (migration 0067)', () => {
  // `undefined` in `over` removes the key.
  const run = (over: Record<string, unknown> = {}) => JSON.parse(JSON.stringify({ ...ex('run', { sets: 1, reps: 1, unit: 'cardio', secs: 1800, meters: 5000 }), ...over })) as PlanExercise;
  const withRun = (over: Record<string, unknown> = {}): Plan => ({ days: [{ ...day0(plan()), exercises: [run(over), ex('abs')] }] });
  const runIn = (p: Plan) => day0(p).exercises[0];

  it('round-trips km and metres; the keys are written only when set', () => {
    for (const p of [withRun(), withRun({ inMeters: true, meters: 2000 }), withRun({ meters: undefined }), withRun({ secs: undefined, coachNote: 'Zone 2' })]) {
      expect(parsePlan(toBody(p))).toEqual(p);
    }
    expect(JSON.stringify(toBody(withRun({ inMeters: true })).days)).toContain('"superset":false,"unit":"cardio","secs":1800,"meters":5000,"dist":"m"}');
    expect(JSON.stringify(toBody(plan()))).not.toMatch(/secs|meters|dist/);
  });

  it('refuses what plan_problem refuses', () => {
    const read = (change: Record<string, unknown>, at = 0) => {
      const body = structuredClone(toBody(withRun())) as any;
      Object.assign(body.days[0].exercises[at], change);
      return parsePlan(body);
    };
    expect(read({})).not.toBeNull();
    for (const bad of [{ secs: 0 }, { secs: 36_001 }, { secs: 1.5 }, { secs: '60' }, { secs: null }, { meters: 0 }, { meters: 300_001 }, { meters: '5 km' }, { meters: null }, { dist: 'km' }, { dist: null }, { dist: "m'; --" }, { reps: 2 }, { top: 3 }]) {
      expect(read(bad), JSON.stringify(bad)).toBeNull();
    }
    for (const bad of [{ secs: 60 }, { meters: 100 }, { dist: 'm' }]) expect(read(bad, 1), JSON.stringify(bad)).toBeNull();
    expect(planProblem(withRun({ secs: undefined, meters: undefined }))).toBe('bad cardio target');
    expect(planProblem(withRun({ targetWeight: 5 }))).toBe('target weight out of range');
  });

  it('an edit never changes the kind, adds reps or a range, or loses the target', () => {
    const p = withRun({ inMeters: true });
    for (const unit of ['kg', 'plate', 'reps'] as const) expect(edit.setTargets(p, 'day-1', 'run', { unit })).toEqual({ ok: false, error: 'kind_changed' });
    expect(edit.setTargets(p, 'day-1', 'abs', { unit: 'cardio' })).toEqual({ ok: false, error: 'kind_changed' });
    expect(edit.setTargets(p, 'day-1', 'abs', { cardio: { secs: 60 } })).toEqual({ ok: false, error: 'kind_changed' });
    expect(edit.setTargets(p, 'day-1', 'run', { cardio: {} })).toEqual({ ok: false, error: 'not_found' });
    expect(edit.setTargets(p, 'day-1', 'run', { cardio: { secs: 36_001 } })).toEqual({ ok: false, error: 'not_found' });
    expect(runIn(ok(edit.setTargets(p, 'day-1', 'run', { sets: 3, rest: 30, reps: 12, top: 15 })))).toEqual(run({ inMeters: true, sets: 3, rest: 30 }));
    expect(runIn(ok(edit.setTargets(p, 'day-1', 'run', { cardio: { secs: 600 } })))).toEqual(run({ secs: 600, meters: undefined }));
    // The page compares drafts as JSON: every edit keeps the key order.
    const same = [
      edit.setTargets(p, 'day-1', 'run', {}),
      edit.setCoachFields(p, 'day-1', 'run', {}),
      edit.setSuperset(p, 'day-1', 'run', false),
      edit.renameExercise(p, 'day-1', 'run', run().name),
    ];
    for (const r of same) expect(JSON.stringify(ok(r))).toBe(JSON.stringify(p));
    const noted = ok(edit.setCoachFields(p, 'day-1', 'run', { note: 'Easy' }));
    expect(runIn(noted)).toEqual(run({ inMeters: true, coachNote: 'Easy' }));
    expect(JSON.stringify(ok(edit.setTargets(noted, 'day-1', 'run', {})))).toBe(JSON.stringify(noted));
    expect(editErrorKey('kind_changed')).toBe('plan.kindChanged');
  });

  it('says what changed, naming the distance once', () => {
    const [change] = diffPlans(withRun(), withRun({ secs: 900, meters: 2000, inMeters: true }));
    if (!change) throw new Error('no change');
    expect(changeLine(makeI18n('en'), change)).toBe('Chest: Ex run: time, distance');
    expect(changeLine(makeI18n('ar'), change)).toBe('صدر: ت run: الوقت، المسافة');
  });

  it('adds a cardio exercise with its own target and no weight; bad values are refused', () => {
    const add = (over: Record<string, unknown>) => edit.addExercise(withRun(), 'day-1', { id: 'treadmill', name: { ar: 'مشاية', en: 'Treadmill' }, unit: 'cardio', ...over });
    const added = (over: Record<string, unknown>) => day0(ok(add(over))).exercises.at(-1);
    expect(added({})).toMatchObject({ unit: 'cardio', sets: 1, reps: 1, rest: 60, secs: 1200 });
    expect(added({})).not.toHaveProperty('top');
    expect(added({})).not.toHaveProperty('targetWeight');
    expect(added({ meters: 2000, inMeters: true })).toMatchObject({ meters: 2000, inMeters: true });
    expect(added({ meters: 2000, inMeters: true })).not.toHaveProperty('secs');
    for (const bad of [{ secs: 0 }, { secs: 36_001 }, { meters: 1.5 }, { meters: 300_001 }]) expect(add(bad).ok, JSON.stringify(bad)).toBe(false);
  });

  it('writes the target', () => {
    const say = (c: Partial<PlanExercise>, lang: 'en' | 'ar' = 'en') => cardioTarget(makeI18n(lang), c);
    expect(say({ secs: 1200 })).toBe('20 min');
    expect(say({ secs: 1780 })).toBe('29:40');
    expect(say({ secs: 3930 })).toBe('1:05:30');
    expect(say({ meters: 5000 })).toBe('5 km');
    expect(say({ meters: 7250 })).toBe('7.25 km');
    expect(say({ meters: 2000, inMeters: true })).toBe('2000 m');
    expect(say({ meters: 5000, secs: 1800 })).toBe('5 km in under 30 min');
    expect(say({ meters: 5000, secs: 1800 }, 'ar')).toBe('5 كم في أقل من 30 دقيقة');
    expect(say({ meters: 400, inMeters: true }, 'ar')).toBe('400 م');
  });
});

describe('PlansRepository', () => {
  it('reads one member\'s plan with explicit columns; a crafted id never leaves', async () => {
    const { client, calls } = fake(() => ({ data: { body: toBody(plan()), version: 4, updated_by: M, updated_at: '2026-11-10T10:00:00Z' }, error: null }));
    const r = await new PlansRepository(client).get(M);
    expect(r.ok && r.value.version).toBe(4);
    expect(r.ok && r.value.plan).toEqual(plan());
    expect(calls[0]).toMatchObject({ table: 'plans', columns: 'body, version, updated_by, updated_at', filters: [['eq', 'membership_id', M]] });
    const bad = fake(() => ({ data: null, error: null }));
    expect((await new PlansRepository(bad.client).get("x' or 1=1")).ok).toBe(false);
    expect(bad.calls).toHaveLength(0);
  });

  it('no row = no plan (version 0); a body it can\'t read is not editable', () => {
    expect(toStoredPlan(null)).toMatchObject({ plan: null, version: 0, unreadable: false });
    expect(toStoredPlan({ body: { days: [{ id: 'x' }] }, version: 2, updated_by: 'not-a-uuid', updated_at: 'nope' })).toMatchObject({ plan: null, version: 2, unreadable: true, updatedBy: null, updatedAt: null });
  });

  it('saves through save_plan with the base version and the app\'s JSON', async () => {
    const { client, calls } = fake((call) => (call.rpc ? { data: { version: 5 }, error: null } : { data: { version: 4 }, error: null }));
    const r = await new PlansRepository(client).save(M, 4, plan());
    expect(r).toEqual({ ok: true, value: { version: 5 } });
    expect(calls.at(-1)).toMatchObject({ rpc: 'save_plan', args: { p_membership_id: M, p_base_version: 4, p_body: toBody(plan()) } });
  });

  it('someone saved meanwhile: plan_changed, and nothing is sent', async () => {
    const { client, calls } = fake(() => ({ data: { version: 6 }, error: null }));
    const r = await new PlansRepository(client).save(M, 4, plan());
    expect(!r.ok && r.failure).toEqual({ kind: 'conflict', reason: 'plan_changed' });
    expect(calls.some((c) => c.rpc)).toBe(false);
  });

  it('a first plan uses base version 0; the server\'s own plan_changed is a conflict too', async () => {
    const { client } = fake((call) => (call.rpc ? { data: null, error: { code: 'P0001', message: 'plan_changed' } } : { data: null, error: null }));
    const r = await new PlansRepository(client).save(M, 0, plan());
    expect(!r.ok && r.failure).toEqual({ kind: 'conflict', reason: 'plan_changed' });
  });

  it('refuses a plan the server would refuse, before any request', async () => {
    const { client, calls } = fake(() => ({ data: null, error: null }));
    const r = await new PlansRepository(client).save(M, 1, { days: [] });
    expect(!r.ok && r.failure).toEqual({ kind: 'invalid', reason: 'invalid_plan' });
    expect(calls).toHaveLength(0);
  });

  it('maps forbidden / invalid_plan / offline to fixed messages', async () => {
    const cases: [unknown, string][] = [
      [{ code: '42501', message: 'forbidden' }, 'plan.errForbidden'],
      [{ code: '22023', message: 'invalid_plan: bad day name' }, 'plan.errInvalid'],
      [{ code: 'XX000', message: '<b>boom</b>' }, 'plan.errServer'],
    ];
    for (const [error, key] of cases) {
      const { client } = fake((call) => (call.rpc ? { data: null, error } : { data: { version: 1 }, error: null }));
      const r = await new PlansRepository(client).save(M, 1, plan());
      expect(r.ok ? null : planFailureKey(r.failure)).toBe(key);
    }
  });

  it('copy: replace reads the target\'s current version; versions in one query', async () => {
    const { client, calls } = fake((call) => (call.rpc ? { data: { version: 3 }, error: null } : call.filters.some((f) => f[0] === 'in') ? { data: [{ membership_id: M, version: 2 }, { membership_id: 'x', version: 9 }], error: null } : { data: { version: 2 }, error: null }));
    const repo = new PlansRepository(client);
    expect(await repo.replace(M, plan())).toEqual({ ok: true, value: { version: 3 } });
    expect(calls.find((c) => c.rpc)?.args).toMatchObject({ p_base_version: 2 });
    const v = await repo.versions([M, 'not-a-uuid', M]);
    expect(v.ok && [...v.value.entries()]).toEqual([[M, 2]]);
    expect(calls.at(-1)?.filters).toContainEqual(['in', 'membership_id', [M]]);
  });
});

describe('parseTargetWeight', () => {
  it.each([
    ['100', 'kg', 100],
    [' 22.5 ', 'kg', 22.5],
    ['22,5', 'kg', 22.5],
    ['٢٢٫٥', 'kg', 22.5],
    ['۷', 'plate', 7],
    ['0.01', 'kg', 0.01],
    ['1000', 'kg', 1000],
  ] as const)('reads %s (%s)', (text, unit, value) => {
    expect(parseTargetWeight(text, unit)).toBe(value);
  });

  it.each([
    ['1,000', 'kg'],
    ['1.000', 'kg'],
    ['0', 'kg'],
    ['1000.01', 'kg'],
    ['22.555', 'kg'],
    ['-5', 'kg'],
    ['1e3', 'kg'],
    ['12.', 'kg'],
    ['.5', 'kg'],
    ['abc', 'kg'],
    ['', 'kg'],
    ['7.5', 'plate'],
    ['10', 'reps'],
    ['10', 'seconds'],
  ] as const)('refuses %s (%s)', (text, unit) => {
    expect(parseTargetWeight(text, unit)).toBeNull();
  });
});
