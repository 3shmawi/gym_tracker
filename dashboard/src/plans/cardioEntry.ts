import { westernDigits } from '../coaching/money';
import { LIMITS, type CardioTarget } from './model';

// Typed cardio values, as the app reads them (lib/features/workout/domain/
// usecases/cardio_entry.dart, docs/designs/cardio_logging.md "Typing"): Western
// and Arabic digits, pure, and nothing here throws. On the web the time is one
// field, "m:ss", "mmm:ss" or "h:mm:ss"; a bare number is minutes.

export type CardioProblem = 'empty' | 'notANumber' | 'tooPrecise' | 'outOfRange';

export type CardioNumber = { readonly value: number; readonly problem: null } | { readonly value: null; readonly problem: CardioProblem };

/** Longer text than any real value is refused unread. */
const MAX_LENGTH = 12;
const WHOLE = /^[0-9]+$/;
const DECIMAL = /^[0-9]+(\.[0-9]*)?$/;

const fail = (problem: CardioProblem): CardioNumber => ({ value: null, problem });
const within = (value: number, max: number): CardioNumber => (value >= 1 && value <= max ? { value, problem: null } : fail('outOfRange'));

/** Arabic digits become 0-9, and `,` or `٫` the decimal mark (the app's latinNumber). */
const latinNumber = (raw: string): string => westernDigits(raw.trim()).replace(/[,\u066B]/g, '.');

/** Kilometres with at most 2 decimals, as metres. */
export function parseKm(raw: string): CardioNumber {
  const text = latinNumber(raw);
  if (text === '') return fail('empty');
  if (text.length > MAX_LENGTH) return fail('outOfRange');
  if (!DECIMAL.test(text)) return fail('notANumber');
  const dot = text.indexOf('.');
  if (dot >= 0 && text.length - dot - 1 > 2) return fail('tooPrecise');
  return within(Math.round(Number(text) * 100) * 10, LIMITS.maxCardioMeters);
}

/** Whole metres. No decimal mark, so "1,000" is refused and never read as 1. */
export function parseMeters(raw: string): CardioNumber {
  const text = latinNumber(raw);
  if (text === '') return fail('empty');
  if (text.length > MAX_LENGTH) return fail('outOfRange');
  if (!WHOLE.test(text)) return fail('notANumber');
  return within(Number(text), LIMITS.maxCardioMeters);
}

/** Seconds from one field. Seconds up to 59; minutes up to 59 with hours, else up to 600. */
export function parseTime(raw: string): CardioNumber {
  const text = westernDigits(raw.trim());
  if (text === '') return fail('empty');
  if (text.length > MAX_LENGTH) return fail('outOfRange');
  if (!/^[0-9]+$|^[0-9]+(:[0-9]{2}){1,2}$/.test(text)) return fail('notANumber');
  const parts = text.split(':').map(Number);
  const [h, m, s] = parts.length === 3 ? parts : [0, ...parts, 0];
  if (h === undefined || m === undefined || s === undefined) return fail('notANumber');
  if (s > 59 || m > (h > 0 ? 59 : 600) || h > 10) return fail('outOfRange');
  return within(h * 3600 + m * 60 + s, LIMITS.maxCardioSecs);
}

const two = (n: number) => String(n).padStart(2, '0');

/** "29:40" or "1:05:30": a result, and what the time field shows. */
export function formatClock(secs: number): string {
  const h = Math.floor(secs / 3600);
  const m = Math.floor(secs / 60) % 60;
  return h > 0 ? `${h}:${two(m)}:${two(secs % 60)}` : `${m}:${two(secs % 60)}`;
}

/** What the distance field shows: whole metres, or km with up to 2 decimals. */
export const distanceText = (meters: number, inMeters: boolean): string => String(inMeters ? meters : Math.round(meters / 10) / 100);

/** Library cardio (exercise_catalog.dart) that covers no distance: only its time is asked for. */
const TIME_ONLY: ReadonlySet<string> = new Set(['stair_climber', 'jump_rope']);

