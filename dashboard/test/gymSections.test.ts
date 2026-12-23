/* eslint-disable @typescript-eslint/no-explicit-any, @typescript-eslint/no-unsafe-return */
import type { SupabaseClient } from '@supabase/supabase-js';
import { describe, expect, it } from 'vitest';
import { isGymExerciseId } from '../src/exercises/catalog';
import {
  exerciseInputOf,
  exerciseProblem,
  GymSectionsRepository,
  newGymExerciseId,
  nextPosition,
  subSections,
  toExercises,
  toPlacements,
  toSections,
  topSections,
  type ExerciseInput,
  type GymSection,
} from '../src/exercises/gymSections';
import { gymSectionsFailureKey } from '../src/exercises/useGymSections';

const GYM = 'b0000000-0000-4000-8000-000000000001';
const S1 = '51000000-0000-4000-8000-000000000001';
const S2 = '51000000-0000-4000-8000-000000000002';
const S3 = '51000000-0000-4000-8000-000000000003';

// ---------------------------------------------------------------- fake ----

interface Call {
  table?: string;
  op: string;
  columns?: string;
  payload?: unknown;
  filters: [string, string, unknown][];
}
type Answer = { data: unknown; error: unknown };

/** A recording stand-in for the parts of SupabaseClient GymSectionsRepository uses. */
function fake(answer: (call: Call, n: number) => Answer = () => ({ data: [], error: null })) {
  const calls: Call[] = [];
  const builder = (call: Call): any => {
    const b: any = {
      select: (columns: string) => ((call.columns = columns), b),
      insert: (payload: unknown) => ((call.op = 'insert'), (call.payload = payload), b),
      update: (payload: unknown) => ((call.op = 'update'), (call.payload = payload), b),
      delete: () => ((call.op = 'delete'), b),
      eq: (c: string, v: unknown) => (call.filters.push(['eq', c, v]), b),
      is: (c: string, v: unknown) => (call.filters.push(['is', c, v]), b),
      order: (c: string) => (call.filters.push(['order', c, null]), b),
      limit: (n: number) => (call.filters.push(['limit', 'rows', n]), b),
      overrideTypes: () => b,
      then: (resolve: (v: Answer) => void) => {
        calls.push(call);
        resolve(answer(call, calls.length));
      },
    };
    return b;
  };
  const client = { from: (table: string) => builder({ table, op: 'select', filters: [] }) } as unknown as SupabaseClient;
  return { client, calls };
}

const sec = (id: string, parent: string | null, en: string, position = 1) => ({ id, parent_id: parent, name_ar: '', name_en: en, position });
const exRow = (id: string, section: string, over: Record<string, unknown> = {}) => ({ id, section_id: section, name_ar: '', name_en: 'Rowing', sets: 3, reps: 12, rest_seconds: 90, step: 2.5, unit: 'kg', position: 1, archived_at: null, ...over });
const input = (over: Partial<ExerciseInput> = {}): ExerciseInput => ({ sectionId: S1, name: { ar: 'تجديف', en: 'Rowing' }, sets: 3, reps: 12, rest: 90, step: 2.5, unit: 'kg', ...over });
const sectionsOf = (...rows: ReturnType<typeof sec>[]): GymSection[] => toSections(rows);
const eqOf = (call: Call, column: string) => call.filters.find((f) => f[0] === 'eq' && f[1] === column)?.[2];

// ---------------------------------------------------------------- reading ----

