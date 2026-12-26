import type { SupabaseClient } from '@supabase/supabase-js';
import { describe, expect, it, vi } from 'vitest';
import { routeAllowed } from '../src/app/access';
import { parsePath, pathOf } from '../src/app/router';
import { CHECKIN_COLUMNS, toCheckin, toCheckinNutrition } from '../src/coaching/checkins';
import { CoachingRepository } from '../src/coaching/coaching';
import { mealsOk, newId, parseMeals, sumHint, textBad, type Meal } from '../src/coaching/meals';
import { bodyOf, formOf, NutritionRepository, templateBodyOf, toDay, toTemplate, withTemplate, type Body } from '../src/coaching/nutrition';
import { dayRowText } from '../src/coaching/nutritionText';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import { makeI18n } from '../src/i18n';

const GYM = 'b0000000-0000-4000-8000-000000000001';
const M = '0b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c11';
const T = '0b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c22';
const targets = { protein_g: 150, carbs_g: 200, fat_g: 60 };
const meal = (over: Partial<Meal> = {}): Meal => ({ id: 'm1', name: 'Lunch', options: [{ id: 'o1', name: 'Chicken', foods: 'Rice\nSalad', protein_g: 100, carbs_g: 200, fat_g: 60 }], ...over });
const option = (over: Record<string, unknown>) => ({ id: 'o1', name: 'A', ...over });
const withOption = (over: Record<string, unknown>) => [{ id: 'm1', name: 'Lunch', options: [option(over)] }];

describe('parseMeals', () => {
  it('reads meals, keeps unknown keys, and reads no key as no meals', () => {
    const stored = [{ ...meal(), colour: 'red' }];
    expect(parseMeals(stored)).toBe(stored);
    expect(parseMeals(undefined)).toEqual([]);
  });
  it('refuses hostile values', () => {
    const many = (n: number) => Array.from({ length: n }, (_, i) => meal({ id: `m${String(i)}` }));
    for (const bad of [
      null, 'x', 5, {}, ['kept'], [null], [[]], many(9),
      [meal({ id: 'M1' })], [meal({ id: 'a'.repeat(17) })], [meal({ id: '' })], [meal(), meal()],
      [meal({ name: '' })], [meal({ name: 'x'.repeat(61) })], [{ ...meal(), name: 5 }],
      [meal({ options: [] })], [{ id: 'm1', name: 'L', options: 'x' }], [meal({ options: Array.from({ length: 7 }, (_, i) => ({ id: `o${String(i)}`, name: 'A' })) })],
      [meal({ options: [option({}), option({})] })],
      withOption({ foods: '' }), withOption({ foods: 'x'.repeat(301) }), withOption({ foods: 4 }),
      withOption({ protein_g: 1 }), withOption({ protein_g: 1, carbs_g: 1 }), withOption({ protein_g: '1', carbs_g: 1, fat_g: 1 }),
      withOption({ protein_g: 1001, carbs_g: 0, fat_g: 0 }), withOption({ protein_g: 0, carbs_g: 0, fat_g: 401 }), withOption({ protein_g: 1.5, carbs_g: 0, fat_g: 0 }),
    ]) {
      expect(parseMeals(bad), JSON.stringify(bad)).toBeNull();
    }
  });
});

describe('text rules', () => {
  it('mirrors nutrition_text_ok', () => {
    expect(textBad('💪'.repeat(60), 60, false)).toBe(false);
    expect(textBad('a\nb', 300, true)).toBe(false);
    for (const bad of ['', ' a', 'a ', '\u00a0a', 'a\ufeff', 'a\nb', 'a\tb', 'a\u0000', 'a\u2028b', 'a\u202eb', 'x'.repeat(61)]) expect(textBad(bad, 60, false), JSON.stringify(bad)).toBe(true);
    expect(mealsOk([meal()])).toBe(true);
    expect(mealsOk([meal({ name: ' Lunch' })])).toBe(false);
    expect(mealsOk([meal({ options: [{ id: 'o1', name: 'a\u202e' }] })])).toBe(false);
    expect(mealsOk([meal({ options: [{ id: 'o1', name: 'a', foods: 'a\tb' }] })])).toBe(false);
  });
});

