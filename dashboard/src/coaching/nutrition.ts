import type { SupabaseClient } from '@supabase/supabase-js';
import { CodedError } from '../core/failure';
import { BIDI, plainTextProblem } from '../core/plainText';
import { failed, guard, ok, unwrap, type Result } from '../core/result';
import { dateOnly } from './checkins';
import { asRecord, rows, uuid } from './coaching';
import { MEALS_MAX, mealsOk, NAME_MAX, parseMeals, textBad, type Meal } from './meals';

// Nutrition targets, the coach's side (migration 0068, docs/features/nutrition.md). The rules live in the database;
// this file asks, parses (a row or field that doesn't parse is dropped, never guessed) and mirrors the server's rules
// so nothing bad is sent. The stored body is kept as it came, so a save never loses keys this page doesn't know.
// Notes and numbers are never logged and never put in an error.

export const NOTE_MAX = 500;
export const KCAL_MIN = 1200;
export const KCAL_MAX = 6000;
const PROTEIN_MAX = 1000;
const CARBS_MAX = 1000;
const FAT_MAX = 400;
const WATER_MAX_ML = 10_000;
/** What `nutrition_days.water_ml` allows. */
const DAY_WATER_MAX_ML = 20_000;

export const FOLLOWED = ['followed', 'partly', 'not_followed'] as const;
export type Followed = (typeof FOLLOWED)[number];

export type Body = Readonly<Record<string, unknown>>;

export interface Plan {
  readonly version: number;
  /** As stored: a save spreads it. */
  readonly body: Body;
}

export interface Day {
  /** 'YYYY-MM-DD', the client's calendar date. */
  readonly day: string;
  readonly followed: Followed | null;
  readonly waterMl: number | null;
  /** Meals ticked, when the day has ticks. */
  readonly meals?: { readonly done: number; readonly total: number };
}

export interface Nutrition {
  readonly plan: Plan | null;
  /** The first day the coach may see, or null when the client doesn't share. */
  readonly since: string | null;
  readonly days: readonly Day[];
}

/** The fields as typed. */
export interface Form {
  readonly protein: string;
  readonly carbs: string;
  readonly fat: string;
  readonly water: string;
  readonly note: string;
}

export type Problem = 'protein' | 'carbs' | 'fat' | 'water' | 'low' | 'high' | 'note';

export type SaveAnswer = { readonly ok: true; readonly version: number } | { readonly ok: false; readonly error: 'plan_changed' | 'bad_meals' };

export const MAX_MEAL_TEMPLATES = 50;

export interface MealTemplate {
  readonly id: string;
  readonly name: string;
  readonly version: number;
  /** null: a body this page can't read (shown, can only be deleted). */
  readonly body: Body | null;
}

export type TemplateAnswer =
  | { readonly ok: true; readonly id: string; readonly version: number }
  | { readonly ok: false; readonly error: 'template_changed' | 'too_many_templates' | 'bad_meals' };

const isWhole = (value: unknown, max: number): value is number => typeof value === 'number' && Number.isInteger(value) && value >= 0 && value <= max;

export const kcal = (protein: number, carbs: number, fat: number): number => 4 * protein + 4 * carbs + 9 * fat;
/** What the client's app shows: the nearest 10. */
export const shownKcal = (exact: number): number => Math.round(exact / 10) * 10;

const latinDigits = (raw: string): string => raw.replace(/[\u0660-\u0669\u06f0-\u06f9]/g, (d) => String(d.charCodeAt(0) & 0xf));

/** A whole number of grams, or null. No signs, letters or decimals. */
export function parseGrams(raw: string): number | null {
  const value = latinDigits(raw.trim());
  return /^\d{1,6}$/.test(value) ? Number(value) : null;
}

/** Litres as typed, in ml. null = left empty; undefined = not an amount from 0 to 10 with at most 2 decimals. */
export function parseLitres(raw: string): number | null | undefined {
  const value = latinDigits(raw.trim()).replace(/[,\u066b]/, '.');
  if (value === '') return null;
  if (!/^\d{1,2}(\.\d{1,2})?$/.test(value)) return undefined;
  const ml = Math.round(Number(value) * 1000);
  return ml <= WATER_MAX_ML ? ml : undefined;
}