describe('reading sections', () => {
  it('keeps valid rows, fills an empty language from the other, and drops the rest', () => {
    const rows = [
      sec(S1, null, 'Warm-up', 2),
      { ...sec(S2, S1, 'Cardio'), name_ar: 'كارديو', name_en: '' },
      sec('not-a-uuid', null, 'Bad id'),
      { ...sec(S3, null, 'x'.repeat(41)) },
      { ...sec('51000000-0000-4000-8000-000000000004', null, ''), name_ar: '' },
      { ...sec('51000000-0000-4000-8000-000000000005', null, 'Bad position', 0) },
      { ...sec('51000000-0000-4000-8000-000000000006', null, 'Bad position', 1001) },
      { ...sec('51000000-0000-4000-8000-000000000007', 'not-a-uuid', 'Bad parent') },
      { ...sec('51000000-0000-4000-8000-000000000008', null, 'Bad position', 1.5) },
      { id: 5, parent_id: null, name_ar: '', name_en: 'Number id', position: 1 },
      { ...sec('51000000-0000-4000-8000-000000000009', null, 'x'), name_en: 5 },
    ];
    const list = toSections(rows);
    expect(list.map((s) => s.id)).toEqual([S1, S2]);
    expect(list[1]?.name).toEqual({ ar: 'كارديو', en: 'كارديو' });
  });

  it('drops a sub-section of a sub-section and one whose parent is missing', () => {
    const list = toSections([sec(S1, null, 'A'), sec(S2, S1, 'B'), sec(S3, S2, 'Too deep'), sec('51000000-0000-4000-8000-000000000004', '51000000-0000-4000-8000-0000000000ff', 'Orphan')]);
    expect(list.map((s) => s.id)).toEqual([S1, S2]);
  });

  it('drops a section that is its own parent and duplicates', () => {
    expect(toSections([sec(S1, S1, 'Self'), sec(S2, null, 'A'), sec(S2, null, 'A again')]).map((s) => s.id)).toEqual([S2]);
  });

  it('cleans names: control and bidi characters become spaces', () => {
    const list = toSections([sec(S1, null, 'War\u0000m\u202eup')]);
    expect(list[0]?.name.en).toBe('War m up');
  });

  it('orders by position', () => {
    const list = sectionsOf(sec(S1, null, 'B', 2), sec(S2, null, 'A', 1), sec(S3, S1, 'sub', 1));
    expect(topSections(list).map((s) => s.name.en)).toEqual(['A', 'B']);
    expect(subSections(list, S1).map((s) => s.name.en)).toEqual(['sub']);
  });

  it('gives the next position after the last sibling, at most the limit', () => {
    expect(nextPosition([], 1000)).toBe(1);
    expect(nextPosition([{ position: 3 }, { position: 7 }], 1000)).toBe(8);
    expect(nextPosition([{ position: 1000 }], 1000)).toBe(1000);
  });
});

describe('reading gym exercises', () => {
  const ids = new Set([S1]);
  it('keeps valid rows', () => {
    const list = toExercises([exRow('gx_abcdef', S1), exRow('gx_zzzz9999', S1, { archived_at: '2026-12-06T10:00:00Z', unit: 'seconds' })] as never, ids);
    expect(list.map((e) => [e.id, e.archived, e.unit])).toEqual([
      ['gx_abcdef', false, 'kg'],
      ['gx_zzzz9999', true, 'seconds'],
    ]);
  });

  it('drops anything off the rules, whatever the server sent', () => {
    const bad = [
      exRow('ex-abcdef', S1),
      exRow('gx_ab', S1),
      exRow('GX_ABCDEF', S1),
      exRow('gx_abcdef1', '51000000-0000-4000-8000-0000000000ff'),
      exRow('gx_abcdef2', S1, { sets: 0 }),
      exRow('gx_abcdef3', S1, { sets: 11 }),
      exRow('gx_abcdef4', S1, { reps: '12' }),
      exRow('gx_abcdef5', S1, { reps: 101 }),
      exRow('gx_cardio01', S1, { unit: 'cardio' }),
      exRow('gx_abcdef6', S1, { rest_seconds: 7 }),
      exRow('gx_abcdef7', S1, { rest_seconds: 615 }),
      exRow('gx_abcdef8', S1, { step: 0 }),
      exRow('gx_abcdef9', S1, { step: 50.5 }),
      exRow('gx_abcdefa', S1, { step: '2.5' }),
      exRow('gx_abcdefb', S1, { unit: 'lb' }),
      exRow('gx_abcdefc', S1, { position: 0 }),
      exRow('gx_abcdefd', S1, { archived_at: 5 }),
      exRow('gx_abcdefe', S1, { name_en: 'x'.repeat(41) }),
      exRow('gx_abcdeff', S1, { name_en: '', name_ar: '' }),
      exRow('gx_abcdefg', S1, { name_en: null }),
      { ...exRow('gx_abcdefh', S1), id: 42 },
    ];
    expect(toExercises(bad as never, ids)).toEqual([]);
  });

  it('keeps the first of a repeated id', () => {
    expect(toExercises([exRow('gx_abcdef', S1), exRow('gx_abcdef', S1, { name_en: 'Other' })] as never, ids)).toHaveLength(1);
  });
});

