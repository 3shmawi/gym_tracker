import type { SupabaseClient } from '@supabase/supabase-js';
import { failed, guard, unwrap, type Result } from '../core/result';
import { isGymId } from '../gyms/gyms';
import { LIMITS } from '../plans/model';
import { cairoDate, daysBetween, gymWeek, startOfWeek } from './weeks';

// A member's progress (D5), read from the four security_invoker views of
// migration 0012 (docs/features/trainee_dashboard_data.md). They run as the
// reader, so RLS decides: an owner sees everyone, a captain trainees only,
// only while the membership is active; never solo workouts, never another gym.
// Nothing is written. Rows outside the rules are dropped, never shown.

export type Level = 'beginner' | 'intermediate' | 'pro';

export interface Summary {
  readonly level: Level;
  readonly bestLevel: Level;
  readonly streakWeeks: number;
  readonly comeback: boolean;
  /** null at the top level. */
  readonly weeksToNext: number | null;
  readonly workoutsTotal: number;
  readonly firstWorkoutAt: Date | null;
  readonly lastWorkoutAt: Date | null;
}

export interface Week {
  readonly week: number;
  readonly workouts: number;
  readonly trainingDays: number;
  readonly setsDone: number;
  /** null when no workout of that week matched a day of the current plan. */
  readonly plannedSets: number | null;
  /** null when no workout of the week has a start time (older app versions). */
  readonly minutes: number | null;
  /** Workouts that stayed open on the phone for more than 4 hours (not counted in minutes). */
  readonly leftOpen: number;
  readonly activeWeek: boolean;
}

export interface Workout {
  readonly id: string;
  readonly dayId: string | null;
  readonly finishedAt: Date;
  /** null for workouts saved before the app sent a start time. */
  readonly durationSeconds: number | null;
  /** The workout stayed open for more than 4 hours: its duration is kept but never counted. */
  readonly leftOpen: boolean;
  readonly setsDone: number;
  readonly setsLogged: number;
  readonly plannedSets: number | null;
  readonly skippedExerciseIds: readonly string[] | null;
  /** Warm-up sets of the workout; not part of the sets done or logged. */
  readonly warmupSets: number;
}

export interface ExercisePoint {
  readonly sessionId: string;
  readonly exerciseId: string;
  readonly finishedAt: Date;
  readonly topWeight: number;
  readonly repsAtTop: number;
  readonly isRecord: boolean;
  /** The workout's best cardio round; null for strength and bad values. */
  readonly cardioSecs: number | null;
  readonly cardioMeters: number | null;
  /** The member has logged a time or distance on this exercise. */
  readonly isCardio: boolean;
  /** Done sets of this workout: the rounds of a cardio exercise. */
  readonly rounds: number | null;
  /** The fewest reps left among the sets at the top weight (0–5, 5 = "5 or more"); null = not answered. */
  readonly rirAtTop: number | null;
  readonly warmupSets: number;
}

export interface Progress {
  /** null: no row (not active, or not visible to this person). */
  readonly summary: Summary | null;
  /** Oldest first. */
  readonly weeks: readonly Week[];
  /** The newest workouts (10). */
  readonly workouts: readonly Workout[];
  /** Every workout of the shown weeks (up to 400), newest first. */
  readonly recent: readonly Workout[];
  readonly points: readonly ExercisePoint[];
}

export interface LastWorkout {
  readonly lastWorkoutAt: Date | null;
  readonly workoutsTotal: number;
}

export const WEEKS_SHOWN = 12;
export const WORKOUTS_SHOWN = 10;
const MAX_WORKOUTS = 400;
/** A workout longer than this was left open on the phone (the trainee tapped Finish hours later). */
export const LEFT_OPEN_SECONDS = 4 * 3600;
/** "Hasn't trained for a week": the members list's attention chip and the warning badges. */
export const IDLE_DAYS = 7;
const MAX_POINTS = 2000;
const MAX_LAST_POINTS = 500;
const LEVELS: readonly Level[] = ['beginner', 'intermediate', 'pro'];
const PLAN_ID = /^[A-Za-z0-9_-]{1,64}$/;

