import { BIDI, plainTextProblem } from '../core/plainText';
import { asRecord } from './coaching';

// Meals with options (migration 0070, docs/features/nutrition.md): parsing, ids, the server's rules
// (private.nutrition_meals_ok, private.nutrition_text_ok) and the sum hint. A meal or an option is kept as it came,
// so a save never loses keys this page doesn't know. Names and foods are never logged and never put in an error.

export const MEALS_MAX = 8;
export const OPTIONS_MAX = 6;
export const NAME_MAX = 60;
export const FOODS_MAX = 300;

export interface MealOption {
  readonly id: string;
  readonly name: string;
  readonly foods?: string;
  readonly protein_g?: number;
  readonly carbs_g?: number;
  readonly fat_g?: number;
  readonly [key: string]: unknown;
}

export interface Meal {
  readonly id: string;
  readonly name: string;
  /** The first one is what the client sees first. */
  readonly options: readonly MealOption[];
  readonly [key: string]: unknown;
}

const ID = /^[a-z0-9]{1,16}$/;
const MACRO_KEYS = ['protein_g', 'carbs_g', 'fat_g'] as const;
export const MACRO_MAX = { protein_g: 1000, carbs_g: 1000, fat_g: 400 } as const;

const fits = (value: unknown, max: number): value is string => typeof value === 'string' && value !== '' && Array.from(value).length <= max;
const whole = (value: unknown, max: number): boolean => typeof value === 'number' && Number.isInteger(value) && value >= 0 && value <= max;

function isOption(raw: unknown): raw is MealOption {
  const o = asRecord(raw);
  if (typeof o.id !== 'string' || !ID.test(o.id) || !fits(o.name, NAME_MAX)) return false;
  if (o.foods !== undefined && !fits(o.foods, FOODS_MAX)) return false;
  const given = MACRO_KEYS.filter((k) => o[k] !== undefined);
  return given.length === 0 || (given.length === 3 && MACRO_KEYS.every((k) => whole(o[k], MACRO_MAX[k])));
}

const distinct = (ids: readonly string[]): boolean => new Set(ids).size === ids.length;

function isMeal(raw: unknown): raw is Meal {
  const m = asRecord(raw);
  if (typeof m.id !== 'string' || !ID.test(m.id) || !fits(m.name, NAME_MAX)) return false;
  const options: unknown = m.options;
  return Array.isArray(options) && options.length >= 1 && options.length <= OPTIONS_MAX && options.every(isOption) && distinct(options.map((o) => o.id));
}

/** The stored `meals` value: the meals (none when the key is absent), or null when it can't be read. */
export function parseMeals(value: unknown): readonly Meal[] | null {
  if (value === undefined) return [];
  if (!Array.isArray(value) || value.length > MEALS_MAX || !value.every(isMeal)) return null;
  return distinct(value.map((m) => m.id)) ? value : null;
}

const ID_CHARS = 'abcdefghijklmnopqrstuvwxyz0123456789';

/** A new random id that none of `taken` has. Existing ids never change: the client's ticks point at them. */
export function newId(taken: Iterable<string>): string {
  const used = new Set(taken);
  for (;;) {
    const id = Array.from(crypto.getRandomValues(new Uint8Array(8)), (n) => ID_CHARS[n % ID_CHARS.length]).join('');
    if (!used.has(id)) return id;
  }
}

/** A name (one line) or the foods (new lines allowed), trimmed: 1..max characters of plain text. */
export function textBad(value: string, max: number, lines: boolean): boolean {
  return value !== value.trim() || plainTextProblem(value, max) !== null || (!lines && value.includes('\n'));
}

/** Whether the server would take these meals (the key itself is left out when there are none). */
export function mealsOk(meals: readonly Meal[]): boolean {
  return (
    parseMeals(meals) !== null &&
    meals.every((meal) => !textBad(meal.name, NAME_MAX, false) && meal.options.every((o) => !textBad(o.name, NAME_MAX, false) && (o.foods === undefined || !textBad(o.foods, FOODS_MAX, true))))
  );
}

/** Text as shown: direction controls, which reorder what is on screen, are dropped. */
export const shownText = (value: string): string => value.replace(BIDI, '');

export const optionKcal = (o: MealOption): number | null => (o.protein_g === undefined || o.carbs_g === undefined || o.fat_g === undefined ? null : 4 * o.protein_g + 4 * o.carbs_g + 9 * o.fat_g);

export type SumHint =
  | { readonly kind: 'unknown' }
  | { readonly kind: 'on'; readonly total: number }
  | { readonly kind: 'over' | 'under'; readonly total: number; readonly by: number };

/** The first options against the targets' calories: off means more than 10 % apart. null = nothing to say. */
export function sumHint(meals: readonly Meal[], target: number | null): SumHint | null {
  if (meals.length === 0) return null;
  let total = 0;
  for (const meal of meals) {
    const value = meal.options[0] ? optionKcal(meal.options[0]) : null;
    if (value === null) return { kind: 'unknown' };
    total += value;
  }
  if (target === null || target <= 0) return null;
  const by = total - target;
  return Math.abs(by) * 10 <= target ? { kind: 'on', total } : { kind: by > 0 ? 'over' : 'under', total, by: Math.abs(by) };
}