function noteBad(raw: string): boolean {
  const value = raw.trim();
  return value !== '' && plainTextProblem(value, NOTE_MAX) !== null;
}

/** The server's rules (private.nutrition_problem), ahead of the call. */
export function targetsProblem(form: Form): Problem | null {
  const protein = parseGrams(form.protein);
  if (protein === null || protein > PROTEIN_MAX) return 'protein';
  const carbs = parseGrams(form.carbs);
  if (carbs === null || carbs > CARBS_MAX) return 'carbs';
  const fat = parseGrams(form.fat);
  if (fat === null || fat > FAT_MAX) return 'fat';
  if (parseLitres(form.water) === undefined) return 'water';
  const total = kcal(protein, carbs, fat);
  if (total < KCAL_MIN) return 'low';
  if (total > KCAL_MAX) return 'high';
  return noteBad(form.note) ? 'note' : null;
}

/** The fields a stored body fills. */
export function formOf(body: Body | null): Form {
  const targets = asRecord(body?.targets);
  const text = (v: unknown) => (typeof v === 'number' ? String(v) : '');
  const water = targets.water_ml;
  const note = body?.note;
  return {
    protein: text(targets.protein_g),
    carbs: text(targets.carbs_g),
    fat: text(targets.fat_g),
    water: typeof water === 'number' ? String(Math.round(water / 10) / 100) : '',
    note: typeof note === 'string' ? note.replace(BIDI, '') : '',
  };
}

/**
 * The body to save: the stored one with these targets and note. Keys this page doesn't know stay. An empty note or
 * water removes its key; water the coach did not touch keeps its exact ml. Call only when `targetsProblem` is null.
 */
export function bodyOf(stored: Body | null, form: Form, meals?: readonly Meal[]): Body {
  // `meals` absent = keep what is stored (also a value this page can't read); none = no key.
  const rest = Object.fromEntries(Object.entries(stored ?? {}).filter(([key]) => key !== 'note' && (key !== 'meals' || meals === undefined)));
  const { water_ml: storedWater, ...targets } = asRecord(stored?.targets);
  const water = storedWater !== undefined && form.water === formOf(stored).water ? storedWater : parseLitres(form.water);
  const note = form.note.trim();
  return {
    ...rest,
    targets: { ...targets, protein_g: parseGrams(form.protein), carbs_g: parseGrams(form.carbs), fat_g: parseGrams(form.fat), ...(typeof water === 'number' ? { water_ml: water } : {}) },
    ...(note === '' ? {} : { note }),
    ...(meals !== undefined && meals.length > 0 ? { meals } : {}),
  };
}

/** The stored meals: none without the key, null when they can't be read. */
export const mealsOf = (body: Body | null): readonly Meal[] | null => parseMeals(body?.meals);

/** A client's body with a template's targets and meals; the note and the keys this page doesn't know stay. */
export function withTemplate(stored: Body | null, template: Body, note: string): Body {
  const rest = Object.fromEntries(Object.entries(stored ?? {}).filter(([key]) => key !== 'note' && key !== 'meals' && key !== 'targets'));
  const trimmed = note.trim();
  return { ...rest, targets: template.targets, meals: template.meals, ...(trimmed === '' ? {} : { note: trimmed }) };
}

/** A template's body from a plan's: the four targets and the meals, never the note. */
export function templateBodyOf(body: Body): Body {
  const targets = asRecord(body.targets);
  return {
    targets: Object.fromEntries(['protein_g', 'carbs_g', 'fat_g', 'water_ml'].flatMap((key) => (targets[key] === undefined ? [] : [[key, targets[key]]]))),
    ...(body.meals === undefined ? {} : { meals: body.meals }),
  };
}

export const templateNameBad = (raw: string): boolean => textBad(raw.trim(), NAME_MAX, false);