describe('ids', () => {
  it('are new, short and unique', () => {
    const ids = new Set<string>();
    for (let i = 0; i < 200; i++) ids.add(newId(ids));
    expect(ids.size).toBe(200);
    for (const id of ids) expect(id).toMatch(/^[a-z0-9]{1,16}$/);
  });
  it('skips a taken one', () => {
    const spy = vi.spyOn(crypto, 'getRandomValues').mockImplementationOnce((a) => { (a as Uint8Array).fill(0); return a; }).mockImplementationOnce((a) => { (a as Uint8Array).fill(1); return a; });
    expect(newId(['aaaaaaaa'])).toBe('bbbbbbbb');
    spy.mockRestore();
  });
});

describe('the sum hint', () => {
  const first = (p: number): Meal => meal({ id: `m${String(p)}`, options: [{ id: 'o1', name: 'A', protein_g: p, carbs_g: 0, fat_g: 0 }] });
  it('says on target within 10 %, else how far off, on the first options only', () => {
    expect(sumHint([], 2000)).toBeNull();
    expect(sumHint([first(450)], 2000)).toEqual({ kind: 'on', total: 1800 });
    expect(sumHint([first(550)], 2000)).toEqual({ kind: 'on', total: 2200 });
    expect(sumHint([first(449)], 2000)).toEqual({ kind: 'under', total: 1796, by: 204 });
    expect(sumHint([first(551)], 2000)).toEqual({ kind: 'over', total: 2204, by: 204 });
    expect(sumHint([meal({ options: [{ id: 'o1', name: 'A', protein_g: 500, carbs_g: 0, fat_g: 0 }, { id: 'o2', name: 'B' }] })], 2000)).toEqual({ kind: 'on', total: 2000 });
    expect(sumHint([first(500)], null)).toBeNull();
  });
  it("can't be worked out when a first option has no macros", () => {
    expect(sumHint([first(500), meal({ options: [{ id: 'o1', name: 'A' }] })], 2000)).toEqual({ kind: 'unknown' });
  });
});

describe('the body with meals', () => {
  const stored: Body = { targets, note: 'hi', meals: [meal()], extra: 1 };
  it('keeps the stored value when none is given, replaces it, and drops the key with the last meal', () => {
    expect(bodyOf({ targets, meals: ['kept'] }, formOf({ targets }))).toEqual({ targets, meals: ['kept'] });
    const next = [meal({ name: 'Dinner' })];
    expect(bodyOf(stored, formOf(stored), next)).toEqual({ targets, note: 'hi', meals: next, extra: 1 });
    expect(bodyOf(stored, formOf(stored), [])).toEqual({ targets, note: 'hi', extra: 1 });
  });
  it('takes a template: its targets and meals, the note and other keys stay', () => {
    const template = { targets: { protein_g: 90, carbs_g: 180, fat_g: 40, water_ml: 2000 }, meals: [meal({ id: 'zz' })] };
    expect(withTemplate({ targets: { ...targets, water_ml: 1 }, note: 'old', meals: ['kept'], extra: 1 }, template, ' mine ')).toEqual({ ...template, note: 'mine', extra: 1 });
    expect(withTemplate(null, template, '')).toEqual(template);
  });
  it('makes a template from a plan: known targets and meals only', () => {
    expect(templateBodyOf({ targets: { ...targets, fibre_g: 3 }, note: 'n', meals: [meal()], extra: 1 })).toEqual({ targets, meals: [meal()] });
  });
});

