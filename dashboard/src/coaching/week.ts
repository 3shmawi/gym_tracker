import type { CoachClient } from './coaching';

// "This week" of a coach: Saturday 00:00 to the next Saturday 00:00 in Cairo (the coaching space's default time zone, migration 0054).

const ZONE = 'Africa/Cairo';

const parts = new Intl.DateTimeFormat('en-US', { timeZone: ZONE, year: 'numeric', month: 'numeric', day: 'numeric', hour: 'numeric', minute: 'numeric', second: 'numeric', hourCycle: 'h23' });

/** The wall clock in Cairo at an instant, read as if it were UTC (ms). */
function wallAsUtc(instant: number): number {
  const v: Record<string, number> = {};
  for (const p of parts.formatToParts(new Date(instant))) if (p.type !== 'literal') v[p.type] = Number(p.value);
  return Date.UTC(v.year ?? 1970, (v.month ?? 1) - 1, v.day ?? 1, v.hour ?? 0, v.minute ?? 0, v.second ?? 0);
}

/** The instant at which the Cairo wall clock reads that date at 00:00 (a date that is not a DST gap day). */
function cairoMidnight(year: number, month: number, day: number): number {
  const wanted = Date.UTC(year, month, day);
  let guess = wanted;
  // Two passes settle the offset, also when it differs between the guess and the answer (DST).
  for (let i = 0; i < 3; i++) guess = wanted - (wallAsUtc(guess) - guess);
  return guess;
}

/** The start of the week `now` is in: the Saturday 00:00 (Cairo time) on or before it. */
export function weekStart(now: Date): Date {
  const wall = new Date(wallAsUtc(now.getTime()));
  // Sunday 0 ... Saturday 6: days since the last Saturday.
  const back = (wall.getUTCDay() + 1) % 7;
  const day = new Date(Date.UTC(wall.getUTCFullYear(), wall.getUTCMonth(), wall.getUTCDate() - back));
  return new Date(cairoMidnight(day.getUTCFullYear(), day.getUTCMonth(), day.getUTCDate()));
}

export interface WeekSummary {
  readonly trained: number;
  readonly total: number;
  /** Active clients who did not train this week: the longest ago first, never trained last. */
  readonly missed: readonly CoachClient[];
}

export function weekSummary(clients: readonly CoachClient[], now: Date): WeekSummary {
  const start = weekStart(now).getTime();
  const active = clients.filter((c) => c.status === 'active');
  const missed = active
    .filter((c) => c.lastWorkoutAt === null || c.lastWorkoutAt.getTime() < start)
    .sort((a, b) => {
      if (a.lastWorkoutAt === null || b.lastWorkoutAt === null) return a.lastWorkoutAt === b.lastWorkoutAt ? a.name.localeCompare(b.name) : a.lastWorkoutAt === null ? 1 : -1;
      return a.lastWorkoutAt.getTime() - b.lastWorkoutAt.getTime() || a.name.localeCompare(b.name);
    });
  return { trained: active.length - missed.length, total: active.length, missed };
}
