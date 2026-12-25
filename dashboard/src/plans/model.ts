// A member's plan, as the app stores it (lib/features/workout/domain/entities/
// workout_plan.dart) and the server checks it (private.plan_problem, migrations
// 0007 + 0016 + 0024 + 0066 + 0067). The dashboard must only ever send a body the app accepts.

import { westernDigits } from '../coaching/money';
import { plainTextProblem } from '../core/plainText';

/** `seconds`: a hold such as a plank (migration 0025); set by the member in the app. */
/** `cardio`: time and distance (migration 0067, docs/designs/cardio_logging.md). */
export type Unit = 'kg' | 'plate' | 'reps' | 'seconds' | 'cardio';
/** The units a strength exercise, and so a gym's own exercise, can have. */
export type StrengthUnit = Exclude<Unit, 'cardio'>;

export interface PlanName {
  readonly ar: string;
  readonly en: string;
}

export interface PlanExercise {
  readonly id: string;
  readonly name: PlanName;
  readonly sets: number;
  readonly reps: number;
  /** Seconds after a set (or a superset round). */
  readonly rest: number;
  /** Weight step, kg. */
  readonly step: number;
  /** Done together with the next exercise (the last one of a day never is). */
  readonly superset: boolean;
  readonly unit: Unit;
  /** The coach's note for this client (docs/designs/coach_exercise_notes.md). */
  readonly coachNote?: string;
  /** The coach's target weight, in `unit` (kg or plate only). */
  readonly targetWeight?: number;
  /** The reps the coach wants left in reserve after each set (not for seconds or cardio). */
  readonly targetRir?: number;
  /**
   * Top of a rep range (`reps` is then its bottom); absent = a fixed target.
   * Set by the member in the app (docs/designs/rep_ranges.md); the dashboard
   * only reads and keeps it.
   */
  readonly top?: number;
  /** Cardio only: the target time, seconds. A cardio exercise has this, `meters` or both. */
  readonly secs?: number;
  /** Cardio only: the target distance, metres. */
  readonly meters?: number;
  /** Cardio only: distances are written in metres; absent = km. */
  readonly inMeters?: true;
}

export interface PlanDay {
  readonly id: string;
  readonly name: PlanName;
  readonly exercises: readonly PlanExercise[];
}

export interface Plan {
  readonly days: readonly PlanDay[];
}

/** PlanLimits in the app; the same numbers as private.plan_problem. */
export const LIMITS = {
  minDays: 1,
  maxDays: 14,
  maxExercisesPerDay: 30,
  maxNameLength: 40,
  minSets: 1,
  maxSets: 10,
  minReps: 1,
  maxReps: 100,
  minRest: 0,
  maxRest: 600,
  restStep: 15,
  weightSteps: [0.5, 1, 1.25, 2, 2.5, 5] as readonly number[],
  maxWeightStep: 50,
  maxCoachNote: 200,
  maxTargetWeight: 1000,
  maxTargetRir: 5,
  maxCardioSecs: 36_000,
  maxCardioMeters: 300_000,
  newSets: 3,
  newReps: 12,
  newRest: 90,
  newWeightStep: 2.5,
  /** octet_length(body::text) in the plans table and plan_problem. */
  maxBodyBytes: 65_536,
} as const;

/** Day and exercise ids the server accepts (plan_problem's c_id_re). */
export const PLAN_ID = /^[A-Za-z0-9_-]{1,64}$/;

// ------------------------------------------------------------------ names ----

// PlanNames in the app: control characters and the bidi marks that can flip a
// name become a space, then runs of spaces collapse. The server refuses the
// same characters (plan_name_ok), so a cleaned name always passes.
const INVISIBLE_CLASS = '[\\u0000-\\u001F\\u007F-\\u009F\\u200E\\u200F\\u202A-\\u202E\\u2066-\\u2069]';
const INVISIBLE = new RegExp(INVISIBLE_CLASS, 'g');

export function cleanPlanName(raw: unknown): string {
  if (typeof raw !== 'string') return '';
  return raw.replace(INVISIBLE, ' ').replace(/\s+/g, ' ').trim();
}

/** Characters as a person sees them (an emoji counts once, like Dart's runes). */
export const nameLength = (name: string): number => Array.from(name).length;

export type NameProblem = 'empty' | 'too_long';

