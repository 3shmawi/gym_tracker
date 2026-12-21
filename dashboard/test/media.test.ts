/* eslint-disable @typescript-eslint/no-explicit-any, @typescript-eslint/no-unsafe-return */
import type { SupabaseClient } from '@supabase/supabase-js';
import { describe, expect, it } from 'vitest';
import { cleanStepText, customFromDays, MediaRepository, STEP_MAX_LENGTH, STEPS_MAX, stepsProblem, toCatalogPicture, toGymMedia, toSteps } from '../src/exercises/media';
import { addAll, addPicture, movePicture, pictureBase, pictureUrl, removePicture, sameList, searchWords, togglePicture } from '../src/exercises/pictures';
import { saveFailureKey } from '../src/exercises/useGymMedia';

const GYM = 'b0000000-0000-4000-8000-000000000001';
const pid = (n: number, frame: 'tension' | 'relaxation' = 'tension') => `exercises/ek-${String(n).padStart(4, '0')}-${frame}`;

// ---------------------------------------------------------------- fake ----

interface Call {
  table?: string;
  op: string;
  columns?: string;
  payload?: unknown;
  filters: [string, string, unknown][];
  rpc?: string;
  args?: unknown;
}

type Answer = { data: unknown; error: unknown };

/** A recording stand-in for the parts of SupabaseClient MediaRepository uses. */
function fake(answer: (call: Call, n: number) => Answer = () => ({ data: [], error: null })) {
  const calls: Call[] = [];
  const builder = (call: Call): any => {
    const b: any = {
      select: (columns: string) => ((call.columns = columns), b),
      insert: (payload: unknown) => ((call.op = 'insert'), (call.payload = payload), b),
      update: (payload: unknown) => ((call.op = 'update'), (call.payload = payload), b),
      delete: () => ((call.op = 'delete'), b),
      upsert: (payload: unknown) => ((call.op = 'upsert'), (call.payload = payload), b),
      eq: (c: string, v: unknown) => (call.filters.push(['eq', c, v]), b),
      in: (c: string, v: unknown) => (call.filters.push(['in', c, v]), b),
      overlaps: (c: string, v: unknown) => (call.filters.push(['overlaps', c, v]), b),
      contains: (c: string, v: unknown) => (call.filters.push(['contains', c, v]), b),
      order: (c: string, o?: unknown) => (call.filters.push(['order', c, o ?? null]), b),
      limit: (n: number) => (call.filters.push(['limit', 'rows', n]), b),
      overrideTypes: () => b,
      then: (resolve: (v: Answer) => void) => {
        calls.push(call);
        resolve(answer(call, calls.length));
      },
    };
    return b;
  };
  const client = {
    from: (table: string) => builder({ table, op: 'select', filters: [] }),
    rpc: (name: string, args: unknown) => builder({ op: 'rpc', rpc: name, args, filters: [] }),
  } as unknown as SupabaseClient;
  return { client, calls };
}

// ------------------------------------------------------------- pictures ----