const int = (v: unknown): number | null => (typeof v === 'number' && Number.isInteger(v) ? v : null);
const nonNeg = (v: unknown): number | null => {
  const n = int(v);
  return n !== null && n >= 0 ? n : null;
};
const date = (v: unknown): Date | null => {
  if (typeof v !== 'string') return null;
  const d = new Date(v);
  return Number.isNaN(d.getTime()) ? null : d;
};
// numeric arrives as a JSON number, or as a string for very large values.
const decimal = (v: unknown): number | null => {
  const n = typeof v === 'number' ? v : typeof v === 'string' && /^\d{1,6}(\.\d{1,3})?$/.test(v) ? Number(v) : NaN;
  return Number.isFinite(n) && n >= 0 && n <= 10_000 ? n : null;
};
// A whole number from 1 to `max`, else null (the server's cardio limits).
const within = (v: unknown, max: number): number | null => {
  const n = int(v);
  return n !== null && n >= 1 && n <= max ? n : null;
};
// Reps left: a whole number from 0 to 5.
const rir = (v: unknown): number | null => {
  const n = nonNeg(v);
  return n !== null && n <= LIMITS.maxTargetRir ? n : null;
};
const level = (v: unknown): Level | null => (typeof v === 'string' && (LEVELS as readonly string[]).includes(v) ? (v as Level) : null);

export function toSummary(r: Record<string, unknown> | null): Summary | null {
  if (!r) return null;
  const lv = level(r.level);
  const best = level(r.best_level);
  const streak = nonNeg(r.streak_weeks);
  const total = nonNeg(r.workouts_total);
  if (!lv || !best || streak === null || total === null || typeof r.comeback !== 'boolean') return null;
  const next = r.weeks_to_next === null ? null : nonNeg(r.weeks_to_next);
  return { level: lv, bestLevel: best, streakWeeks: streak, comeback: r.comeback, weeksToNext: next, workoutsTotal: total, firstWorkoutAt: date(r.first_workout_at), lastWorkoutAt: date(r.last_workout_at) };
}

export function toWorkout(r: Record<string, unknown>): Workout | null {
  const finishedAt = date(r.finished_at);
  const done = nonNeg(r.sets_done);
  const logged = nonNeg(r.sets_logged);
  if (typeof r.session_id !== 'string' || !finishedAt || done === null || logged === null) return null;
  const skipped = Array.isArray(r.skipped_exercise_ids) ? (r.skipped_exercise_ids as unknown[]).filter((x): x is string => typeof x === 'string' && PLAN_ID.test(x)) : null;
  const duration = r.duration_seconds === null ? null : nonNeg(r.duration_seconds);
  const known = duration !== null && duration <= 86_400 ? duration : null;
  return {
    id: r.session_id,
    dayId: typeof r.day_id === 'string' && PLAN_ID.test(r.day_id) ? r.day_id : null,
    finishedAt,
    durationSeconds: known,
    leftOpen: known !== null && known > LEFT_OPEN_SECONDS,
    setsDone: done,
    setsLogged: logged,
    plannedSets: r.planned_sets === null ? null : nonNeg(r.planned_sets),
    skippedExerciseIds: skipped,
    warmupSets: nonNeg(r.warmup_sets) ?? 0,
  };
}

export function toPoint(r: Record<string, unknown>): ExercisePoint | null {
  const finishedAt = date(r.finished_at);
  const weight = decimal(r.top_weight);
  const reps = nonNeg(r.reps_at_top);
  if (typeof r.session_id !== 'string' || typeof r.exercise_id !== 'string' || !PLAN_ID.test(r.exercise_id) || !finishedAt || weight === null || reps === null) return null;
  return { sessionId: r.session_id, exerciseId: r.exercise_id, finishedAt, topWeight: weight, repsAtTop: reps, isRecord: r.is_record === true, cardioSecs: within(r.cardio_secs, 36_000), cardioMeters: within(r.cardio_meters, 300_000), isCardio: r.is_cardio === true, rounds: nonNeg(r.sets_done), rirAtTop: rir(r.rir_at_top), warmupSets: nonNeg(r.warmup_sets) ?? 0 };
}

const rows = <T>(list: unknown, map: (r: Record<string, unknown>) => T | null): T[] =>
  (Array.isArray(list) ? list : []).flatMap((r) => {
    const v = typeof r === 'object' && r !== null ? map(r as Record<string, unknown>) : null;
    return v === null ? [] : [v];
  });

/**
 * The weeks from `firstWeek` to this one, oldest first, built from the
 * workouts themselves (the gym week of their Cairo date). Weeks without a
 * workout are there with zeros. Minutes count only workouts of known length
 * that were not left open; planned sets only the workouts that know theirs.
 * An active week has 3 workouts or more, like the server.
 */