export function nameProblem(raw: string, required = true): NameProblem | null {
  const name = cleanPlanName(raw);
  if (name === '') return required ? 'empty' : null;
  if (nameLength(name) > LIMITS.maxNameLength) return 'too_long';
  return null;
}

/** Both fields as a name, or null. One empty language takes the other's text. */
export function nameFrom(ar: string, en: string): PlanName | null {
  const a = cleanPlanName(ar);
  const e = cleanPlanName(en);
  if (a === '' && e === '') return null;
  if (nameProblem(a, false) !== null || nameProblem(e, false) !== null) return null;
  return { ar: a === '' ? e : a, en: e === '' ? a : e };
}

export function isValidName(name: PlanName): boolean {
  return (
    name.ar !== '' &&
    name.en !== '' &&
    cleanPlanName(name.ar) === name.ar &&
    cleanPlanName(name.en) === name.en &&
    nameLength(name.ar) <= LIMITS.maxNameLength &&
    nameLength(name.en) <= LIMITS.maxNameLength
  );
}

// --------------------------------------------------------- coach fields ----

// The same rules as private.plan_problem. `\s` includes U+00A0 and U+FEFF.
export function coachNoteOk(text: string): boolean {
  return plainTextProblem(text, LIMITS.maxCoachNote) === null && !/^\s|\s$/.test(text);
}

export function targetWeightOk(value: number, unit: Unit): boolean {
  if (!Number.isFinite(value) || value <= 0 || value > LIMITS.maxTargetWeight) return false;
  if (unit === 'plate') return Number.isInteger(value);
  // At most 2 decimals. Not `value * 100`: 0.07 * 100 is 7.000000000000001.
  return unit === 'kg' && Number(value.toFixed(2)) === value;
}

export function targetRirOk(value: number, unit: Unit): boolean {
  return Number.isInteger(value) && value >= 0 && value <= LIMITS.maxTargetRir && unit !== 'seconds' && unit !== 'cardio';
}

/** A typed note as it is stored: only line endings and the edges change. */
export const cleanCoachNote = (raw: string): string => raw.replace(/\r\n?/g, '\n').trim();

/** A typed target weight, or null. No thousands separator: "1,000" must never read as 1. */
export function parseTargetWeight(text: string, unit: Unit): number | null {
  const plain = westernDigits(text.trim());
  if (!/^\d{1,4}([.,\u066B]\d{1,2})?$/.test(plain)) return null;
  const value = Number(plain.replace(/[,\u066B]/, '.'));
  return targetWeightOk(value, unit) ? value : null;
}

/** The plan without the coach's notes and targets (weight, reps left): they belong to one client. */
export function withoutCoachFields(plan: Plan): Plan {
  return {
    days: plan.days.map((d) => ({
      ...d,
      exercises: d.exercises.map((e) => Object.fromEntries(Object.entries(e).filter(([k]) => k !== 'coachNote' && k !== 'targetWeight' && k !== 'targetRir')) as unknown as PlanExercise),
    })),
  };
}

// --------------------------------------------------------------- cardio ----

export interface CardioTarget {
  readonly secs?: number;
  readonly meters?: number;
  readonly inMeters?: true;
}

const within = (v: unknown, max: number): boolean => v === undefined || (typeof v === 'number' && Number.isInteger(v) && v >= 1 && v <= max);

/** A time, a distance or both, each within the server's limits. */
export function cardioTargetOk(c: CardioTarget): boolean {
  return (
    (c.secs !== undefined || c.meters !== undefined) &&
    within(c.secs, LIMITS.maxCardioSecs) &&
    within(c.meters, LIMITS.maxCardioMeters) &&
    (c.inMeters === undefined || (c.inMeters as unknown) === true)
  );
}

// ------------------------------------------------------------ JSON body ----

const isObject = (v: unknown): v is Record<string, unknown> => typeof v === 'object' && v !== null && !Array.isArray(v);
const isInt = (v: unknown): v is number => typeof v === 'number' && Number.isInteger(v);
const sameKeys = (o: Record<string, unknown>, keys: readonly string[]) => {
  const got = Object.keys(o).sort();
  return got.length === keys.length && [...keys].sort().every((k, i) => got[i] === k);
};

function readName(v: unknown): PlanName | null {
  if (!isObject(v) || !sameKeys(v, ['ar', 'en']) || typeof v.ar !== 'string' || typeof v.en !== 'string') return null;
  return { ar: v.ar, en: v.en };
}