describe('reading placements', () => {
  const ids = new Set([S1]);
  it('keeps a moved, a hidden and a both row', () => {
    const list = toPlacements(
      [
        { exercise_id: 'abs', section_id: S1, hidden: false },
        { exercise_id: 'plank', section_id: null, hidden: true },
        { exercise_id: 'ex-m3k9w2a1b', section_id: S1, hidden: true },
      ] as never,
      ids,
    );
    expect(list.map((p) => [p.exerciseId, p.sectionId, p.hidden])).toEqual([
      ['abs', S1, false],
      ['plank', null, true],
      ['ex-m3k9w2a1b', S1, true],
    ]);
  });

  it('drops a gym exercise id, a neither row, an unknown section and crafted ids', () => {
    const list = toPlacements(
      [
        { exercise_id: 'gx_abcdef', section_id: S1, hidden: false },
        { exercise_id: 'abs', section_id: null, hidden: false },
        { exercise_id: 'plank', section_id: S2, hidden: false },
        { exercise_id: 'DROP TABLE', section_id: S1, hidden: false },
        { exercise_id: '../x', section_id: null, hidden: true },
        { exercise_id: 'leg_press', section_id: S1, hidden: 'yes' },
        { exercise_id: 7, section_id: S1, hidden: false },
      ] as never,
      ids,
    );
    expect(list).toEqual([]);
  });
});

// ------------------------------------------------------------- the rules ----

describe('exercise rules', () => {
  const sections = sectionsOf(sec(S1, null, 'A'));
  it('accepts a good exercise and the plan units', () => {
    expect(exerciseProblem(input(), sections)).toBeNull();
    for (const unit of ['kg', 'plate', 'reps', 'seconds'] as const) expect(exerciseProblem(input({ unit }), sections)).toBeNull();
    expect(exerciseProblem(input({ rest: 0, sets: 1, reps: 1 }), sections)).toBeNull();
    expect(exerciseProblem(input({ rest: 600, sets: 10, reps: 100, step: 50 }), sections)).toBeNull();
  });

  it('refuses what the database refuses', () => {
    const cases: [Partial<ExerciseInput>, string][] = [
      [{ sets: 0 }, 'sets'],
      [{ sets: 11 }, 'sets'],
      [{ sets: 2.5 }, 'sets'],
      [{ reps: 0 }, 'reps'],
      [{ reps: 101 }, 'reps'],
      [{ rest: 7 }, 'rest'],
      [{ rest: 615 }, 'rest'],
      [{ rest: -15 }, 'rest'],
      [{ step: 0 }, 'step'],
      [{ step: 50.5 }, 'step'],
      [{ step: Number.NaN }, 'step'],
      [{ unit: 'lb' as never }, 'unit'],
      [{ sectionId: S2 }, 'section'],
      [{ sectionId: '' }, 'section'],
      [{ name: { ar: '', en: '' } }, 'name'],
      [{ name: { ar: 'x', en: 'y'.repeat(41) } }, 'name_long'],
      [{ name: { ar: ' padded', en: 'x' } }, 'name_long'],
    ];
    for (const [over, problem] of cases) expect(exerciseProblem(input(over), sections), JSON.stringify(over)).toBe(problem);
  });

  it('parses a form: the plan name rule fills one language from the other, numbers must be numbers', () => {
    const form = { ar: '', en: 'Rowing', sectionId: S1, sets: '3', reps: '12', rest: '90', step: '2.5', unit: 'kg' };
    expect(exerciseInputOf(form)?.name).toEqual({ ar: 'Rowing', en: 'Rowing' });
    expect(exerciseInputOf({ ...form, en: '' })).toBeNull();
    expect(exerciseInputOf({ ...form, en: 'x'.repeat(41) })).toBeNull();
    expect(exerciseInputOf({ ...form, reps: '' })).toBeNull();
    expect(exerciseInputOf({ ...form, reps: 'abc' })).toBeNull();
    expect(exerciseInputOf({ ...form, unit: 'lb' })).toBeNull();
    // Hostile text is only text: kept as typed (the page renders it as text).
    expect(exerciseInputOf({ ...form, en: '<script>alert(1)</script>' })?.name.en).toBe('<script>alert(1)</script>');
    expect(exerciseInputOf({ ...form, en: "'; drop table gym_exercises; --" })?.name.en).toBe("'; drop table gym_exercises; --");
  });

  it('makes ids the database accepts', () => {
    const id = newGymExerciseId(1_800_000_000_000, () => 0.5);
    expect(isGymExerciseId(id)).toBe(true);
    expect(id).toMatch(/^gx_[a-z0-9]{6,20}$/);
    expect(newGymExerciseId(1_800_000_000_001, () => 0.1)).not.toBe(newGymExerciseId(1_800_000_000_000, () => 0.1));
    expect(isGymExerciseId('gx_ab')).toBe(false);
    expect(isGymExerciseId('ex-abcdef')).toBe(false);
    expect(isGymExerciseId('gx_' + 'a'.repeat(21))).toBe(false);
  });
});