export function weeksFrom(workouts: readonly Workout[], now: Date, firstWeek: number): Week[] {
  const last = gymWeek(now);
  const first = Math.min(firstWeek, last);
  const byWeek = new Map<number, Workout[]>();
  for (const w of workouts) {
    const week = gymWeek(w.finishedAt);
    byWeek.set(week, [...(byWeek.get(week) ?? []), w]);
  }
  return Array.from({ length: last - first + 1 }, (_, i) => {
    const week = first + i;
    const list = byWeek.get(week) ?? [];
    const planned = list.filter((w) => w.plannedSets !== null);
    const timed = list.filter((w) => w.durationSeconds !== null && !w.leftOpen);
    return {
      week,
      workouts: list.length,
      trainingDays: new Set(list.map((w) => cairoDate(w.finishedAt))).size,
      setsDone: list.reduce((a, w) => a + w.setsDone, 0),
      plannedSets: planned.length === 0 ? null : planned.reduce((a, w) => a + (w.plannedSets ?? 0), 0),
      minutes: timed.length === 0 ? null : Math.round(timed.reduce((a, w) => a + (w.durationSeconds ?? 0), 0) / 60),
      leftOpen: list.filter((w) => w.leftOpen).length,
      activeWeek: list.length >= 3,
    };
  });
}

/**
 * The first week shown: 12 weeks back at most, and never before the person
 * joined (else their first workout), so there are no empty weeks before that.
 */
export function firstShownWeek(now: Date, joinedAt: Date | null, firstWorkoutAt: Date | null, earliestWorkout: Date | null = null): number {
  const limit = gymWeek(now) - WEEKS_SHOWN + 1;
  const start = joinedAt ?? firstWorkoutAt;
  if (!start) return limit;
  const startWeek = Math.min(gymWeek(start), earliestWorkout ? gymWeek(earliestWorkout) : Infinity);
  return Math.max(limit, startWeek);
}

export interface RecentStats {
  /** Workouts in the last 4 gym weeks (this week and the 3 before). */
  readonly workouts: number;
  /** Workouts in the 4 weeks before those. */
  readonly before: number;
  /** Average minutes of the last 4 weeks, without workouts left open; null when none is known. */
  readonly avgMinutes: number | null;
  /** Sets done as a percentage of the planned ones (workouts that know their plan); null when unknown. */
  readonly setsPercent: number | null;
}

export function recentStats(workouts: readonly Workout[], now: Date): RecentStats {
  const thisWeek = gymWeek(now);
  const inLast = workouts.filter((w) => gymWeek(w.finishedAt) > thisWeek - 4 && gymWeek(w.finishedAt) <= thisWeek);
  const inBefore = workouts.filter((w) => gymWeek(w.finishedAt) > thisWeek - 8 && gymWeek(w.finishedAt) <= thisWeek - 4);
  const timed = inLast.filter((w) => w.durationSeconds !== null && !w.leftOpen);
  const planned = inLast.filter((w) => w.plannedSets !== null && w.plannedSets > 0);
  const plannedSum = planned.reduce((a, w) => a + (w.plannedSets ?? 0), 0);
  return {
    workouts: inLast.length,
    before: inBefore.length,
    avgMinutes: timed.length === 0 ? null : Math.round(timed.reduce((a, w) => a + (w.durationSeconds ?? 0), 0) / timed.length / 60),
    setsPercent: plannedSum === 0 ? null : Math.round((planned.reduce((a, w) => a + w.setsDone, 0) / plannedSum) * 100),
  };
}

/** New records in the last `days` days. */
export function recentRecords(points: readonly ExercisePoint[], now: Date, days = 30): number {
  const from = now.getTime() - days * 86_400_000;
  return points.filter((p) => !p.isCardio && p.isRecord && p.finishedAt.getTime() >= from && p.finishedAt.getTime() <= now.getTime()).length;
}

/** Calendar days (Cairo) since the last workout; null when there is none. */
export function daysSince(at: Date | null, now: Date): number | null {
  return at ? Math.max(0, daysBetween(at, now)) : null;
}

export interface ExerciseRow {
  readonly exerciseId: string;
  readonly first: number;
  readonly latest: number;
  readonly best: number;
  /** kg from the first to the latest point; null with a single point. */
  readonly change: number | null;
  /** The change as a percentage of the first weight; null with a single point or a first weight of 0. */
  readonly changePercent: number | null;
  readonly lastAt: Date;
  readonly records: number;
}

