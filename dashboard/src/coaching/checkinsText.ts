import type { Lang } from '../core/prefs';
import { dateOnly } from './checkins';
import { latn } from '../progress/weeks';

/** "Saturday", "Sunday", ... for 0 = Sunday ... 6 = Saturday, in the page's language (Western digits never appear). */
export function weekdayName(lang: Lang, weekday: number): string {
  // 7 Jan 2024 was a Sunday.
  const day = new Date(Date.UTC(2024, 0, 7 + (((weekday % 7) + 7) % 7)));
  return new Intl.DateTimeFormat(latn(lang), { weekday: 'long', timeZone: 'UTC' }).format(day);
}

/** "12 Dec 2026" for a 'YYYY-MM-DD' calendar date (no time zone shift), or '' when it isn't a date. */
export function calendarDate(lang: Lang, value: string): string {
  const ok = dateOnly(value);
  return ok ? new Intl.DateTimeFormat(latn(lang), { day: 'numeric', month: 'short', year: 'numeric', timeZone: 'UTC' }).format(new Date(`${ok}T00:00:00Z`)) : '';
}