describe('picture rules', () => {
  it('builds URLs only from a library id and a valid cloud name, with fixed transformations', () => {
    expect(pictureUrl('azm-media', pid(55), 'thumb')).toBe('https://res.cloudinary.com/azm-media/image/upload/c_limit,w_160,f_webp,q_auto/exercises/ek-0055-tension.png');
    expect(pictureUrl('azm-media', pid(55), 'large')).toContain('/c_limit,w_640,f_webp,q_auto/');
    expect(pictureUrl(null, pid(55), 'thumb')).toBeNull();
    for (const bad of ['https://evil.example/x.png', 'exercises/../x', 'exercises/EK-1', 'exercises/a b', 'exercises/a%2f', 'other/ek-1', 'exercises/']) {
      expect(pictureUrl('azm-media', bad, 'thumb'), bad).toBeNull();
    }
    for (const cloud of ['Azm', 'azm/x', 'evil.example', '']) expect(pictureBase(cloud), cloud).toBeNull();
  });

  it('makes search words like the app', () => {
    expect(searchWords('  Dumbbell PRESS, press!! صدر ')).toEqual(['dumbbell', 'press', 'صدر']);
    expect(searchWords("'; drop table x; --")).toEqual(['drop', 'table', 'x']);
    expect(searchWords('a b c d e f g')).toEqual(['a', 'b', 'c', 'd', 'e']);
    expect(searchWords('x'.repeat(31))).toEqual([]);
    expect(searchWords('<img src=x>')).toEqual(['img', 'src', 'x']);
    expect(searchWords(42)).toEqual([]);
  });

  it('keeps a list of at most 6 different pictures, cover first', () => {
    let list: readonly string[] = [];
    for (let i = 1; i <= 8; i++) list = addPicture(list, pid(i));
    expect(list).toHaveLength(6);
    expect(addPicture(list.slice(0, 2), pid(1))).toEqual(list.slice(0, 2));
    expect(addPicture([], 'https://evil.example/x')).toEqual([]);
    expect(togglePicture([pid(1)], pid(1))).toEqual([]);
    expect(togglePicture([pid(1)], pid(2))).toEqual([pid(1), pid(2)]);
    expect(removePicture([pid(1), pid(2)], pid(1))).toEqual([pid(2)]);
  });

  it('moves a picture one place; the ends stay put', () => {
    const list = [pid(1), pid(2), pid(3)];
    expect(movePicture(list, pid(3), -1)).toEqual([pid(1), pid(3), pid(2)]);
    expect(movePicture(list, pid(1), 1)).toEqual([pid(2), pid(1), pid(3)]);
    expect(movePicture(list, pid(1), -1)).toBe(list);
    expect(movePicture(list, pid(3), 1)).toBe(list);
    expect(movePicture(list, pid(9), 1)).toBe(list);
  });

  it('adds both frames while there is room', () => {
    expect(addAll([pid(1)], [pid(2, 'tension'), pid(2, 'relaxation')])).toEqual([pid(1), pid(2, 'tension'), pid(2, 'relaxation')]);
    const five = [1, 3, 4, 5, 6].map((n) => pid(n));
    expect(addAll(five, [pid(2, 'tension'), pid(2, 'relaxation')])).toHaveLength(6);
    expect(sameList([pid(1)], [pid(1)])).toBe(true);
    expect(sameList([pid(1), pid(2)], [pid(2), pid(1)])).toBe(false);
  });
});

// ------------------------------------------------------------ reading ----

describe('reading a gym\'s choices', () => {
  it('orders pictures by position and drops rows outside the rules', () => {
    const media = toGymMedia(
      [
        { exercise_id: 'leg_press', public_id: pid(2), position: 2 },
        { exercise_id: 'leg_press', public_id: pid(1), position: 1 },
        { exercise_id: 'leg_press', public_id: pid(1), position: 3 }, // same picture twice
        { exercise_id: 'leg_press', public_id: 'https://evil.example/x.png', position: 4 },
        { exercise_id: 'leg_press', public_id: pid(7), position: 9 },
        { exercise_id: '../etc', public_id: pid(3), position: 1 },
        { exercise_id: 'pec_deck', public_id: pid(4), position: '1' },
      ],
      [
        { exercise_id: 'leg_press', video_id: 'dQw4w9WgXcQ', start_seconds: 15, end_seconds: null },
        { exercise_id: 'pec_deck', video_id: 'javascript:x', start_seconds: null, end_seconds: null },
        { exercise_id: 'abs', video_id: 'dQw4w9WgXcQ', start_seconds: 90, end_seconds: 30 },
      ],
    );
    expect([...media.pictures.entries()]).toEqual([['leg_press', [pid(1), pid(2)]]]);
    expect([...media.videos.entries()]).toEqual([['leg_press', { id: 'dQw4w9WgXcQ', start: 15, end: null }]]);
  });

  it('takes library pictures only when the id, key and frame agree, and cleans titles', () => {
    expect(toCatalogPicture({ public_id: pid(55), exercise_key: 'ek-0055', frame: 'tension', title_en: 'Bench\u202e Press' })).toEqual({ publicId: pid(55), exerciseKey: 'ek-0055', frame: 'tension', title: 'Bench Press' });
    expect(toCatalogPicture({ public_id: pid(55), exercise_key: 'ek-0056', frame: 'tension', title_en: 'x' })).toBeNull();
    expect(toCatalogPicture({ public_id: pid(55), exercise_key: 'ek-0055', frame: 'middle', title_en: 'x' })).toBeNull();
    expect(toCatalogPicture({ public_id: 1, exercise_key: 'ek-0055', frame: 'tension', title_en: 'x' })).toBeNull();
    expect(toCatalogPicture({ public_id: pid(55), exercise_key: 'ek-0055', frame: 'tension', title_en: 'y'.repeat(200) })?.title).toHaveLength(80);
  });

  it('load: explicit columns, the gym filter and the row caps', async () => {
    const { client, calls } = fake((call) => ({ data: call.table === 'gym_exercise_images' ? [{ exercise_id: 'abs', public_id: pid(1), position: 1 }] : [], error: null }));
    const result = await new MediaRepository(client).load(GYM);
    expect(result.ok && result.value.pictures.get('abs')).toEqual([pid(1)]);
    const pics = calls.find((c) => c.table === 'gym_exercise_images');
    expect(pics?.columns).toBe('exercise_id, public_id, position');
    expect(pics?.filters).toContainEqual(['eq', 'gym_id', GYM]);
    expect(pics?.filters).toContainEqual(['limit', 'rows', 1200]);
    const vids = calls.find((c) => c.table === 'gym_exercise_videos');
    expect(vids?.columns).toBe('exercise_id, video_id, start_seconds, end_seconds');
    expect(vids?.filters).toContainEqual(['limit', 'rows', 300]);
  });

  it('load: a crafted gym id never reaches the server', async () => {
    const { client, calls } = fake();
    const result = await new MediaRepository(client).load("x' or 1=1 --");
    expect(result).toEqual({ ok: false, failure: { kind: 'not_found' } });
    expect(calls).toHaveLength(0);
  });

  it('load: a failure becomes a Failure, never a throw', async () => {
    const { client } = fake(() => ({ data: null, error: { code: '42501', message: 'permission denied for table gym_exercise_images' } }));
    expect(await new MediaRepository(client).load(GYM)).toEqual({ ok: false, failure: { kind: 'forbidden' } });
  });
});

