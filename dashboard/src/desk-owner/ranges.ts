import type { Lang } from '../core/prefs';
import { numberLocale } from '../i18n';
import { RANGE_MAX_DAYS, RANGE_MIN_DATE, type RangeDay } from './api';

// The date logic of the Money page (docs/designs/money_reports.md §6.2). A day is
// a `YYYY-MM-DD` string, worked out in UTC so no time zone or daylight saving can
// shift it; "today" is the gym's date, told by the caller. Weeks start on
// Saturday (the desk's weeks, W3a).

export interface DateRange {
  readonly from: string;
  readonly to: string;
}

export type Preset = 'today' | 'yesterday' | 'this_week' | 'last_week' | 'this_month' | 'last_month' | 'custom';
export const PRESETS: readonly Preset[] = ['today', 'yesterday', 'this_week', 'last_week', 'this_month', 'last_month', 'custom'];

const DAY_MS = 86_400_000;
const DATE = /^(\d{4})-(\d{2})-(\d{2})$/;

/** A real calendar day (no 2026-02-30). */
export function isDay(value: string): boolean {
  const m = DATE.exec(value);
  if (!m) return false;
  const [y, mo, d] = [Number(m[1]), Number(m[2]), Number(m[3])];
  const at = new Date(Date.UTC(y, mo - 1, d));
  return at.getUTCFullYear() === y && at.getUTCMonth() === mo - 1 && at.getUTCDate() === d;
}

const toMs = (day: string): number => Date.parse(`${day}T00:00:00Z`);
const fromMs = (ms: number): string => new Date(ms).toISOString().slice(0, 10);

export const addDays = (day: string, n: number): string => fromMs(toMs(day) + n * DAY_MS);
/** Days from `a` to `b` (b - a). */
export const diffDays = (a: string, b: string): number => Math.round((toMs(b) - toMs(a)) / DAY_MS);
/** The number of days in the range, both ends counted. */
export const lengthOf = (range: DateRange): number => diffDays(range.from, range.to) + 1;

const daysInMonth = (y: number, m: number): number => new Date(Date.UTC(y, m, 0)).getUTCDate();
const ym = (day: string): { y: number; m: number; d: number } => ({ y: Number(day.slice(0, 4)), m: Number(day.slice(5, 7)), d: Number(day.slice(8, 10)) });
const dayOf = (y: number, m: number, d: number): string => `${String(y).padStart(4, '0')}-${String(m).padStart(2, '0')}-${String(d).padStart(2, '0')}`;

/** The year and month before the one `day` is in. */
function prevMonthOf(day: string): { y: number; m: number } {
  const { y, m } = ym(day);
  return m === 1 ? { y: y - 1, m: 12 } : { y, m: m - 1 };
}

/** The Saturday that starts the week of `day`. */
export function weekStart(day: string): string {
  const dow = new Date(toMs(day)).getUTCDay(); // 0 = Sunday ... 6 = Saturday
  return addDays(day, -((dow + 1) % 7));
}

/** The gym's today, `YYYY-MM-DD`, in an IANA zone (the browser's own zone when the zone is unknown). */
export function todayIn(zone: string | null | undefined, now: Date = new Date()): string {
  try {
    const parts = new Intl.DateTimeFormat('en-CA', { timeZone: zone ?? undefined, year: 'numeric', month: '2-digit', day: '2-digit' }).formatToParts(now);
    const get = (type: string) => parts.find((p) => p.type === type)?.value ?? '';
    const day = `${get('year')}-${get('month')}-${get('day')}`;
    if (isDay(day)) return day;
  } catch {
    // an unknown zone name: fall through
  }
  return fromMs(Date.UTC(now.getFullYear(), now.getMonth(), now.getDate()));
}

