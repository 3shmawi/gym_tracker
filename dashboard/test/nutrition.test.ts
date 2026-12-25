import type { SupabaseClient } from '@supabase/supabase-js';
import { describe, expect, it, vi } from 'vitest';
import { parsePath, pathOf } from '../src/app/router';
import { NutritionRepository, bodyOf, formOf, kcal, parseGrams, parseLitres, shownKcal, targetsProblem, toDay, toPlan, weekDays, weekStartOf, type Form } from '../src/coaching/nutrition';

const GYM = 'b0000000-0000-4000-8000-000000000001';
const M = '0b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c11';
const form = (over: Partial<Form> = {}): Form => ({ protein: '150', carbs: '200', fat: '60', water: '', note: '', ...over });
const macros = (p: number, c: number, f: number) => form({ protein: String(p), carbs: String(c), fat: String(f) });
const stored = { targets: { protein_g: 150, carbs_g: 200, fat_g: 60, water_ml: 2500 }, note: 'hi' };

describe('nutrition routes', () => {
  it('reads and writes the Nutrition tab path', () => {
    const route = { name: 'member', gymId: GYM, memberId: M, tab: 'nutrition' } as const;
    expect(pathOf(route)).toBe(`/g/${GYM}/members/${M}/nutrition`);
    expect(parsePath(pathOf(route))).toEqual(route);
    expect(parsePath(`/g/${GYM}/members/nope/nutrition`)).toEqual({ name: 'not_found' });
    expect(parsePath(`/g/${GYM}/members/${M}/nutrition/x`)).toEqual({ name: 'not_found' });
  });
});

describe('numbers', () => {
  it('counts kcal and rounds what the client sees to 10', () => {
    expect(kcal(150, 200, 61)).toBe(1949);
    expect(shownKcal(2101)).toBe(2100);
    expect(shownKcal(2105)).toBe(2110);
  });
  it('reads grams in Latin, Arabic-Indic and Persian digits', () => {
    expect(parseGrams(' 150 ')).toBe(150);
    expect(parseGrams('١٥٠')).toBe(150);
    expect(parseGrams('۱۵۰')).toBe(150);
    expect(parseGrams('0')).toBe(0);
    for (const bad of ['', ' ', '-5', '+5', '1.5', '1,5', '12g', '1e3', 'abc', '<b>', "1; drop table x", '9'.repeat(40)]) expect(parseGrams(bad), bad).toBeNull();
  });
  it('reads litres as ml', () => {
    expect(parseLitres('')).toBeNull();
    expect(parseLitres('2.5')).toBe(2500);
    expect(parseLitres('2,25')).toBe(2250);
    expect(parseLitres('٢٫٥')).toBe(2500);
    expect(parseLitres('0')).toBe(0);
    expect(parseLitres('10')).toBe(10000);
    for (const bad of ['10.01', '11', '-1', '2.555', '1.', '.5', 'two', '1e1', '2 L']) expect(parseLitres(bad), bad).toBeUndefined();
  });
});

describe('targetsProblem', () => {
  it('holds the calorie floor and ceiling on the exact sum', () => {
    expect(kcal(293, 0, 3)).toBe(1199);
    expect(targetsProblem(macros(293, 0, 3))).toBe('low');
    expect(targetsProblem(macros(300, 0, 0))).toBeNull();
    expect(targetsProblem(macros(1000, 500, 0))).toBeNull();
    expect(kcal(1000, 501, 0)).toBe(6004);
    expect(targetsProblem(macros(1000, 501, 0))).toBe('high');
  });
  it('names the field that is wrong', () => {
    expect(targetsProblem(form({ protein: '' }))).toBe('protein');
    expect(targetsProblem(form({ protein: '1001' }))).toBe('protein');
    expect(targetsProblem(form({ carbs: '1001' }))).toBe('carbs');
    expect(targetsProblem(form({ fat: '401' }))).toBe('fat');
    expect(targetsProblem(form({ water: '11' }))).toBe('water');
  });
  it('checks the note: 500 code points, no control, separator or direction characters', () => {
    expect(targetsProblem(form({ note: '💪'.repeat(500) }))).toBeNull();
    expect(targetsProblem(form({ note: 'line\nanother' }))).toBeNull();
    expect(targetsProblem(form({ note: '  \n ' }))).toBeNull();
    for (const bad of ['x'.repeat(501), 'a\tb', 'a\u0000b', 'a\u2028b', 'a\u2029b', 'a\u202eb', 'a\u2066b']) expect(targetsProblem(form({ note: bad })), JSON.stringify(bad)).toBe('note');
  });
});

describe('the body', () => {
  it('keeps keys it does not know', () => {
    const body = bodyOf({ ...stored, meals: [{ id: 'a' }], targets: { ...stored.targets, fibre_g: 30 } }, form({ water: '2.5', note: 'new' }));
    expect(body).toEqual({ meals: [{ id: 'a' }], targets: { fibre_g: 30, protein_g: 150, carbs_g: 200, fat_g: 60, water_ml: 2500 }, note: 'new' });
  });
  it('removes an empty note and water, and trims the note', () => {
    expect(bodyOf(stored, form({ water: '', note: '  ' }))).toEqual({ targets: { protein_g: 150, carbs_g: 200, fat_g: 60 } });
    expect(bodyOf(null, form({ note: ' a ' }))).toEqual({ targets: { protein_g: 150, carbs_g: 200, fat_g: 60 }, note: 'a' });
  });
  it('keeps untouched water exactly, even with more decimals than the field shows', () => {
    const odd = { targets: { ...stored.targets, water_ml: 2333 } };
    expect(formOf(odd).water).toBe('2.33');
    expect(bodyOf(odd, formOf(odd)).targets).toMatchObject({ water_ml: 2333 });
  });
});