// --------------------------------------------------------------- steps ----

const step = (en: string, ar = '') => ({ ar, en });

describe('reading a gym\'s steps', () => {
  it('orders by position and drops rows outside the rules', () => {
    const steps = toSteps([
      { position: 3, text_ar: '', text_en: 'Third' },
      { position: 1, text_ar: 'أول', text_en: '' },
      { position: 2, text_ar: '', text_en: '' }, // both empty
      { position: 2, text_ar: 'x', text_en: 'dup of 2? no: first valid 2' },
      { position: 2, text_ar: 'y', text_en: 'second 2' }, // same position twice
      { position: 9, text_ar: '', text_en: 'too far' },
      { position: 0, text_ar: '', text_en: 'zero' },
      { position: '4', text_ar: '', text_en: 'string position' },
      { position: 5, text_ar: 7, text_en: 'not a string' },
      { position: 6, text_ar: '', text_en: 'x'.repeat(301) },
    ]);
    expect(steps).toEqual([{ ar: 'أول', en: '' }, { ar: 'x', en: 'dup of 2? no: first valid 2' }, { ar: '', en: 'Third' }]);
  });

  it('keeps hostile text as plain text and removes hidden characters', () => {
    expect(toSteps([{ position: 1, text_ar: '', text_en: '<script>alert(1)</script>\u202e  Press' }])).toEqual([{ ar: '', en: '<script>alert(1)</script> Press' }]);
  });

  it('steps(): asks for this gym and exercise only, ordered, 8 rows at most', async () => {
    const { client, calls } = fake(() => ({ data: [{ position: 2, text_ar: '', text_en: 'B' }, { position: 1, text_ar: '', text_en: 'A' }], error: null }));
    const result = await new MediaRepository(client).steps(GYM, 'leg_press');
    expect(result.ok && result.value).toEqual([step('A'), step('B')]);
    expect(calls[0]?.table).toBe('gym_exercise_steps');
    expect(calls[0]?.columns).toBe('position, text_ar, text_en');
    expect(calls[0]?.filters).toEqual([['eq', 'gym_id', GYM], ['eq', 'exercise_id', 'leg_press'], ['order', 'position', null], ['limit', 'rows', 8]]);
  });

  it('steps(): crafted ids never reach the server; a failure is a Failure', async () => {
    const { client, calls } = fake();
    expect((await new MediaRepository(client).steps(GYM, "x'; --")).ok).toBe(false);
    expect((await new MediaRepository(client).steps('nope', 'abs')).ok).toBe(false);
    expect(calls).toHaveLength(0);
    const bad = fake(() => ({ data: null, error: { code: '42501', message: 'permission denied' } }));
    expect(await new MediaRepository(bad.client).steps(GYM, 'abs')).toEqual({ ok: false, failure: { kind: 'forbidden' } });
  });

  it('load(): the exercise ids with steps; a failed steps read does not break pictures and videos', async () => {
    const { client, calls } = fake((call) => {
      if (call.table === 'gym_exercise_steps') return { data: [{ exercise_id: 'abs' }, { exercise_id: 'abs' }, { exercise_id: '../x' }, { exercise_id: 'ex-abc1' }], error: null };
      return { data: call.table === 'gym_exercise_images' ? [{ exercise_id: 'abs', public_id: pid(1), position: 1 }] : [], error: null };
    });
    const result = await new MediaRepository(client).load(GYM);
    expect(result.ok && [...result.value.steps].sort()).toEqual(['abs', 'ex-abc1']);
    const stepsCall = calls.find((c) => c.table === 'gym_exercise_steps');
    expect(stepsCall?.columns).toBe('exercise_id');
    expect(stepsCall?.filters).toContainEqual(['eq', 'gym_id', GYM]);
    expect(stepsCall?.filters).toContainEqual(['limit', 'rows', 4000]);

    const broken = fake((call) => (call.table === 'gym_exercise_steps' ? { data: null, error: { code: '42P01', message: 'relation does not exist' } } : { data: call.table === 'gym_exercise_images' ? [{ exercise_id: 'abs', public_id: pid(1), position: 1 }] : [], error: null }));
    const ok = await new MediaRepository(broken.client).load(GYM);
    expect(ok.ok && ok.value.pictures.get('abs')).toEqual([pid(1)]);
    expect(ok.ok && ok.value.steps.size).toBe(0);
  });
});