/** The range of a preset on `today`. `custom` has no range of its own (null). */
export function presetRange(preset: Preset, today: string): DateRange | null {
  switch (preset) {
    case 'today':
      return { from: today, to: today };
    case 'yesterday': {
      const y = addDays(today, -1);
      return { from: y, to: y };
    }
    case 'this_week':
      return { from: weekStart(today), to: today };
    case 'last_week': {
      const start = addDays(weekStart(today), -7);
      return { from: start, to: addDays(start, 6) };
    }
    case 'this_month': {
      const { y, m } = ym(today);
      return { from: dayOf(y, m, 1), to: today };
    }
    case 'last_month': {
      const p = prevMonthOf(today);
      return { from: dayOf(p.y, p.m, 1), to: dayOf(p.y, p.m, daysInMonth(p.y, p.m)) };
    }
    case 'custom':
      return null;
  }
}

/**
 * The range to compare with (M6): a real calendar period for a preset, the same number of
 * days right before for anything else. Null when it would end before the first valid day.
 */
export function previousRange(range: DateRange, today: string): DateRange | null {
  const same = (preset: Preset) => {
    const r = presetRange(preset, today);
    return r !== null && r.from === range.from && r.to === range.to;
  };
  let prev: DateRange;
  if (same('this_week')) {
    const from = addDays(weekStart(today), -7);
    prev = { from, to: addDays(from, diffDays(range.from, range.to)) };
  } else if (same('last_week')) {
    prev = { from: addDays(range.from, -7), to: addDays(range.to, -7) };
  } else if (same('this_month')) {
    const p = prevMonthOf(range.from);
    prev = { from: dayOf(p.y, p.m, 1), to: dayOf(p.y, p.m, Math.min(ym(range.to).d, daysInMonth(p.y, p.m))) };
  } else if (same('last_month')) {
    const p = prevMonthOf(range.from);
    prev = { from: dayOf(p.y, p.m, 1), to: dayOf(p.y, p.m, daysInMonth(p.y, p.m)) };
  } else {
    const to = addDays(range.from, -1);
    prev = { from: addDays(to, -(lengthOf(range) - 1)), to };
  }
  if (prev.to < RANGE_MIN_DATE) return null;
  return prev.from < RANGE_MIN_DATE ? { from: RANGE_MIN_DATE, to: prev.to } : prev;
}

/**
 * Which preset chip a range is: [prefer] (the chip the owner tapped) when its range is this
 * one, else the first preset whose range it equals, else custom. Two presets can share a
 * range (on the first day of a week or month, "This week" is "Today").
 */
export function presetOf(range: DateRange, today: string, prefer: Preset | null = null): Preset {
  if (prefer !== null && prefer !== 'custom') {
    const r = presetRange(prefer, today);
    if (r !== null && r.from === range.from && r.to === range.to) return prefer;
  }
  return (
    PRESETS.find((p) => {
      const r = presetRange(p, today);
      return r !== null && r.from === range.from && r.to === range.to;
    }) ?? 'custom'
  );
}

export type RangeProblem = 'incomplete' | 'order' | 'too_long' | 'too_early' | 'future';

/** What is wrong with a typed range, or null. `today` is the latest day that can be asked for. */
export function rangeProblem(from: string, to: string, today: string): RangeProblem | null {
  if (!isDay(from) || !isDay(to)) return 'incomplete';
  if (from > to) return 'order';
  if (from < RANGE_MIN_DATE) return 'too_early';
  if (to > today) return 'future';
  if (lengthOf({ from, to }) > RANGE_MAX_DAYS) return 'too_long';
  return null;
}

/** The range an address asks for, or "this month" when it is missing, malformed, too long or in the future. */
export function resolveRange(from: string | undefined, to: string | undefined, today: string): DateRange {
  if (from !== undefined && to !== undefined && rangeProblem(from, to, today) === null) return { from, to };
  return presetRange('this_month', today) ?? { from: today, to: today };
}