// ------------------------------------------------------------ repository ----

describe('loading', () => {
  it('reads the three tables of the gym, bounded, and drops bad rows', async () => {
    const { client, calls } = fake((call) => {
      if (call.table === 'gym_exercise_sections') return { data: [sec(S1, null, 'A'), sec('bad', null, 'B')], error: null };
      if (call.table === 'gym_exercises') return { data: [exRow('gx_abcdef', S1), exRow('gx_abcdeg', S2)], error: null };
      return { data: [{ exercise_id: 'abs', section_id: S1, hidden: false }, { exercise_id: 'gx_abcdef', section_id: S1, hidden: false }], error: null };
    });
    const result = await new GymSectionsRepository(client).load(GYM);
    expect(result.ok && result.value.sections.map((s) => s.id)).toEqual([S1]);
    expect(result.ok && result.value.exercises.map((e) => e.id)).toEqual(['gx_abcdef']);
    expect(result.ok && result.value.placements.map((p) => p.exerciseId)).toEqual(['abs']);
    expect(calls.map((c) => c.table).sort()).toEqual(['gym_exercise_placement', 'gym_exercise_sections', 'gym_exercises']);
    for (const c of calls) {
      expect(eqOf(c, 'gym_id')).toBe(GYM);
      expect(c.filters.some((f) => f[0] === 'limit')).toBe(true);
    }
  });

  it('refuses a gym id that is not a UUID without asking', async () => {
    const { client, calls } = fake();
    const result = await new GymSectionsRepository(client).load("x'; drop table gyms; --");
    expect(!result.ok && result.failure.kind).toBe('not_found');
    expect(calls).toHaveLength(0);
  });

  it('fails with a kind, never the server text', async () => {
    const { client } = fake(() => ({ data: null, error: { code: 'XX000', message: 'secret internals' } }));
    const result = await new GymSectionsRepository(client).load(GYM);
    expect(!result.ok && result.failure).toEqual({ kind: 'server' });
  });
});