/**
 * Reads a stored plan body. Strict: anything plan_problem would refuse gives
 * null, so the dashboard never edits (and re-sends) a plan it misread.
 */
export function parsePlan(body: unknown): Plan | null {
  if (!isObject(body) || !sameKeys(body, ['days']) || !Array.isArray(body.days)) return null;
  const days: PlanDay[] = [];
  for (const d of body.days as unknown[]) {
    if (!isObject(d) || !sameKeys(d, ['exercises', 'id', 'name']) || typeof d.id !== 'string' || !Array.isArray(d.exercises)) return null;
    const name = readName(d.name);
    if (!name) return null;
    const exercises: PlanExercise[] = [];
    for (const e of d.exercises as unknown[]) {
      if (!isObject(e)) return null;
      const keys = Object.keys(e).filter((k) => k !== 'unit' && k !== 'top' && k !== 'coach_note' && k !== 'target_weight' && k !== 'target_rir' && k !== 'secs' && k !== 'meters' && k !== 'dist');
      if (!sameKeys(Object.fromEntries(keys.map((k) => [k, 1])), ['id', 'name', 'reps', 'rest', 'sets', 'step', 'superset'])) return null;
      const exName = readName(e.name);
      if (!exName || typeof e.id !== 'string' || !isInt(e.sets) || !isInt(e.reps) || !isInt(e.rest)) return null;
      if (typeof e.step !== 'number' || !Number.isFinite(e.step) || typeof e.superset !== 'boolean') return null;
      if ('unit' in e && e.unit !== 'kg' && e.unit !== 'plate' && e.unit !== 'reps' && e.unit !== 'seconds' && e.unit !== 'cardio') return null;
      const unit: Unit = e.unit === 'plate' || e.unit === 'reps' || e.unit === 'seconds' || e.unit === 'cardio' ? e.unit : 'kg';
      // A malformed hint is dropped: it must never make a plan unreadable.
      const coachNote = typeof e.coach_note === 'string' && coachNoteOk(e.coach_note) ? { coachNote: e.coach_note } : {};
      const targetWeight = typeof e.target_weight === 'number' && targetWeightOk(e.target_weight, unit) ? { targetWeight: e.target_weight } : {};
      const targetRir = typeof e.target_rir === 'number' && targetRirOk(e.target_rir, unit) ? { targetRir: e.target_rir } : {};
      if ('top' in e && !isInt(e.top)) return null;
      const top = isInt(e.top) ? { top: e.top } : {};
      // A cardio target is not a hint: a bad one makes the plan unreadable.
      if (('secs' in e && !isInt(e.secs)) || ('meters' in e && !isInt(e.meters)) || ('dist' in e && e.dist !== 'm')) return null;
      const cardio = {
        ...(isInt(e.secs) ? { secs: e.secs } : {}),
        ...(isInt(e.meters) ? { meters: e.meters } : {}),
        ...(e.dist === 'm' ? { inMeters: true as const } : {}),
      };
      exercises.push({ id: e.id, name: exName, sets: e.sets, reps: e.reps, rest: e.rest, step: e.step, superset: e.superset, unit, ...coachNote, ...targetWeight, ...targetRir, ...top, ...cardio });
    }
    days.push({ id: d.id, name, exercises });
  }
  const plan = { days };
  return planProblem(plan) === null ? plan : null;
}

/** The JSON body exactly as the app writes it (`unit` only when not kg, the optional keys only when set). */
export function toBody(plan: Plan): { days: unknown[] } {
  return {
    days: plan.days.map((d) => ({
      id: d.id,
      name: { ar: d.name.ar, en: d.name.en },
      exercises: d.exercises.map((e) => ({
        id: e.id,
        name: { ar: e.name.ar, en: e.name.en },
        sets: e.sets,
        reps: e.reps,
        rest: e.rest,
        step: e.step,
        superset: e.superset,
        ...(e.unit === 'kg' ? {} : { unit: e.unit }),
        ...(e.coachNote === undefined ? {} : { coach_note: e.coachNote }),
        ...(e.targetWeight === undefined ? {} : { target_weight: e.targetWeight }),
        ...(e.targetRir === undefined ? {} : { target_rir: e.targetRir }),
        ...(e.top === undefined ? {} : { top: e.top }),
        ...(e.secs === undefined ? {} : { secs: e.secs }),
        ...(e.meters === undefined ? {} : { meters: e.meters }),
        ...(e.inMeters ? { dist: 'm' } : {}),
      })),
    })),
  };
}