/** Whether to ask for a distance. One already set (or being typed) stays visible, so it is never kept unseen. */
export const asksDistance = (exerciseId: string, stored: CardioTarget, raw: CardioRaw | undefined): boolean =>
  !TIME_ONLY.has(exerciseId) || stored.meters !== undefined || raw?.distance !== undefined;

/** The text being typed; a field without one shows the stored value. */
export interface CardioRaw {
  readonly time?: string;
  readonly distance?: string;
}

/** One field's value; `value` undefined = that target is off. */
interface Field {
  readonly value: number | undefined;
  readonly problem: CardioProblem | null;
}

function field(raw: string | undefined, stored: number | undefined, shown: (v: number) => string, parse: (t: string) => CardioNumber): Field {
  // What the field already shows is the stored value, to the metre.
  if (raw === undefined || (stored !== undefined && raw === shown(stored))) return { value: stored, problem: null };
  if (raw.trim() === '') return { value: undefined, problem: null };
  const n = parse(raw);
  return n.problem === null ? { value: n.value, problem: null } : { value: stored, problem: n.problem };
}

const timeField = (stored: CardioTarget, raw: CardioRaw | undefined) => field(raw?.time, stored.secs, formatClock, parseTime);
const distanceField = (stored: CardioTarget, raw: string | undefined, inMeters: boolean) =>
  field(raw, stored.meters, (m) => distanceText(m, stored.inMeters === true), inMeters ? parseMeters : parseKm);

const target = (secs: number | undefined, meters: number | undefined, inMeters: boolean): CardioTarget => ({
  ...(secs === undefined ? {} : { secs }),
  ...(meters === undefined ? {} : { meters }),
  ...(inMeters ? { inMeters: true as const } : {}),
});

const rawOf = (time: string | undefined, distance: string | undefined): CardioRaw => ({
  ...(time === undefined ? {} : { time }),
  ...(distance === undefined ? {} : { distance }),
});

export interface CardioDraft {
  readonly time: CardioProblem | null;
  readonly distance: CardioProblem | null;
  /** Both fields would be off: the stored target is kept. */
  readonly none: boolean;
  /** What can be written now; null when nothing may be. */
  readonly next: CardioTarget | null;
  /** The typed text that is not in `next`, so it stays on screen and keeps Save off. */
  readonly left: CardioRaw;
}

/** The stored target with everything typed that can be read; a bad field keeps its stored value. */
export function resolveCardio(stored: CardioTarget, raw: CardioRaw | undefined): CardioDraft {
  const inMeters = stored.inMeters === true;
  const time = timeField(stored, raw);
  const distance = distanceField(stored, raw?.distance, inMeters);
  const none = time.value === undefined && distance.value === undefined;
  return {
    time: time.problem,
    distance: distance.problem,
    none,
    next: none ? null : target(time.value, distance.value, inMeters),
    left: none ? (raw ?? {}) : rawOf(time.problem ? raw?.time : undefined, distance.problem ? raw?.distance : undefined),
  };
}

export const cardioInvalid = (stored: CardioTarget, raw: CardioRaw | undefined): boolean => {
  const d = resolveCardio(stored, raw);
  return d.time !== null || d.distance !== null || d.none;
};

/**
 * Changing km/m keeps the distance; to km it is rounded to 10 m (at least 10 m),
 * like the app. Text that only reads in the new unit is read in it.
 */
export function switchUnit(stored: CardioTarget, raw: CardioRaw | undefined, toMeters: boolean): { readonly next: CardioTarget; readonly left: CardioRaw } {
  const time = timeField(stored, raw);
  const before = distanceField(stored, raw?.distance, stored.inMeters === true);
  const after = before.problem === null ? before : distanceField(stored, raw?.distance, toMeters);
  // Both emptied: one target must stay, so the stored ones come back.
  const none = time.value === undefined && after.value === undefined;
  const secs = none ? stored.secs : time.value;
  let meters = none ? stored.meters : after.value;
  if (!toMeters && meters !== undefined) meters = Math.max(10, Math.round(meters / 10) * 10);
  return { next: target(secs, meters, toMeters), left: rawOf(time.problem ? raw?.time : undefined, after.problem ? raw?.distance : undefined) };
}