describe('step rules', () => {
  it('cleans a text: control characters removed, spaces and line breaks collapsed, trimmed', () => {
    expect(cleanStepText('  a \n\t b\u0007c\u202e  ')).toBe('a bc');
    expect(cleanStepText(5)).toBe('');
  });

  it('accepts 1 to 8 steps of up to 300 letters, in one language or both', () => {
    expect(stepsProblem([])).toBeNull();
    expect(stepsProblem([step('x'.repeat(STEP_MAX_LENGTH))])).toBeNull();
    expect(stepsProblem([step('', 'ع'.repeat(300)), step('b', 'ب')])).toBeNull();
    expect(stepsProblem(Array.from({ length: STEPS_MAX }, () => step('a')))).toBeNull();
  });

  it.each([
    ['9 steps', Array.from({ length: 9 }, () => step('a')), 'too_many'],
    ['301 letters', [step('x'.repeat(301))], 'too_long'],
    ['301 Arabic letters', [step('', 'ع'.repeat(301))], 'too_long'],
    ['an empty step', [step('')], 'empty_step'],
    ['only whitespace', [step('   \n\t ', ' ')], 'empty_step'],
    ['only control characters', [step('\u0000\u0007\u200b')], 'empty_step'],
  ])('refuses %s', (_name, steps, problem) => {
    expect(stepsProblem(steps)).toBe(problem);
  });

  it('counts the cleaned text: padding does not make a step too long, and markup or SQL is just text', () => {
    expect(stepsProblem([step(`${' '.repeat(50)}${'x'.repeat(300)}${' '.repeat(50)}`)])).toBeNull();
    expect(stepsProblem([step('<script>alert(1)</script>'), step("'; drop table gym_exercise_steps; --")])).toBeNull();
  });

  it('counts letters, not UTF-16 units (an emoji is one)', () => {
    expect(stepsProblem([step('😀'.repeat(300))])).toBeNull();
    expect(stepsProblem([step('😀'.repeat(301))])).toBe('too_long');
  });
});