describe('templates and days', () => {
  const row = { id: T, name: 'Fat loss', version: 2, body: { targets, meals: [meal()] } };
  it('reads a row, and marks a body it cannot read', () => {
    expect(toTemplate(row)).toEqual({ id: T, name: 'Fat loss', version: 2, body: row.body });
    for (const body of [null, {}, { targets }, { targets, meals: ['x'] }, { targets: { protein_g: -1 }, meals: [meal()] }]) expect(toTemplate({ ...row, body })?.body, JSON.stringify(body)).toBeNull();
    for (const bad of [null, { ...row, id: 'x' }, { ...row, version: 0 }, { ...row, name: 7 }, { ...row, name: '\u202e' }]) expect(toTemplate(bad), JSON.stringify(bad)).toBeNull();
  });
  it('reads ticks defensively, and "Not followed" wins', () => {
    const t = makeI18n('en').t;
    const day = (over: Record<string, unknown>) => toDay({ day: '2026-12-19', followed: 'partly', ...over }) ?? undefined;
    expect(dayRowText(t, day({ meals: { a: 'b', c: 'd' }, meals_total: 4 }), false)).toBe('2 of 4 meals');
    expect(dayRowText(t, day({ followed: 'followed', meals: { a: 'b' }, meals_total: 1 }), true)).toBe('1 of 1 meals');
    expect(dayRowText(t, day({ followed: 'not_followed', meals: { a: 'b' }, meals_total: 4 }), false)).toBe('Not followed');
    for (const over of [{}, { meals: {}, meals_total: 4 }, { meals: ['a'], meals_total: 4 }, { meals: 'x', meals_total: 4 }, { meals: { a: 'b' } }, { meals: { a: 'b' }, meals_total: 9 }, { meals: { a: 'b', c: 'd' }, meals_total: 1 }, { meals: { a: 'b' }, meals_total: '4' }]) {
      expect(dayRowText(t, day(over), false), JSON.stringify(over)).toBe('Partly');
    }
  });
});

function fake(data: unknown = { id: T, version: 1 }) {
  const selects: string[] = [];
  const list: unknown[] = [];
  const from = vi.fn(() => {
    const q = {
      select: (columns: string) => { selects.push(columns); return q; },
      eq: () => q,
      order: () => q,
      limit: () => q,
      then: (done: (r: { data: unknown; error: unknown }) => unknown) => Promise.resolve({ data: list, error: null }).then(done),
    };
    return q;
  });
  const rpc = vi.fn(() => Promise.resolve<{ data: unknown; error: unknown }>({ data, error: null }));
  const client = { from, rpc } as unknown as SupabaseClient;
  return { rpc, list, selects, client, repo: new NutritionRepository(client) };
}
const body = { targets, meals: [meal()] };

describe('NutritionRepository: meals and templates', () => {
  it('answers bad meals, from the server and before sending', async () => {
    const f = fake();
    f.rpc.mockResolvedValueOnce({ data: null, error: { code: '22023', message: 'invalid_nutrition: bad meals' } });
    expect(await f.repo.save(M, 1, body)).toEqual({ ok: true, value: { ok: false, error: 'bad_meals' } });
    f.rpc.mockClear();
    expect(await f.repo.save(M, 1, { targets, meals: [meal({ name: ' x' })] })).toEqual({ ok: true, value: { ok: false, error: 'bad_meals' } });
    expect(f.rpc).not.toHaveBeenCalled();
  });
  it('lists, saves and deletes', async () => {
    const f = fake();
    f.list.push({ id: T, name: 'A', version: 1, body }, { id: 'bad' });
    expect(await f.repo.listTemplates(GYM)).toEqual({ ok: true, value: [{ id: T, name: 'A', version: 1, body }] });
    expect(await f.repo.saveTemplate(GYM, null, 0, ' A ', body)).toEqual({ ok: true, value: { ok: true, id: T, version: 1 } });
    expect(f.rpc).toHaveBeenLastCalledWith('save_nutrition_template', { p_gym: GYM, p_id: null, p_base_version: 0, p_name: 'A', p_body: body });
    expect((await f.repo.deleteTemplate(T)).ok).toBe(true);
    expect(f.rpc).toHaveBeenLastCalledWith('delete_nutrition_template', { p_id: T });
  });
  it.each(['template_changed', 'too_many_templates'] as const)('answers %s', async (message) => {
    const f = fake();
    f.rpc.mockResolvedValueOnce({ data: null, error: { code: 'P0001', message } });
    expect(await f.repo.saveTemplate(GYM, T, 1, 'A', body)).toEqual({ ok: true, value: { ok: false, error: message } });
  });
  it('turns forbidden, offline and a strange answer into failures', async () => {
    const f = fake();
    f.rpc.mockResolvedValueOnce({ data: null, error: { code: '42501', message: 'forbidden' } });
    expect(await f.repo.saveTemplate(GYM, T, 1, 'A', body)).toMatchObject({ ok: false, failure: { kind: 'forbidden' } });
    f.rpc.mockRejectedValueOnce(new TypeError('Failed to fetch'));
    expect(await f.repo.deleteTemplate(T)).toMatchObject({ ok: false, failure: { kind: 'offline' } });
    f.rpc.mockResolvedValueOnce({ data: { id: 'x' }, error: null });
    expect((await f.repo.saveTemplate(GYM, T, 1, 'A', body)).ok).toBe(false);
  });
  it('never sends a template that breaks the rules', async () => {
    const f = fake();
    for (const [name, b] of [['', body], ['x'.repeat(61), body], ['a\nb', body], ['A', { targets: {}, meals: [meal()] }], ['A', { ...body, note: 'n' }]] as const) expect((await f.repo.saveTemplate(GYM, null, 0, name, b)).ok).toBe(false);
    for (const b of [{ targets }, { targets, meals: ['x'] }]) expect(await f.repo.saveTemplate(GYM, null, 0, 'A', b)).toEqual({ ok: true, value: { ok: false, error: 'bad_meals' } });
    expect(f.rpc).not.toHaveBeenCalled();
  });
});