/**
 * The size the server checks: octet_length(body::text). Postgres prints jsonb
 * with a space after every ":" and ",", so this counts those too (a plain
 * JSON.stringify would undercount by about a quarter and let a too-large plan
 * reach the server).
 */
export function bodyBytes(plan: Plan): number {
  return new TextEncoder().encode(jsonbText(toBody(plan))).length;
}

function jsonbText(v: unknown): string {
  if (Array.isArray(v)) return `[${v.map(jsonbText).join(', ')}]`;
  if (typeof v === 'object' && v !== null) return `{${Object.entries(v).map(([k, x]) => `${JSON.stringify(k)}: ${jsonbText(x)}`).join(', ')}}`;
  return JSON.stringify(v);
}

/**
 * What is wrong with a plan, in private.plan_problem's own words (so a
 * refusal reads the same on both sides), or null when the server will take it.
 */
export function planProblem(plan: Plan): string | null {
  if (plan.days.length < LIMITS.minDays || plan.days.length > LIMITS.maxDays) return 'bad day count';
  const dayIds = new Set<string>();
  for (const day of plan.days) {
    if (!PLAN_ID.test(day.id) || dayIds.has(day.id)) return 'bad day id';
    dayIds.add(day.id);
    if (!isValidName(day.name)) return 'bad day name';
    if (day.exercises.length > LIMITS.maxExercisesPerDay) return 'too many exercises';
    const exIds = new Set<string>();
    for (const e of day.exercises) {
      if (!PLAN_ID.test(e.id) || exIds.has(e.id)) return 'bad exercise id';
      exIds.add(e.id);
      if (e.coachNote !== undefined && !coachNoteOk(e.coachNote)) return 'bad coach note';
      if (e.targetWeight !== undefined && !targetWeightOk(e.targetWeight, e.unit)) return 'target weight out of range';
      if (e.targetRir !== undefined && !targetRirOk(e.targetRir, e.unit)) return 'target rir out of range';
      if (!isValidName(e.name)) return 'bad exercise name';
      if (!isInt(e.sets) || e.sets < LIMITS.minSets || e.sets > LIMITS.maxSets) return 'sets out of range';
      if (!isInt(e.reps) || e.reps < LIMITS.minReps || e.reps > LIMITS.maxReps) return 'reps out of range';
      if (e.unit === 'cardio') {
        if (e.top !== undefined || e.reps !== 1 || !cardioTargetOk(e)) return 'bad cardio target';
      } else if (e.secs !== undefined || e.meters !== undefined || e.inMeters !== undefined) {
        return 'bad cardio target';
      }
      if (e.top !== undefined && (!isInt(e.top) || e.top < e.reps || e.top > LIMITS.maxReps)) return 'top out of range';
      if (!isInt(e.rest) || e.rest < LIMITS.minRest || e.rest > LIMITS.maxRest) return 'rest out of range';
      if (!Number.isFinite(e.step) || e.step <= 0 || e.step > LIMITS.maxWeightStep) return 'step out of range';
    }
  }
  if (bodyBytes(plan) > LIMITS.maxBodyBytes) return 'too large';
  return null;
}

/** Every id the plan uses (days and exercises). */
export function planIds(plan: Plan): Set<string> {
  const ids = new Set<string>();
  for (const d of plan.days) {
    ids.add(d.id);
    for (const e of d.exercises) ids.add(e.id);
  }
  return ids;
}

/**
 * A new id that is not in `taken`: the prefix, then the time in microseconds
 * in base 36, like the app's newPlanId ("ex-m3k9w2a1b"). Time only grows, so a
 * deleted id is never handed out again and a new exercise never inherits old
 * history. `taken` holds every id in the plan and every id issued this session.
 */
export function newPlanId(prefix: 'day' | 'ex', taken: ReadonlySet<string>, nowMs: number): string {
  const base = `${prefix}-${(Math.floor(nowMs) * 1000).toString(36)}`;
  let id = base;
  for (let n = 2; taken.has(id); n++) id = `${base}-${n}`;
  return id;
}