describe('sections', () => {
  const repo = (client: SupabaseClient) => new GymSectionsRepository(client);

  it('adds a section and a sub-section with the cleaned name and position', async () => {
    const { client, calls } = fake();
    expect((await repo(client).addSection(GYM, null, { ar: 'إحماء', en: 'Warm-up' }, 3)).ok).toBe(true);
    expect((await repo(client).addSection(GYM, S1, { ar: 'كارديو', en: 'Cardio' }, 1)).ok).toBe(true);
    expect(calls[0]).toMatchObject({ table: 'gym_exercise_sections', op: 'insert', payload: { gym_id: GYM, parent_id: null, name_ar: 'إحماء', name_en: 'Warm-up', position: 3 } });
    expect(calls[1]?.payload).toMatchObject({ parent_id: S1 });
  });

  it('refuses hostile or wrong input without a request', async () => {
    const { client, calls } = fake();
    const r = repo(client);
    const bad = [
      r.addSection(GYM, null, { ar: '', en: '' }, 1),
      r.addSection(GYM, null, { ar: 'x', en: 'y'.repeat(41) }, 1),
      r.addSection(GYM, null, { ar: 'a\u0007b', en: 'b' }, 1),
      r.addSection(GYM, null, { ar: ' x', en: 'x' }, 1),
      r.addSection(GYM, null, { ar: 'x', en: 'x' }, 0),
      r.addSection(GYM, null, { ar: 'x', en: 'x' }, 1001),
      r.addSection(GYM, null, { ar: 'x', en: 'x' }, 1.5),
      r.addSection(GYM, 'not-a-uuid', { ar: 'x', en: 'x' }, 1),
      r.addSection('nope', null, { ar: 'x', en: 'x' }, 1),
      r.addSection(GYM, null, { ar: 5 as never, en: 'x' }, 1),
      r.renameSection(GYM, S1, { ar: '', en: '' }),
      r.renameSection(GYM, "'; drop", { ar: 'x', en: 'x' }),
      r.deleteSection(GYM, 'not-a-uuid'),
    ];
    for (const result of await Promise.all(bad)) expect(!result.ok && result.failure.kind).toBe('invalid');
    expect(calls).toHaveLength(0);
  });

  it('accepts hostile text as text (it is rendered as text)', async () => {
    const { client, calls } = fake();
    const name = { ar: 'x', en: '<script>alert(1)</script>' };
    expect((await repo(client).addSection(GYM, null, name, 1)).ok).toBe(true);
    expect(calls[0]?.payload).toMatchObject({ name_en: '<script>alert(1)</script>' });
  });

  it('renames one section of the gym', async () => {
    const { client, calls } = fake(() => ({ data: [{ id: S1 }], error: null }));
    expect((await repo(client).renameSection(GYM, S1, { ar: 'جديد', en: 'New' })).ok).toBe(true);
    expect(calls[0]).toMatchObject({ op: 'update', payload: { name_ar: 'جديد', name_en: 'New' } });
    expect(eqOf(calls[0] as Call, 'id')).toBe(S1);
    expect(eqOf(calls[0] as Call, 'gym_id')).toBe(GYM);
  });

  it('says not found when the policy hides the row', async () => {
    const { client } = fake(() => ({ data: [], error: null }));
    const result = await repo(client).renameSection(GYM, S1, { ar: 'x', en: 'x' });
    expect(!result.ok && result.failure.kind).toBe('not_found');
  });

  it('moves a section by renumbering its siblings and writing only what changed', async () => {
    const { client, calls } = fake(() => ({ data: [{ id: 'x' }], error: null }));
    const siblings = sectionsOf(sec(S1, null, 'A', 1), sec(S2, null, 'B', 2), sec(S3, null, 'C', 3));
    expect((await repo(client).moveSection(GYM, S2, 'up', siblings)).ok).toBe(true);
    expect(calls.map((c) => [eqOf(c, 'id'), (c.payload as { position: number }).position])).toEqual([
      [S2, 1],
      [S1, 2],
    ]);
  });

  it('moves down, and does nothing at an end', async () => {
    const { client, calls } = fake(() => ({ data: [{ id: 'x' }], error: null }));
    const siblings = sectionsOf(sec(S1, null, 'A', 1), sec(S2, null, 'B', 2));
    await repo(client).moveSection(GYM, S1, 'down', siblings);
    expect(calls.map((c) => [eqOf(c, 'id'), (c.payload as { position: number }).position])).toEqual([
      [S2, 1],
      [S1, 2],
    ]);
    const before = calls.length;
    expect((await repo(client).moveSection(GYM, S1, 'up', siblings)).ok).toBe(true);
    expect((await repo(client).moveSection(GYM, S2, 'down', siblings)).ok).toBe(true);
    expect(calls).toHaveLength(before);
  });

  it('renumbers siblings that share a position', async () => {
    const { client, calls } = fake(() => ({ data: [{ id: 'x' }], error: null }));
    const siblings = sectionsOf(sec(S1, null, 'A', 1), sec(S2, null, 'B', 1), sec(S3, null, 'C', 1));
    await repo(client).moveSection(GYM, S3, 'up', siblings);
    expect(calls.map((c) => (c.payload as { position: number }).position).sort()).toEqual([2, 3]);
  });

  it('refuses to move a section that is not among the siblings', async () => {
    const { client, calls } = fake();
    const result = await repo(client).moveSection(GYM, S3, 'up', sectionsOf(sec(S1, null, 'A')));
    expect(!result.ok && result.failure.kind).toBe('invalid');
    expect(calls).toHaveLength(0);
  });

  it('deletes an empty section', async () => {
    const { client, calls } = fake(() => ({ data: [{ id: S1 }], error: null }));
    expect((await repo(client).deleteSection(GYM, S1)).ok).toBe(true);
    expect(calls[0]?.op).toBe('delete');
    expect(eqOf(calls[0] as Call, 'id')).toBe(S1);
  });

  it('maps a foreign-key refusal to section_not_empty', async () => {
    const { client } = fake(() => ({ data: null, error: { code: '23503', message: 'update or delete on table "gym_exercise_sections" violates foreign key constraint' } }));
    const result = await repo(client).deleteSection(GYM, S1);
    expect(!result.ok && result.failure).toEqual({ kind: 'invalid', reason: 'section_not_empty' });
    expect(!result.ok && gymSectionsFailureKey(result.failure)).toBe('gs.notEmpty');
  });

  it('says not found when nothing was deleted', async () => {
    const { client } = fake(() => ({ data: [], error: null }));
    const result = await repo(client).deleteSection(GYM, S1);
    expect(!result.ok && result.failure.kind).toBe('not_found');
  });
});

