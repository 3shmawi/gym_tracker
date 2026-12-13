// Dates are `YYYY-MM-DD` strings; arithmetic is in UTC so no clock or zone
// can shift a day.
import type { DeskCtx } from './ctx';

const DAY_MS = 86_400_000;
const DATE = /^(\d{4})-(\d{2})-(\d{2})$/;

export function localDate(ms: number, timeZone: string): string {
  return new Intl.DateTimeFormat('en-CA', { timeZone, year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date(ms));
}

export function isTimeZone(tz: string): boolean {
  try {
    new Intl.DateTimeFormat('en-CA', { timeZone: tz });
    return true;
  } catch {
    return false;
  }
}

export function isDate(s: unknown): s is string {
  if (typeof s !== 'string') return false;
  const m = DATE.exec(s);
  if (m === null) return false;
  const [y, mo, d] = [Number(m[1]), Number(m[2]), Number(m[3])];
  const t = new Date(Date.UTC(y, mo - 1, d));
  return t.getUTCFullYear() === y && t.getUTCMonth() === mo - 1 && t.getUTCDate() === d;
}

const toMs = (date: string): number => {
  const m = DATE.exec(date);
  return Date.UTC(Number(m?.[1]), Number(m?.[2]) - 1, Number(m?.[3]));
};

export function addDays(date: string, n: number): string {
  return new Date(toMs(date) + n * DAY_MS).toISOString().slice(0, 10);
}

/** b - a in whole days. */
export function daysBetween(a: string, b: string): number {
  return Math.round((toMs(b) - toMs(a)) / DAY_MS);
}

/**
 * The calendar date in the gym's zone. The date a row is stamped with is
 * `stampOf` (cash.ts): the open cash shift's date, so a shift past midnight
 * stays on its day, and this date only when no shift is open.
 */
export function businessDate(ctx: Pick<DeskCtx, 'clock'>, settings: { time_zone: string }): string {
  return localDate(ctx.clock(), settings.time_zone);
}