describe('saving steps', () => {
  it('replaces the list in one RPC call with the exact JSON, in order, cleaned', async () => {
    const { client, calls } = fake(() => ({ data: null, error: null }));
    const result = await new MediaRepository(client).saveSteps(GYM, 'leg_press', [step('  First  \n step ', 'أول'), step('Second')]);
    expect(result.ok).toBe(true);
    expect(calls).toEqual([
      { op: 'rpc', rpc: 'set_gym_exercise_steps', args: { p_gym_id: GYM, p_exercise_id: 'leg_press', p_steps: [{ ar: 'أول', en: 'First step' }, { ar: '', en: 'Second' }] }, filters: [] },
    ]);
  });

  it('an empty list removes the gym\'s steps', async () => {
    const { client, calls } = fake(() => ({ data: null, error: null }));
    await new MediaRepository(client).saveSteps(GYM, 'leg_press', []);
    expect((calls[0]?.args as { p_steps: unknown }).p_steps).toEqual([]);
  });

  it('sends hostile text as data, never as part of a query', async () => {
    const { client, calls } = fake(() => ({ data: null, error: null }));
    await new MediaRepository(client).saveSteps(GYM, 'leg_press', [step("<img src=x onerror=alert(1)>'; drop table x; --")]);
    expect((calls[0]?.args as { p_steps: unknown }).p_steps).toEqual([{ ar: '', en: "<img src=x onerror=alert(1)>'; drop table x; --" }]);
  });

  it.each([
    ['9 steps', GYM, 'leg_press', Array.from({ length: 9 }, () => step('a')), 'conflict'],
    ['301 letters', GYM, 'leg_press', [step('x'.repeat(301))], 'invalid'],
    ['an empty step', GYM, 'leg_press', [step('  ')], 'invalid'],
    ['a hostile exercise id', GYM, "leg_press'; --", [step('a')], 'invalid'],
    ['a crafted gym id', 'not-a-gym', 'leg_press', [step('a')], 'invalid'],
  ])('refuses %s before any request', async (_name, gym, exercise, steps, kind) => {
    const { client, calls } = fake();
    const result = await new MediaRepository(client).saveSteps(gym, exercise, steps);
    expect(!result.ok && result.failure.kind).toBe(kind);
    expect(calls).toHaveLength(0);
  });

  it('turns the server\'s refusals into fixed messages', async () => {
    const answers: [unknown, string][] = [
      [{ code: '42501', message: 'forbidden' }, 'media.errForbidden'],
      [{ code: '23514', message: 'too_many_steps_in_gym' }, 'media.errGymSteps'],
      [{ code: '23514', message: 'too_many_steps' }, 'steps.max'],
      [{ code: '23514', message: 'new row violates check constraint "gym_exercise_steps_text_en_rules"' }, 'media.errInvalid'],
      [{ code: '22023', message: 'invalid_list' }, 'media.errInvalid'],
      [{ code: 'XX000', message: '<b>internal</b>' }, 'media.errServer'],
      [{ code: 'PGRST301', message: 'JWT expired' }, 'fail.session'],
    ];
    for (const [error, key] of answers) {
      const { client } = fake(() => ({ data: null, error }));
      const result = await new MediaRepository(client).saveSteps(GYM, 'leg_press', [step('a')]);
      expect(result.ok ? null : saveFailureKey(result.failure), JSON.stringify(error)).toBe(key);
    }
  });
});

describe('the picture library catalog', () => {
  const row = (n: number, frame: 'tension' | 'relaxation', extra: Record<string, unknown> = {}) => ({
    public_id: pid(n, frame),
    exercise_key: `ek-${String(n).padStart(4, '0')}`,
    frame,
    title_en: `Move ${n}`,
    keywords: ['press'],
    muscle_groups: ['chest'],
    equipment: ['dumbbell'],
    ...extra,
  });

  it('reads the whole library in one request, with no keyword filter', async () => {
    const { client, calls } = fake(() => ({ data: [row(55, 'relaxation'), row(55, 'tension')], error: null }));
    const result = await new MediaRepository(client).catalog();
    expect(calls).toHaveLength(1);
    expect(calls[0]?.table).toBe('exercise_images');
    expect(calls[0]?.columns).toBe('public_id, exercise_key, frame, title_en, keywords, muscle_groups, equipment');
    expect(calls[0]?.filters).toContainEqual(['limit', 'rows', 1000]);
    expect(calls[0]?.filters.map((f) => f[0]).filter((k) => ['contains', 'overlaps', 'in', 'eq'].includes(k))).toEqual([]);
    expect(result.ok && result.value.map((e) => [e.exerciseKey, e.frames.map((f) => f.frame)])).toEqual([['ek-0055', ['tension', 'relaxation']]]);
  });

  it('skips invalid rows and drops bad array items', async () => {
    const rows = [
      row(1, 'tension', { keywords: ['ok', 7, null, 'x'.repeat(61), { a: 1 }], muscle_groups: ['chest', 'wings', 3], equipment: 'dumbbell' }),
      { ...row(2, 'tension'), public_id: 'exercises/../../x' },
      row(3, 'tension', { keywords: 'not an array', muscle_groups: null }),
    ];
    const { client } = fake(() => ({ data: rows, error: null }));
    const result = await new MediaRepository(client).catalog();
    expect(result.ok && result.value.map((e) => e.exerciseKey)).toEqual(['ek-0001', 'ek-0003']);
    const first = result.ok ? result.value[0] : undefined;
    expect(first?.muscles).toEqual(['chest']);
    expect(first?.equipment).toEqual(['other']);
    expect(first?.tokens).toContain('ok');
    expect(first?.tokens.some((t) => t.length > 60)).toBe(false);
  });

  it('keeps a successful answer: the second call makes no request', async () => {
    const { client, calls } = fake(() => ({ data: [row(1, 'tension')], error: null }));
    const repo = new MediaRepository(client);
    const one = await repo.catalog();
    const two = await repo.catalog();
    expect(calls).toHaveLength(1);
    expect(two).toBe(one);
  });

  it('a failure is returned, not kept: the next call asks again', async () => {
    let fail = true;
    const { client, calls } = fake(() => (fail ? { data: null, error: { code: 'XX000', message: 'boom' } } : { data: [row(1, 'tension')], error: null }));
    const repo = new MediaRepository(client);
    expect((await repo.catalog()).ok).toBe(false);
    fail = false;
    const again = await repo.catalog();
    expect(again.ok).toBe(true);
    expect(calls).toHaveLength(2);
  });

  it('describe: only library ids, at most 6', async () => {
    const { client, calls } = fake(() => ({ data: [], error: null }));
    await new MediaRepository(client).describe([pid(1), 'https://evil.example', pid(1), ...[2, 3, 4, 5, 6, 7, 8].map((n) => pid(n))]);
    expect(calls[0]?.filters).toContainEqual(['in', 'public_id', [1, 2, 3, 4, 5, 6].map((n) => pid(n))]);
  });
});