describe('gym exercises', () => {
  const sections = sectionsOf(sec(S1, null, 'A'));
  const repo = (client: SupabaseClient, ids: string[] = ['gx_first0001']) => {
    let n = 0;
    return new GymSectionsRepository(client, () => ids[Math.min(n++, ids.length - 1)] ?? 'gx_fallback1');
  };

  it('adds an exercise and answers its id', async () => {
    const { client, calls } = fake();
    const result = await repo(client).addExercise(GYM, input({ unit: 'plate', step: 1.25 }), sections, 4);
    expect(result).toEqual({ ok: true, value: 'gx_first0001' });
    expect(calls[0]).toMatchObject({
      table: 'gym_exercises',
      op: 'insert',
      payload: { id: 'gx_first0001', gym_id: GYM, section_id: S1, name_ar: 'تجديف', name_en: 'Rowing', sets: 3, reps: 12, rest_seconds: 90, step: 1.25, unit: 'plate', position: 4 },
    });
  });

  it('retries once with a new id when the id is taken', async () => {
    const { client, calls } = fake((_c, n) => (n === 1 ? { data: null, error: { code: '23505', message: 'duplicate key' } } : { data: null, error: null }));
    const result = await repo(client, ['gx_taken0001', 'gx_second001']).addExercise(GYM, input(), sections, 1);
    expect(result).toEqual({ ok: true, value: 'gx_second001' });
    expect(calls.map((c) => (c.payload as { id: string }).id)).toEqual(['gx_taken0001', 'gx_second001']);
  });

  it('gives up after one retry', async () => {
    const { client, calls } = fake(() => ({ data: null, error: { code: '23505', message: 'duplicate key' } }));
    const result = await repo(client, ['gx_a0000001', 'gx_a0000002', 'gx_a0000003']).addExercise(GYM, input(), sections, 1);
    expect(!result.ok && result.failure.kind).toBe('conflict');
    expect(calls).toHaveLength(2);
  });

  it('shows the limit reason, not the server text', async () => {
    const { client } = fake(() => ({ data: null, error: { code: '23514', message: 'too_many_gym_exercises' } }));
    const result = await repo(client).addExercise(GYM, input(), sections, 1);
    expect(!result.ok && result.failure).toEqual({ kind: 'conflict', reason: 'too_many_gym_exercises' });
    expect(!result.ok && gymSectionsFailureKey(result.failure)).toBe('gs.limitExercises');
  });

  it('refuses an exercise the database would refuse, without a request', async () => {
    const { client, calls } = fake();
    const r = repo(client);
    const results = await Promise.all([
      r.addExercise(GYM, input({ name: { ar: '', en: '' } }), sections, 1),
      r.addExercise(GYM, input({ name: { ar: 'x', en: 'y'.repeat(41) } }), sections, 1),
      r.addExercise(GYM, input({ sets: 11 }), sections, 1),
      r.addExercise(GYM, input({ reps: 0 }), sections, 1),
      r.addExercise(GYM, input({ rest: 100 }), sections, 1),
      r.addExercise(GYM, input({ step: 0 }), sections, 1),
      r.addExercise(GYM, input({ unit: 'lb' as never }), sections, 1),
      r.addExercise(GYM, input({ sectionId: S2 }), sections, 1),
      r.addExercise(GYM, input(), sections, 0),
      r.addExercise('nope', input(), sections, 1),
      r.updateExercise(GYM, 'abs', input(), sections),
      r.updateExercise(GYM, 'gx_ab', input(), sections),
      r.updateExercise(GYM, 'gx_abcdef', input({ sets: 0 }), sections),
      r.archiveExercise(GYM, 'ex-abcdef'),
      r.deleteExercise(GYM, 'ex-abcdef'),
      r.deleteExercise(GYM, 'pec_deck'),
      r.deleteExercise('not-a-uuid', 'gx_abcdef'),
      r.deleteExercise(GYM, "gx_abcdef' or 1=1"),
    ]);
    for (const result of results) expect(!result.ok && result.failure.kind).toBe('invalid');
    expect(calls).toHaveLength(0);
  });

  it('updates the editable columns only', async () => {
    const { client, calls } = fake(() => ({ data: [{ id: 'gx_abcdef' }], error: null }));
    expect((await repo(client).updateExercise(GYM, 'gx_abcdef', input(), sections)).ok).toBe(true);
    expect(Object.keys(calls[0]?.payload as object).sort()).toEqual(['name_ar', 'name_en', 'reps', 'rest_seconds', 'section_id', 'sets', 'step', 'unit']);
    expect(eqOf(calls[0] as Call, 'id')).toBe('gx_abcdef');
  });

  it('archives with a time (the database sets its own) and never deletes', async () => {
    const { client, calls } = fake(() => ({ data: [{ id: 'gx_abcdef' }], error: null }));
    expect((await repo(client).archiveExercise(GYM, 'gx_abcdef')).ok).toBe(true);
    expect(calls[0]?.op).toBe('update');
    expect(typeof (calls[0]?.payload as { archived_at: unknown }).archived_at).toBe('string');
    expect(calls.some((c) => c.op === 'delete')).toBe(false);
  });

  it('deletes one gym exercise of this gym', async () => {
    const { client, calls } = fake(() => ({ data: [{ id: 'gx_abcdef' }], error: null }));
    expect((await repo(client).deleteExercise(GYM, 'gx_abcdef')).ok).toBe(true);
    expect(calls).toHaveLength(1);
    expect(calls[0]?.op).toBe('delete');
    expect(eqOf(calls[0] as Call, 'id')).toBe('gx_abcdef');
    expect(eqOf(calls[0] as Call, 'gym_id')).toBe(GYM);
  });

  it('says not found when the delete touched nothing (gone, or not allowed)', async () => {
    const { client } = fake(() => ({ data: [], error: null }));
    const result = await repo(client).deleteExercise(GYM, 'gx_abcdef');
    expect(!result.ok && result.failure.kind).toBe('not_found');
  });
});