export function toTemplate(raw: unknown): MealTemplate | null {
  const row = asRecord(raw);
  const { id, version } = row;
  if (typeof id !== 'string' || !uuid(id) || typeof version !== 'number' || !Number.isInteger(version) || version < 1) return null;
  if (typeof row.name !== 'string') return null;
  const name = Array.from(row.name.replace(BIDI, '')).slice(0, NAME_MAX).join('');
  if (name.trim() === '') return null;
  const plan = toPlan({ version, body: row.body });
  const meals = plan ? mealsOf(plan.body) : null;
  return { id, name, version, body: plan && meals && meals.length > 0 && meals.length <= MEALS_MAX ? plan.body : null };
}

export function toPlan(raw: unknown): Plan | null {
  const row = asRecord(raw);
  const version = row.version;
  if (typeof version !== 'number' || !Number.isInteger(version) || version < 1) return null;
  const body = asRecord(row.body);
  const targets = asRecord(body.targets);
  if (!isWhole(targets.protein_g, PROTEIN_MAX) || !isWhole(targets.carbs_g, CARBS_MAX) || !isWhole(targets.fat_g, FAT_MAX)) return null;
  if (targets.water_ml !== undefined && !isWhole(targets.water_ml, WATER_MAX_ML)) return null;
  if (body.note !== undefined && (typeof body.note !== 'string' || Array.from(body.note).length > NOTE_MAX)) return null;
  return { version, body };
}

export function toDay(raw: unknown): Day | null {
  const row = asRecord(raw);
  const day = dateOnly(row.day);
  const followed = row.followed ?? null;
  const water = row.water_ml ?? null;
  if (!day) return null;
  if (followed !== null && !(FOLLOWED as readonly unknown[]).includes(followed)) return null;
  if (water !== null && !isWhole(water, DAY_WATER_MAX_ML)) return null;
  const meals = ticksOf(row.meals, row.meals_total);
  return { day, followed: followed as Followed | null, waterMl: water, ...(meals ? { meals } : {}) };
}

/** `meals` is {meal id: option id}; anything that doesn't add up, or no tick at all, is no ticks. */
function ticksOf(meals: unknown, total: unknown): Day['meals'] | null {
  if (typeof meals !== 'object' || meals === null || Array.isArray(meals) || !isWhole(total, MEALS_MAX)) return null;
  const done = Object.keys(meals).length;
  return done >= 1 && done <= total ? { done, total } : null;
}

const addDays = (day: string, n: number): string => new Date(Date.parse(`${day}T00:00:00Z`) + n * 86_400_000).toISOString().slice(0, 10);

/** The latest Saturday up to `today`: weeks start on Saturday. */
export const weekStartOf = (today: string): string => addDays(today, -((new Date(`${today}T00:00:00Z`).getUTCDay() + 1) % 7));

/** This week's days the coach may see: from Saturday (or `since`, when later) up to today. */
export function weekDays(today: string, since: string): string[] {
  const start = weekStartOf(today);
  const out: string[] = [];
  for (let day = since > start ? since : start; day <= today; day = addDays(day, 1)) out.push(day);
  return out;
}

export class NutritionRepository {
  constructor(private readonly supabase: SupabaseClient) {}

  /** The plan, the share and the shared days from `fromDay` on (plain reads under RLS). */
  async load(membershipId: string, fromDay: string): Promise<Result<Nutrition>> {
    if (!uuid(membershipId)) return failed({ kind: 'not_found' });
    if (!dateOnly(fromDay)) return failed({ kind: 'invalid' });
    return guard(async () => {
      const [plans, shares, days] = await Promise.all([
        this.supabase.from('nutrition_plans').select('membership_id, body, version').eq('membership_id', membershipId),
        this.supabase.from('nutrition_shares').select('membership_id, since').eq('membership_id', membershipId),
        this.supabase.from('nutrition_days').select('day, followed, water_ml, meals, meals_total').eq('membership_id', membershipId).gte('day', fromDay),
      ]);
      const stored = rows(unwrap(plans))[0];
      const plan = stored === undefined ? null : toPlan(stored);
      // A stored plan we can't read is an error, not "no plan": saving over it would be a guess.
      if (stored !== undefined && !plan) throw new CodedError('XX000', 'bad_coaching_response');
      const since = dateOnly(asRecord(rows(unwrap(shares))[0]).since);
      const byDay = new Map<string, Day>();
      for (const row of rows(unwrap(days))) {
        const day = toDay(row);
        if (day) byDay.set(day.day, day);
      }
      return { plan, since, days: [...byDay.values()] };
    });
  }