// ------------------------------------------------------------ writing ----

describe('saving pictures', () => {
  it('replaces the list in one RPC call, in order', async () => {
    const { client, calls } = fake(() => ({ data: null, error: null }));
    const result = await new MediaRepository(client).savePictures(GYM, 'leg_press', [pid(2), pid(1)]);
    expect(result.ok).toBe(true);
    expect(calls).toEqual([{ op: 'rpc', rpc: 'set_gym_exercise_pictures', args: { p_gym_id: GYM, p_exercise_id: 'leg_press', p_public_ids: [pid(2), pid(1)] }, filters: [] }]);
  });

  it('an empty list removes them all', async () => {
    const { client, calls } = fake(() => ({ data: null, error: null }));
    await new MediaRepository(client).savePictures(GYM, 'leg_press', []);
    expect((calls[0]?.args as { p_public_ids: unknown }).p_public_ids).toEqual([]);
  });

  it.each([
    ['a 7th picture', GYM, 'leg_press', [1, 2, 3, 4, 5, 6, 7].map((n) => pid(n)), 'conflict'],
    ['the same picture twice', GYM, 'leg_press', [pid(1), pid(1)], 'invalid'],
    ['a URL', GYM, 'leg_press', ['https://evil.example/x.png'], 'invalid'],
    ['a hostile exercise id', GYM, "leg_press'; --", [pid(1)], 'invalid'],
    ['a path as exercise id', GYM, '../plans', [pid(1)], 'invalid'],
    ['a crafted gym id', 'not-a-gym', 'leg_press', [pid(1)], 'invalid'],
  ])('refuses %s before any request', async (_name, gym, exercise, ids, kind) => {
    const { client, calls } = fake();
    const result = await new MediaRepository(client).savePictures(gym, exercise, ids);
    expect(result.ok).toBe(false);
    expect(!result.ok && result.failure.kind).toBe(kind);
    expect(calls).toHaveLength(0);
  });

  it('turns the server\'s refusals into fixed messages', async () => {
    const answers: [unknown, string][] = [
      [{ code: '42501', message: 'forbidden' }, 'media.errForbidden'],
      [{ code: '23514', message: 'too_many_pictures_in_gym' }, 'media.errGymPictures'],
      [{ code: '23514', message: 'too_many_pictures' }, 'pic.full'],
      [{ code: '23503', message: 'insert or update on table violates foreign key constraint' }, 'media.errInvalid'],
      [{ code: '22023', message: 'duplicate_picture' }, 'media.errInvalid'],
      [{ code: 'XX000', message: '<b>internal</b>' }, 'media.errServer'],
      [{ code: 'PGRST301', message: 'JWT expired' }, 'fail.session'],
    ];
    for (const [error, key] of answers) {
      const { client } = fake(() => ({ data: null, error }));
      const result = await new MediaRepository(client).savePictures(GYM, 'leg_press', [pid(1)]);
      expect(result.ok ? null : saveFailureKey(result.failure), JSON.stringify(error)).toBe(key);
    }
  });
});