/** Weight progress: one row per strength exercise, the most recently trained first. */
export function exerciseSummary(points: readonly ExercisePoint[]): ExerciseRow[] {
  return [...byExercise(points.filter((p) => !p.isCardio)).entries()].map(([exerciseId, list]) => {
    const first = list[0]?.topWeight ?? 0;
    const latestPoint = list.at(-1);
    const latest = latestPoint?.topWeight ?? 0;
    const single = list.length < 2;
    return {
      exerciseId,
      first,
      latest,
      best: Math.max(...list.map((p) => p.topWeight)),
      change: single ? null : Math.round((latest - first) * 100) / 100,
      changePercent: single || first === 0 ? null : Math.round(((latest - first) / first) * 1000) / 10,
      lastAt: latestPoint?.finishedAt ?? new Date(0),
      records: list.filter((p) => p.isRecord).length,
    };
  });
}

/** A point with a time or a distance; a cardio point without both is "bare" (an old app's set). */
export const hasCardioValues = (p: ExercisePoint): boolean => p.cardioSecs !== null || p.cardioMeters !== null;

/**
 * Is `a` a better round than `b` (the server's and the app's order): the longest
 * distance, then the shorter time (one with a time first); with no distance, the
 * longest time.
 */
function betterRound(a: ExercisePoint, b: ExercisePoint): boolean {
  if (a.cardioMeters !== b.cardioMeters) return a.cardioMeters !== null && (b.cardioMeters === null || a.cardioMeters > b.cardioMeters);
  if (a.cardioSecs === null) return false;
  if (b.cardioSecs === null) return true;
  return a.cardioMeters === null ? a.cardioSecs > b.cardioSecs : a.cardioSecs < b.cardioSecs;
}

export interface CardioRow {
  readonly exerciseId: string;
  /** The newest workout (it may be bare). */
  readonly latest: ExercisePoint;
  /** The best round ever; null when every workout is bare. */
  readonly best: ExercisePoint | null;
  readonly workouts: number;
  readonly lastAt: Date;
}

/** One row per cardio exercise, the most recently trained first. */
export function cardioSummary(points: readonly ExercisePoint[]): CardioRow[] {
  return [...byExercise(points.filter((p) => p.isCardio)).entries()].flatMap(([exerciseId, list]) => {
    const latest = list.at(-1);
    if (!latest) return [];
    const best = list.filter(hasCardioValues).reduce<ExercisePoint | null>((found, p) => (found === null || betterRound(p, found) ? p : found), null);
    return [{ exerciseId, latest, best, workouts: list.length, lastAt: latest.finishedAt }];
  });
}

/** Workouts per week since the first one (this week included), for "x a week". */
export function perWeek(summary: Summary, now: Date): number | null {
  if (!summary.firstWorkoutAt || summary.workoutsTotal === 0) return null;
  const weeks = Math.max(1, gymWeek(now) - gymWeek(summary.firstWorkoutAt) + 1);
  return Math.round((summary.workoutsTotal / weeks) * 10) / 10;
}

/** Each exercise's points, oldest first, keyed by exercise id; most recent exercise first. */
export function byExercise(points: readonly ExercisePoint[]): Map<string, ExercisePoint[]> {
  const out = new Map<string, ExercisePoint[]>();
  for (const p of [...points].sort((a, b) => a.finishedAt.getTime() - b.finishedAt.getTime())) {
    const list = out.get(p.exerciseId) ?? [];
    list.push(p);
    out.set(p.exerciseId, list);
  }
  return new Map([...out.entries()].sort((a, b) => (b[1].at(-1)?.finishedAt.getTime() ?? 0) - (a[1].at(-1)?.finishedAt.getTime() ?? 0)));
}


export class ProgressRepository {
  constructor(private readonly supabase: SupabaseClient) {}