  /** Saves the plan over `baseVersion` (0 = no plan yet). `plan_changed` and bad meals are answers, not failures. */
  async save(membershipId: string, baseVersion: number, body: Body): Promise<Result<SaveAnswer>> {
    if (!uuid(membershipId) || !Number.isInteger(baseVersion) || baseVersion < 0 || targetsProblem(formOf(body)) !== null) return failed({ kind: 'invalid' });
    // Meals this page can't read go back as they came: the server judges them.
    const meals = mealsOf(body);
    if (meals !== null && meals.length > 0 && !mealsOk(meals)) return ok({ ok: false, error: 'bad_meals' });
    return guard(async (): Promise<SaveAnswer> => {
      const response = await this.supabase.rpc('save_nutrition_plan', { p_membership: membershipId, p_base_version: baseVersion, p_body: body });
      const error = asRecord(response.error);
      if (error.code === 'P0001' && error.message === 'plan_changed') return { ok: false, error: 'plan_changed' };
      if (isBadMeals(error)) return { ok: false, error: 'bad_meals' };
      const version = asRecord(unwrap<unknown>(response)).version;
      if (typeof version !== 'number' || !Number.isInteger(version) || version < 1) throw new CodedError('XX000', 'bad_coaching_response');
      return { ok: true, version };
    });
  }

  /** The space's meal templates, oldest first. */
  async listTemplates(gymId: string): Promise<Result<readonly MealTemplate[]>> {
    if (!uuid(gymId)) return failed({ kind: 'not_found' });
    return guard(async () => {
      const data: unknown = unwrap(await this.supabase.from('nutrition_templates').select('id, name, body, version').eq('gym_id', gymId).order('created_at').limit(MAX_MEAL_TEMPLATES));
      return rows(data).flatMap((row) => {
        const template = toTemplate(row);
        return template ? [template] : [];
      });
    });
  }

  /** `id` null = a new template (base version 0). */
  async saveTemplate(gymId: string, id: string | null, baseVersion: number, name: string, body: Body): Promise<Result<TemplateAnswer>> {
    const meals = mealsOf(body);
    if (!uuid(gymId) || (id !== null && !uuid(id)) || !Number.isInteger(baseVersion) || baseVersion < 0) return failed({ kind: 'invalid' });
    if (templateNameBad(name) || targetsProblem(formOf(body)) !== null || body.note !== undefined) return failed({ kind: 'invalid' });
    if (!meals || meals.length === 0 || !mealsOk(meals)) return ok({ ok: false, error: 'bad_meals' });
    return guard(async (): Promise<TemplateAnswer> => {
      const response = await this.supabase.rpc('save_nutrition_template', { p_gym: gymId, p_id: id, p_base_version: baseVersion, p_name: name.trim(), p_body: body });
      const error = asRecord(response.error);
      if (error.code === 'P0001' && (error.message === 'template_changed' || error.message === 'too_many_templates')) return { ok: false, error: error.message };
      if (isBadMeals(error)) return { ok: false, error: 'bad_meals' };
      const answer = asRecord(unwrap<unknown>(response));
      if (typeof answer.id !== 'string' || !uuid(answer.id) || typeof answer.version !== 'number' || !Number.isInteger(answer.version) || answer.version < 1) throw new CodedError('XX000', 'bad_coaching_response');
      return { ok: true, id: answer.id, version: answer.version };
    });
  }

  async deleteTemplate(id: string): Promise<Result<void>> {
    if (!uuid(id)) return failed({ kind: 'invalid' });
    return guard(async () => {
      unwrap<unknown>(await this.supabase.rpc('delete_nutrition_template', { p_id: id }));
    });
  }
}

const isBadMeals = (error: Readonly<Record<string, unknown>>): boolean => error.code === '22023' && error.message === 'invalid_nutrition: bad meals';