describe('the check-in result', () => {
  const stored = { v: 1, from: '2026-12-12', to: '2026-12-18', followed: 3, partly: 2, not_followed: 1, not_logged: 1 };
  it('reads v 1 and nothing else', () => {
    expect(toCheckinNutrition(stored)).toEqual({ from: '2026-12-12', to: '2026-12-18', followed: 3, partly: 2, notFollowed: 1, notLogged: 1 });
    for (const bad of [null, 'x', [], {}, { ...stored, v: 2 }, { ...stored, from: 'x' }, { ...stored, from: '2026-12-19' }, { ...stored, followed: -1 }, { ...stored, followed: 8 }, { ...stored, followed: 4 }, { ...stored, partly: '2' }, { ...stored, not_logged: null }]) {
      expect(toCheckinNutrition(bad), JSON.stringify(bad)).toBeNull();
    }
  });
  it('is left off a check-in when absent or bad', () => {
    const row = { id: T, person_id: M, membership_id: M, week_start: '2026-12-19', submitted_at: '2026-12-19T10:00:00Z', mood: 3 };
    expect(toCheckin({ ...row, nutrition: stored })?.nutrition?.followed).toBe(3);
    for (const nutrition of [null, undefined, 'x']) expect(toCheckin({ ...row, nutrition })).not.toHaveProperty('nutrition');
  });
  it('asks for the column only with the switch on', async () => {
    for (const on of [false, true]) {
      const f = fake();
      await new CoachingRepository(f.client, on).clientCheckins(M);
      expect(f.selects).toEqual([on ? `${CHECKIN_COLUMNS}, nutrition` : CHECKIN_COLUMNS]);
    }
  });
});

describe('the meal templates page', () => {
  const route = { name: 'meal_templates', gymId: GYM } as const;
  it('has its path, for a coaching space owner only', () => {
    expect(pathOf(route)).toBe(`/g/${GYM}/meal-templates`);
    expect(parsePath(pathOf(route))).toEqual(route);
    expect(parsePath('/g/nope/meal-templates')).toEqual({ name: 'not_found' });
    const gym = { role: 'owner' as const, permissions: ALL_PERMISSIONS, allTrainees: true, kind: 'coach' as const };
    expect(routeAllowed(route, gym)).toBe(true);
    expect(routeAllowed(route, { ...gym, role: 'captain' })).toBe(false);
    expect(routeAllowed(route, { ...gym, kind: 'gym' })).toBe(false);
  });
});