/** The range of an address' query string (`?from=…&to=…`), or nothing for a bad one. */
export function parseRangeQuery(search: string): { from?: string; to?: string } {
  try {
    const params = new URLSearchParams(search);
    const from = params.get('from');
    const to = params.get('to');
    if (from !== null && to !== null && isDay(from) && isDay(to) && from <= to && from >= RANGE_MIN_DATE && lengthOf({ from, to }) <= RANGE_MAX_DAYS) return { from, to };
  } catch {
    // nothing usable
  }
  return {};
}

// ------------------------------------------------------------- formatting ----

/** "12 Nov" / "Wed 12 Nov", Western digits, for a `YYYY-MM-DD` day (read as UTC). */
export function dayLabel(lang: Lang, day: string, weekday = false): string {
  return new Intl.DateTimeFormat(numberLocale(lang), { ...(weekday ? { weekday: 'short' as const } : {}), day: 'numeric', month: 'short', timeZone: 'UTC' }).format(toMs(day));
}

/** "1–14 Oct", "28 Sep – 14 Oct", or one day; the year only when it is not this year. */
export function rangeLabel(lang: Lang, range: DateRange): string {
  const locale = numberLocale(lang);
  const thisYear = String(new Date().getUTCFullYear());
  const withYear = !(range.from.slice(0, 4) === thisYear && range.to.slice(0, 4) === thisYear);
  const fmt = new Intl.DateTimeFormat(locale, { day: 'numeric', month: 'short', ...(withYear ? { year: 'numeric' as const } : {}), timeZone: 'UTC' });
  if (range.from === range.to) return fmt.format(toMs(range.from));
  return fmt.formatRange(toMs(range.from), toMs(range.to));
}

// ----------------------------------------------------------------- change ----

export interface Change {
  /** Whole percent, positive for up. */
  readonly percent: number;
  readonly direction: 'up' | 'down' | 'same';
}

/** The change from `previous` to `current`; null when there is nothing to compare with (previous is 0). */
export function changeOf(current: number, previous: number): Change | null {
  if (previous === 0) return null;
  const percent = Math.round(((current - previous) / Math.abs(previous)) * 100);
  return { percent, direction: percent > 0 ? 'up' : percent < 0 ? 'down' : 'same' };
}

/** Whether a change is good news (null when unchanged). Money out and refunds are the other way round: up is worse. */
export const isGood = (change: Change, reversed: boolean): boolean | null => (change.direction === 'same' ? null : (change.direction === 'up') !== reversed);

// ----------------------------------------------------------------- chart ----

export interface Bucket {
  /** The first day of the bucket. */
  readonly date: string;
  readonly weekly: boolean;
  readonly in: number;
  readonly out: number;
  readonly refunds: number;
  readonly net: number;
}

/** Over this many days the chart shows one bar group per week instead of per day. */
export const WEEKLY_OVER_DAYS = 62;

/** One bucket per day, or per Saturday week over 62 days. */
export function bucketDays(days: readonly RangeDay[]): Bucket[] {
  if (days.length <= WEEKLY_OVER_DAYS) return days.map((d) => ({ date: d.date, weekly: false, in: d.in, out: d.out, refunds: d.refunds, net: d.net }));
  const out: Bucket[] = [];
  for (const d of days) {
    const key = weekStart(d.date);
    const last = out[out.length - 1];
    if (last && weekStart(last.date) === key) {
      out[out.length - 1] = { ...last, in: last.in + d.in, out: last.out + d.out, refunds: last.refunds + d.refunds, net: last.net + d.net };
    } else out.push({ date: d.date, weekly: true, in: d.in, out: d.out, refunds: d.refunds, net: d.net });
  }
  return out;
}

/** The bucket with the most money in (the first one when several tie), or null when there was none. */
export function bestBucket(buckets: readonly Bucket[]): Bucket | null {
  let best: Bucket | null = null;
  for (const b of buckets) if (b.in > 0 && (!best || b.in > best.in)) best = b;
  return best;
}