describe('parsers', () => {
  it('drops hostile plans', () => {
    expect(toPlan({ version: 1, body: stored })).toEqual({ version: 1, body: stored });
    const t = stored.targets;
    for (const bad of [null, [], 'x', { version: 0, body: stored }, { version: '1', body: stored }, { version: 1, body: null }, { version: 1, body: { targets: { ...t, protein_g: '150' } } }, { version: 1, body: { targets: { ...t, fat_g: 401 } } }, { version: 1, body: { targets: { ...t, water_ml: -1 } } }, { version: 1, body: { targets: t, note: 5 } }, { version: 1, body: { targets: t, note: 'x'.repeat(501) } }]) {
      expect(toPlan(bad), JSON.stringify(bad)).toBeNull();
    }
  });
  it('drops hostile days', () => {
    expect(toDay({ day: '2026-12-19', followed: 'partly', water_ml: null })).toEqual({ day: '2026-12-19', followed: 'partly', waterMl: null });
    for (const bad of [null, {}, { day: '2026-02-30' }, { day: '2026-12-19', followed: 'yes' }, { day: '2026-12-19', water_ml: 20001 }, { day: '2026-12-19', water_ml: 1.5 }, { day: '2026-12-19', water_ml: '1' }]) expect(toDay(bad), JSON.stringify(bad)).toBeNull();
  });
});

describe('the week', () => {
  it('starts on Saturday, or later when sharing started later', () => {
    // 2026-12-19 is a Saturday.
    expect(weekStartOf('2026-12-19')).toBe('2026-12-19');
    expect(weekStartOf('2026-12-25')).toBe('2026-12-19');
    expect(weekDays('2026-12-21', '2026-01-01')).toEqual(['2026-12-19', '2026-12-20', '2026-12-21']);
    expect(weekDays('2026-12-21', '2026-12-20')).toEqual(['2026-12-20', '2026-12-21']);
    expect(weekDays('2026-12-21', '2026-12-22')).toEqual([]);
  });
});

function fake(tables: Record<string, unknown[]> = {}) {
  const filters: [string, string, string, unknown][] = [];
  const from = vi.fn((table: string) => {
    const q = {
      select: () => q,
      eq: (column: string, value: unknown) => { filters.push([table, 'eq', column, value]); return q; },
      gte: (column: string, value: unknown) => { filters.push([table, 'gte', column, value]); return q; },
      then: (done: (r: { data: unknown; error: unknown }) => unknown) => Promise.resolve({ data: tables[table] ?? [], error: null }).then(done),
    };
    return q;
  });
  const rpc = vi.fn(() => Promise.resolve<{ data: unknown; error: unknown }>({ data: { version: 3, updated_at: null }, error: null }));
  return { from, rpc, filters, repo: new NutritionRepository({ from, rpc } as unknown as SupabaseClient) };
}

describe('NutritionRepository', () => {
  it('reads the plan, the share and the days from a date', async () => {
    const f = fake({ nutrition_plans: [{ version: 2, body: stored }], nutrition_shares: [{ since: '2026-12-20' }], nutrition_days: [{ day: '2026-12-20', followed: 'followed', water_ml: 500 }, { day: 'bad' }] });
    const result = await f.repo.load(M, '2026-12-19');
    expect(result).toEqual({ ok: true, value: { plan: { version: 2, body: stored }, since: '2026-12-20', days: [{ day: '2026-12-20', followed: 'followed', waterMl: 500 }] } });
    expect(f.filters).toContainEqual(['nutrition_days', 'eq', 'membership_id', M]);
    expect(f.filters).toContainEqual(['nutrition_days', 'gte', 'day', '2026-12-19']);
  });
  it('has no plan and no share for a new client, and fails on a plan it cannot read', async () => {
    expect(await fake().repo.load(M, '2026-12-19')).toEqual({ ok: true, value: { plan: null, since: null, days: [] } });
    expect((await fake({ nutrition_plans: [{ version: 1, body: {} }] }).repo.load(M, '2026-12-19')).ok).toBe(false);
    expect((await fake().repo.load('x', '2026-12-19')).ok).toBe(false);
  });
  it('saves over the base version', async () => {
    const f = fake();
    expect(await f.repo.save(M, 2, stored)).toEqual({ ok: true, value: { ok: true, version: 3 } });
    expect(f.rpc).toHaveBeenCalledWith('save_nutrition_plan', { p_membership: M, p_base_version: 2, p_body: stored });
  });
  it('answers plan_changed apart from other failures', async () => {
    const f = fake();
    f.rpc.mockResolvedValueOnce({ data: null, error: { code: 'P0001', message: 'plan_changed' } });
    expect(await f.repo.save(M, 1, stored)).toEqual({ ok: true, value: { ok: false, error: 'plan_changed' } });
    f.rpc.mockResolvedValueOnce({ data: null, error: { code: '42501', message: 'forbidden' } });
    expect(await f.repo.save(M, 1, stored)).toMatchObject({ ok: false, failure: { kind: 'forbidden' } });
  });
  it('never sends targets that break the rules', async () => {
    const f = fake();
    for (const body of [{ targets: { protein_g: 1, carbs_g: 1, fat_g: 1 } }, { targets: {} }, { targets: stored.targets, note: 'x'.repeat(501) }]) {
      expect((await f.repo.save(M, 0, body)).ok, JSON.stringify(body)).toBe(false);
    }
    expect((await f.repo.save(M, -1, stored)).ok).toBe(false);
    expect((await f.repo.save('x', 0, stored)).ok).toBe(false);
    expect(f.rpc).not.toHaveBeenCalled();
  });
});