describe('placements', () => {
  const repo = (client: SupabaseClient) => new GymSectionsRepository(client);

  it('places by updating, and inserts when there is no row yet', async () => {
    const { client, calls } = fake((c) => (c.op === 'update' ? { data: [], error: null } : { data: null, error: null }));
    expect((await repo(client).place(GYM, 'abs', S1)).ok).toBe(true);
    expect(calls.map((c) => c.op)).toEqual(['update', 'insert']);
    expect(calls[0]?.payload).toEqual({ section_id: S1 });
    expect(calls[1]?.payload).toEqual({ gym_id: GYM, exercise_id: 'abs', section_id: S1 });
  });

  it('places by updating when the row is there (never an upsert)', async () => {
    const { client, calls } = fake(() => ({ data: [{ exercise_id: 'abs' }], error: null }));
    expect((await repo(client).place(GYM, 'abs', S1)).ok).toBe(true);
    expect(calls.map((c) => c.op)).toEqual(['update']);
  });

  it('updates again when the row appeared meanwhile', async () => {
    let updates = 0;
    const { client, calls } = fake((c) => {
      if (c.op === 'update') return { data: ++updates === 1 ? [] : [{ exercise_id: 'abs' }], error: null };
      return { data: null, error: { code: '23505', message: 'duplicate' } };
    });
    expect((await repo(client).place(GYM, 'abs', S1)).ok).toBe(true);
    expect(calls.map((c) => c.op)).toEqual(['update', 'insert', 'update']);
  });

  it('refuses a gym exercise id, a crafted id or a bad section', async () => {
    const { client, calls } = fake();
    const r = repo(client);
    const results = await Promise.all([
      r.place(GYM, 'gx_abcdef', S1),
      r.place(GYM, 'DROP TABLE', S1),
      r.place(GYM, '../plans', S1),
      r.place(GYM, 'abs', 'not-a-uuid'),
      r.hide(GYM, 'gx_abcdef', true),
      r.hide(GYM, "x'; --", true),
      r.unplace(GYM, 'gx_abcdef'),
      r.place('nope', 'abs', S1),
    ]);
    for (const result of results) expect(!result.ok && result.failure.kind).toBe('invalid');
    expect(calls).toHaveLength(0);
  });

  it('accepts a plan-written id', async () => {
    const { client } = fake(() => ({ data: [{ exercise_id: 'x' }], error: null }));
    expect((await repo(client).place(GYM, 'ex-m3k9w2a1b-2', S1)).ok).toBe(true);
  });

  it('puts an exercise back: deletes a row that only moves, keeps one that also hides', async () => {
    const { client, calls } = fake();
    expect((await repo(client).unplace(GYM, 'abs')).ok).toBe(true);
    expect(calls.map((c) => c.op)).toEqual(['delete', 'update']);
    expect(calls[0]?.filters).toContainEqual(['eq', 'hidden', false]);
    expect(calls[1]?.payload).toEqual({ section_id: null });
    expect(calls[1]?.filters).toContainEqual(['eq', 'hidden', true]);
  });

  it('hides (update, else insert) and shows again (delete a row that only hides, un-hide one that moves)', async () => {
    const { client, calls } = fake((c) => (c.op === 'update' ? { data: [], error: null } : { data: null, error: null }));
    expect((await repo(client).hide(GYM, 'plank', true)).ok).toBe(true);
    expect(calls.map((c) => c.op)).toEqual(['update', 'insert']);
    expect(calls[1]?.payload).toEqual({ gym_id: GYM, exercise_id: 'plank', hidden: true });
    calls.length = 0;
    expect((await repo(client).hide(GYM, 'plank', false)).ok).toBe(true);
    expect(calls.map((c) => c.op)).toEqual(['delete', 'update']);
    expect(calls[0]?.filters).toContainEqual(['is', 'section_id', null]);
    expect(calls[1]?.payload).toEqual({ hidden: false });
  });

  it('maps failures: forbidden, offline, limits', async () => {
    const forbidden = fake(() => ({ data: null, error: { code: '42501', message: 'new row violates row-level security policy for table "gym_exercise_placement"' } }));
    const r = await repo(forbidden.client).hide(GYM, 'plank', true);
    expect(!r.ok && gymSectionsFailureKey(r.failure)).toBe('gs.errForbidden');
    expect(gymSectionsFailureKey({ kind: 'offline' })).toBe('gs.errOffline');
    expect(gymSectionsFailureKey({ kind: 'conflict', reason: 'too_many_sections' })).toBe('gs.limitSections');
    expect(gymSectionsFailureKey({ kind: 'conflict', reason: 'too_many_placements' })).toBe('gs.limitPlacements');
    expect(gymSectionsFailureKey({ kind: 'invalid', reason: 'section_too_deep' })).toBe('gs.errInvalid');
    expect(gymSectionsFailureKey({ kind: 'server' })).toBe('gs.errServer');
  });
});