describe('saving the video', () => {
  const VIDEO = { id: 'dQw4w9WgXcQ', start: 15, end: null };

  it('changes the existing row in place (no upsert, only the updatable columns)', async () => {
    const { client, calls } = fake(() => ({ data: [{ exercise_id: 'leg_press' }], error: null }));
    expect((await new MediaRepository(client).saveVideo(GYM, 'leg_press', VIDEO, true)).ok).toBe(true);
    expect(calls).toHaveLength(1);
    expect(calls[0]?.op).toBe('update');
    expect(calls[0]?.payload).toEqual({ video_id: 'dQw4w9WgXcQ', start_seconds: 15, end_seconds: null });
    expect(calls[0]?.filters).toEqual([['eq', 'gym_id', GYM], ['eq', 'exercise_id', 'leg_press']]);
    expect(calls.some((c) => c.op === 'upsert')).toBe(false);
  });

  it('adds a row when the gym has none', async () => {
    const { client, calls } = fake(() => ({ data: null, error: null }));
    expect((await new MediaRepository(client).saveVideo(GYM, 'leg_press', VIDEO, false)).ok).toBe(true);
    expect(calls.map((c) => c.op)).toEqual(['insert']);
    expect(calls[0]?.payload).toEqual({ gym_id: GYM, exercise_id: 'leg_press', video_id: 'dQw4w9WgXcQ', start_seconds: 15, end_seconds: null });
  });

  it('someone added one meanwhile (23505): changes it instead', async () => {
    const { client, calls } = fake((call) => (call.op === 'insert' ? { data: null, error: { code: '23505', message: 'duplicate key' } } : { data: [{ exercise_id: 'leg_press' }], error: null }));
    expect((await new MediaRepository(client).saveVideo(GYM, 'leg_press', VIDEO, false)).ok).toBe(true);
    expect(calls.map((c) => c.op)).toEqual(['insert', 'update']);
  });

  it('the row went away meanwhile: adds it again', async () => {
    const { client, calls } = fake((call) => ({ data: call.op === 'update' ? [] : null, error: null }));
    expect((await new MediaRepository(client).saveVideo(GYM, 'leg_press', VIDEO, true)).ok).toBe(true);
    expect(calls.map((c) => c.op)).toEqual(['update', 'insert']);
  });

  it('RLS hides the row and refuses the insert: forbidden', async () => {
    const { client } = fake((call) => (call.op === 'insert' ? { data: null, error: { code: '42501', message: 'new row violates row-level security policy' } } : { data: [], error: null }));
    const result = await new MediaRepository(client).saveVideo(GYM, 'leg_press', VIDEO, true);
    expect(!result.ok && result.failure.kind).toBe('forbidden');
  });

  it('the gym has 300 videos', async () => {
    const { client } = fake(() => ({ data: null, error: { code: '23514', message: 'too_many_videos_in_gym' } }));
    const result = await new MediaRepository(client).saveVideo(GYM, 'leg_press', VIDEO, false);
    expect(result.ok ? null : saveFailureKey(result.failure)).toBe('media.errGymVideos');
  });

  it.each([
    ['a URL as id', { id: 'https://youtu.be/dQw4w9WgXcQ', start: null, end: null }],
    ['a short id', { id: 'dQw4w9WgXc', start: null, end: null }],
    ['end before start', { id: 'dQw4w9WgXcQ', start: 90, end: 30 }],
    ['a negative start', { id: 'dQw4w9WgXcQ', start: -1, end: null }],
  ])('refuses %s before any request', async (_name, video) => {
    const { client, calls } = fake();
    expect((await new MediaRepository(client).saveVideo(GYM, 'leg_press', video, false)).ok).toBe(false);
    expect(calls).toHaveLength(0);
  });

  it('removes the gym\'s video of one exercise only', async () => {
    const { client, calls } = fake(() => ({ data: null, error: null }));
    expect((await new MediaRepository(client).removeVideo(GYM, 'leg_press')).ok).toBe(true);
    expect(calls[0]?.op).toBe('delete');
    expect(calls[0]?.filters).toEqual([['eq', 'gym_id', GYM], ['eq', 'exercise_id', 'leg_press']]);
    const crafted = fake();
    expect((await new MediaRepository(crafted.client).removeVideo(GYM, '*')).ok).toBe(false);
    expect(crafted.calls).toHaveLength(0);
  });
});

// ------------------------------------------------- exercises in plans ----

const MEMBER = 'c0000000-0000-4000-8000-000000000002';
const planDay = (...exercises: unknown[]) => ({ id: 'd1', name: { en: 'Day', ar: 'يوم' }, exercises });
const ex = (id: unknown, en: unknown, ar: unknown) => ({ id, name: { en, ar }, sets: 3, reps: 10, rest: 90, step: 2.5, superset: false, unit: 'kg' });