  /**
   * `joinedAt` is when the membership started: the weeks shown begin there
   * (at most 12 back), so there are no empty weeks before the person joined.
   */
  async load(membershipId: string, now: Date = new Date(), joinedAt: Date | null = null): Promise<Result<Progress>> {
    if (!isGymId(membershipId)) return failed({ kind: 'not_found' });
    // The Saturday of the oldest of the 12 weeks, 3 hours early so Cairo's
    // midnight (UTC+2 or +3) is always inside; weeksFrom buckets by Cairo date.
    const since = new Date(new Date(`${startOfWeek(gymWeek(now) - WEEKS_SHOWN + 1)}T00:00:00Z`).getTime() - 3 * 3600_000).toISOString();
    return guard(async () => {
      const [summary, sessions, points] = await Promise.all([
        this.supabase
          .from('member_progress_summary')
          .select('level, best_level, streak_weeks, comeback, weeks_to_next, workouts_total, first_workout_at, last_workout_at')
          .eq('membership_id', membershipId)
          .maybeSingle<Record<string, unknown>>(),
        this.supabase
          .from('member_session_stats')
          .select('session_id, day_id, finished_at, duration_seconds, sets_done, sets_logged, planned_sets, skipped_exercise_ids, warmup_sets')
          .eq('membership_id', membershipId)
          .gte('finished_at', since)
          .order('finished_at', { ascending: false })
          .limit(MAX_WORKOUTS),
        this.supabase
          .from('member_exercise_progress')
          .select('session_id, exercise_id, finished_at, top_weight, reps_at_top, is_record, cardio_secs, cardio_meters, is_cardio, sets_done, rir_at_top, warmup_sets')
          .eq('membership_id', membershipId)
          .order('finished_at')
          .limit(MAX_POINTS),
      ]);
      const parsed = rows(unwrap(sessions), toWorkout).sort((a, b) => b.finishedAt.getTime() - a.finishedAt.getTime());
      const summ = toSummary(unwrap(summary));
      const earliest = parsed.at(-1)?.finishedAt ?? null;
      return {
        summary: summ,
        weeks: weeksFrom(parsed, now, firstShownWeek(now, joinedAt, summ?.firstWorkoutAt ?? null, earliest)),
        workouts: parsed.slice(0, WORKOUTS_SHOWN),
        recent: parsed,
        // Cardio points have no weight: every kg figure skips them (cardioSummary shows them).
        points: rows(unwrap(points), toPoint),
      };
    });
  }

  /** The newest point of each exercise, from the newest 500 results (the plan editor's "Last" line). */
  async lastTopSets(membershipId: string): Promise<Result<ReadonlyMap<string, ExercisePoint>>> {
    if (!isGymId(membershipId)) return failed({ kind: 'not_found' });
    return guard(async () => {
      const list = unwrap(
        await this.supabase
          .from('member_exercise_progress')
          .select('session_id, exercise_id, finished_at, top_weight, reps_at_top, is_record, cardio_secs, cardio_meters, is_cardio, sets_done, rir_at_top, warmup_sets')
          .eq('membership_id', membershipId)
          .order('finished_at', { ascending: false })
          .limit(MAX_LAST_POINTS),
      );
      const out = new Map<string, ExercisePoint>();
      // A bare set of a cardio exercise is not a "last time".
      for (const p of rows(list, toPoint)) if ((!p.isCardio || hasCardioValues(p)) && !out.has(p.exerciseId)) out.set(p.exerciseId, p);
      return out;
    });
  }

  /** Last workout of every member this person may see (the members list). */
  async lastWorkouts(gymId: string): Promise<Result<ReadonlyMap<string, LastWorkout>>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    return guard(async () => {
      const list = unwrap(await this.supabase.from('member_progress_summary').select('membership_id, workouts_total, last_workout_at').eq('gym_id', gymId).limit(2000));
      const out = new Map<string, LastWorkout>();
      for (const r of (list ?? []) as Record<string, unknown>[]) {
        const total = nonNeg(r.workouts_total);
        if (typeof r.membership_id === 'string' && isGymId(r.membership_id) && total !== null) out.set(r.membership_id, { lastWorkoutAt: date(r.last_workout_at), workoutsTotal: total });
      }
      return out;
    });
  }
}

/** The day id of a Move games round (the app's `WorkoutSession.moveDayId`):
 *  a camera push-up round, not a plan day. */
export const MOVE_DAY_ID = 'move';

/**
 * "Hasn't trained in 7+ days" (the members list): an active trainee whose last
 * workout is 7 or more days ago, or who joined 7 or more days ago and never
 * trained. Owners and captains are never in it.
 */
export function needsTraining(member: { readonly role: string; readonly status: string; readonly joinedAt: Date | null }, last: LastWorkout | undefined, now: Date): boolean {
  if (member.role !== 'trainee' || member.status !== 'active') return false;
  const since = daysSince(last?.lastWorkoutAt ?? null, now);
  if (since !== null) return since >= IDLE_DAYS;
  const joined = daysSince(member.joinedAt, now);
  return joined !== null && joined >= IDLE_DAYS;
}