describe('exercises written into plans', () => {
  it('keeps only ids of the app\'s shape that are not the library\'s, once each', () => {
    const list = customFromDays([
      [planDay(ex('flat_db_press', 'Press', 'ضغط'), ex('ex-abc123', 'Testt', 'تيست'), ex('ex-abc123', 'Again', 'تاني'))],
      [planDay(ex('ex-abc123-2', 'Second', ''))],
    ]);
    expect(list.map((e) => e.id)).toEqual(['ex-abc123', 'ex-abc123-2']);
    expect(list[0]).toMatchObject({ en: 'Testt', ar: 'تيست', muscle: null, custom: true, libraryVideo: false });
    // A missing language falls back to the other one.
    expect(list[1]).toMatchObject({ en: 'Second', ar: 'Second' });
  });

  it('drops hostile or malformed entries without throwing', () => {
    const bad = [
      null,
      'x',
      42,
      {},
      [null, 'x', { exercises: 'no' }, { exercises: [null, 1, 'x', {}] }],
      [planDay(ex('ex-<img src=x>', 'A', 'A'), ex('../../etc', 'A', 'A'), ex('EX-ABC', 'A', 'A'), ex(7, 'A', 'A'), ex('ex-ok1', '', ''), ex('ex-ok2', 12, null))],
      [planDay(ex(`ex-${'a'.repeat(30)}`, 'Long', 'Long'))],
    ];
    expect(customFromDays(bad)).toEqual([]);
  });

  it('cleans names (control and bidi characters) and stops at the cap', () => {
    const [one] = customFromDays([[planDay(ex('ex-aa1', 'Bench\u202E  Press\u0007', 'x'))]]);
    expect(one?.en).toBe('Bench Press');
    const many = Array.from({ length: 300 }, (_, i) => ex(`ex-n${i}`, `E${i}`, `E${i}`));
    expect(customFromDays([[planDay(...many)]])).toHaveLength(200);
  });

  it('asks the RPC gym_custom_exercises first and checks every row it answers', async () => {
    const { client, calls } = fake(() => ({
      data: [
        { id: 'ex-abc123', name_ar: 'تيست', name_en: 'Testt' },
        { id: 'ex-abc123', name_ar: 'again', name_en: 'again' },
        { id: 'flat_db_press', name_ar: 'x', name_en: 'x' },
        { id: 'ex-EVIL', name_ar: 'x', name_en: 'x' },
        { id: 'ex-empty', name_ar: ' ', name_en: '' },
        { id: 'ex-onlyen', name_ar: '', name_en: `Only${String.fromCharCode(0x202e)}  EN` },
        null,
      ],
      error: null,
    }));
    const result = await new MediaRepository(client).customExercises(GYM);
    expect(result.ok && result.value.map((e) => [e.id, e.en, e.ar])).toEqual([
      ['ex-abc123', 'Testt', 'تيست'],
      ['ex-onlyen', 'Only EN', 'Only EN'],
    ]);
    expect(calls).toHaveLength(1);
    expect(calls[0]).toMatchObject({ op: 'rpc', rpc: 'gym_custom_exercises', args: { p_gym: GYM } });
  });

  it('shows a refusal of the RPC as a failure, not as an empty list', async () => {
    const { client, calls } = fake(() => ({ data: null, error: { code: '42501', message: 'forbidden' } }));
    const result = await new MediaRepository(client).customExercises(GYM);
    expect(result).toEqual({ ok: false, failure: { kind: 'forbidden', reason: 'forbidden' } });
    expect(calls).toHaveLength(1);
  });

  it.each(['PGRST202', '42883'])('before the RPC exists (%s) it asks for the gym\'s memberships, then only their plans\' day lists', async (code) => {
    const { client, calls } = fake((call) =>
      call.op === 'rpc'
        ? { data: null, error: { code, message: 'no such function' } }
        : call.table === 'memberships'
          ? { data: [{ id: MEMBER }, { id: 'nope' }], error: null }
          : { data: [{ days: [planDay(ex('ex-abc123', 'Testt', 'تيست'))] }], error: null },
    );
    const result = await new MediaRepository(client).customExercises(GYM);
    expect(result.ok && result.value.map((e) => e.id)).toEqual(['ex-abc123']);
    expect(calls[0]).toMatchObject({ op: 'rpc', rpc: 'gym_custom_exercises' });
    expect(calls[1]).toMatchObject({ table: 'memberships', columns: 'id' });
    expect(calls[1]?.filters).toContainEqual(['eq', 'gym_id', GYM]);
    expect(calls[2]).toMatchObject({ table: 'plans', columns: 'days:body->days' });
    expect(calls[2]?.filters).toContainEqual(['in', 'membership_id', [MEMBER]]);
  });

  it('refuses a bad gym id and survives a failed read', async () => {
    const { client, calls } = fake();
    const bad = await new MediaRepository(client).customExercises('x');
    expect(bad.ok).toBe(false);
    expect(calls).toHaveLength(0);
    const down = fake(() => ({ data: null, error: { code: '42501', message: 'denied' } }));
    expect((await new MediaRepository(down.client).customExercises(GYM)).ok).toBe(false);
  });
});
