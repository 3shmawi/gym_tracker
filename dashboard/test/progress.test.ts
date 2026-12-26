import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
/* eslint-disable @typescript-eslint/no-explicit-any, @typescript-eslint/no-unsafe-return */
import type { SupabaseClient } from '@supabase/supabase-js';
import { describe, expect, it } from 'vitest';
import { parsePath } from '../src/app/router';
import { byExercise, cardioSummary, daysSince, exerciseSummary, firstShownWeek, LEFT_OPEN_SECONDS, MOVE_DAY_ID, needsTraining, perWeek, ProgressRepository, recentRecords, recentStats, toPoint, toSummary, toWorkout, weeksFrom, type ExercisePoint, type Summary, type Workout } from '../src/progress/progress';
import { cairoDate, dateLabel, gymWeek, num, startOfWeek, weekLabel, weekOfStart } from '../src/progress/weeks';

const M = 'a0000000-0000-4000-8000-000000000001';
const GYM = 'b0000000-0000-4000-8000-000000000001';
const S1 = 'c0000000-0000-4000-8000-000000000001';

describe('the gym week (like the app and private.gym_week)', () => {
  it('Saturday 1 Jan 2000 is week 0; weeks run Saturday to Friday in Cairo', () => {
    expect(gymWeek(new Date('2000-01-01T00:00:00+02:00'))).toBe(0);
    expect(gymWeek(new Date('2000-01-07T23:59:00+02:00'))).toBe(0);
    expect(gymWeek(new Date('2000-01-08T00:00:00+02:00'))).toBe(1);
    // Friday 23:30 UTC is already Saturday in Cairo: the next week.
    const fri = gymWeek(new Date('2026-11-06T21:30:00Z'));
    expect(gymWeek(new Date('2026-11-06T23:30:00Z'))).toBe(fri + 1);
    expect(startOfWeek(fri + 1)).toBe('2026-11-07');
    expect(new Date(`${startOfWeek(fri + 1)}T00:00:00Z`).getUTCDay()).toBe(6);
  });

  it('reads week_start back; anything that is not a Saturday is refused', () => {
    expect(weekOfStart('2026-11-07')).toBe(gymWeek(new Date('2026-11-07T12:00:00+02:00')));
    for (const bad of ['2026-11-08', 'x', '2026-13-01', "2026-11-07' or 1=1", '']) expect(weekOfStart(bad), bad).toBeNull();
  });

  it('labels use Western digits in both languages', () => {
    const w = weekOfStart('2026-11-07') ?? 0;
    expect(weekLabel('en', w)).toBe('Sat 7 Nov – Fri 13 Nov');
    const ar = weekLabel('ar', w);
    expect(ar).toMatch(/7/);
    expect(ar).toMatch(/13/);
    expect(ar).not.toMatch(/[٠-٩]/);
    expect(num('ar', 1234.56, 1)).toBe('1,234.6');
    expect(dateLabel('ar', new Date('2026-11-07T10:00:00Z'))).not.toMatch(/[٠-٩]/);
  });
});

describe('view rows (nulls included)', () => {
  it('member_progress_summary', () => {
    const row = { level: 'intermediate', best_level: 'pro', streak_weeks: 2, comeback: true, weeks_to_next: 3, workouts_total: 38, first_workout_at: '2026-09-01T10:00:00Z', last_workout_at: '2026-11-10T10:00:00Z' };
    expect(toSummary(row)).toMatchObject({ level: 'intermediate', bestLevel: 'pro', comeback: true, weeksToNext: 3, workoutsTotal: 38 });
    expect(toSummary({ ...row, weeks_to_next: null })?.weeksToNext).toBeNull();
    expect(toSummary({ ...row, first_workout_at: null, last_workout_at: null, workouts_total: 0 })).toMatchObject({ firstWorkoutAt: null, lastWorkoutAt: null, workoutsTotal: 0 });
    expect(toSummary({ ...row, level: 'god' })).toBeNull();
    expect(toSummary({ ...row, streak_weeks: -1 })).toBeNull();
    expect(toSummary({ ...row, comeback: 'yes' })).toBeNull();
    expect(toSummary(null)).toBeNull();
  });

  it('member_session_stats: old workouts have no duration; a removed day has no plan', () => {
    const row = { session_id: S1, day_id: 'day-1', finished_at: '2026-11-10T10:00:00Z', duration_seconds: 3120, sets_done: 18, sets_logged: 20, planned_sets: 21, skipped_exercise_ids: ['abs', '<script>', 'x y'] };
    expect(toWorkout(row)).toMatchObject({ durationSeconds: 3120, setsDone: 18, plannedSets: 21, skippedExerciseIds: ['abs'] });
    expect(toWorkout({ ...row, duration_seconds: null, planned_sets: null, skipped_exercise_ids: null, day_id: '../x' })).toMatchObject({ durationSeconds: null, plannedSets: null, skippedExerciseIds: null, dayId: null });
    expect(toWorkout({ ...row, duration_seconds: 999_999 })?.durationSeconds).toBeNull();
    // Left open: more than 4 hours is kept but marked; more than 24 hours is unknown.
    expect(toWorkout({ ...row, duration_seconds: LEFT_OPEN_SECONDS })).toMatchObject({ durationSeconds: LEFT_OPEN_SECONDS, leftOpen: false });
    expect(toWorkout({ ...row, duration_seconds: LEFT_OPEN_SECONDS + 1 })).toMatchObject({ durationSeconds: LEFT_OPEN_SECONDS + 1, leftOpen: true });
    expect(toWorkout({ ...row, duration_seconds: 779 * 60 })).toMatchObject({ leftOpen: true });
    expect(toWorkout({ ...row, duration_seconds: 86_401 })).toMatchObject({ durationSeconds: null, leftOpen: false });
    expect(toWorkout({ ...row, finished_at: 'nope' })).toBeNull();
  });

  it('member_exercise_progress: numeric weight as number or string', () => {
    const row = { session_id: S1, exercise_id: 'flat_db_press', finished_at: '2026-11-10T10:00:00Z', top_weight: 22.5, reps_at_top: 10, is_record: true };
    expect(toPoint(row)).toMatchObject({ topWeight: 22.5, isRecord: true });
    expect(toPoint({ ...row, top_weight: '22.50' })?.topWeight).toBe(22.5);
    expect(toPoint({ ...row, top_weight: 'NaN' })).toBeNull();
    expect(toPoint({ ...row, top_weight: -1 })).toBeNull();
    expect(toPoint({ ...row, exercise_id: '<img>' })).toBeNull();
    expect(toPoint({ ...row, is_record: 'true' })?.isRecord).toBe(false);
  });

  it('member_exercise_progress: the cardio columns; missing or bad values', () => {
    const row = { session_id: S1, exercise_id: 'outdoor_run', finished_at: '2026-11-10T10:00:00Z', top_weight: 0, reps_at_top: 1, is_record: false };
    // A row without the columns (an older fixture) is not cardio.
    expect(toPoint(row)).toMatchObject({ isCardio: false, cardioSecs: null, cardioMeters: null });
    expect(toPoint({ ...row, cardio_secs: 1780, cardio_meters: 5000, is_cardio: true })).toMatchObject({ isCardio: true, cardioSecs: 1780, cardioMeters: 5000 });
    for (const bad of ['5', -1, 0, 1.5, 10_000_000, null]) {
      expect(toPoint({ ...row, cardio_secs: bad, cardio_meters: bad, is_cardio: 'true' })).toMatchObject({ isCardio: false, cardioSecs: null, cardioMeters: null });
    }
  });
});

describe('chart data', () => {
  const now = new Date('2026-11-11T10:00:00Z');
  const w = (finished: string, over: Partial<Workout> = {}): Workout => ({ id: finished, dayId: 'day-1', finishedAt: new Date(finished), durationSeconds: 3000, leftOpen: false, setsDone: 10, setsLogged: 10, plannedSets: 12, skippedExerciseIds: [], warmupSets: 0, ...over });

  it('derives the weeks from the workouts, zero where there is none, oldest first', () => {
    const thisWeek = gymWeek(now);
    const weeks = weeksFrom([w('2026-11-10T10:00:00Z')], now, thisWeek - 2);
    expect(weeks.map((x) => x.week)).toEqual([thisWeek - 2, thisWeek - 1, thisWeek]);
    expect(weeks[0]).toMatchObject({ workouts: 0, trainingDays: 0, setsDone: 0, plannedSets: null, minutes: null, leftOpen: 0, activeWeek: false });
    expect(weeks[2]).toMatchObject({ workouts: 1, trainingDays: 1, setsDone: 10, plannedSets: 12, minutes: 50 });
  });

  it('counts a workout in the week of its Cairo date (Friday 23:30 in Cairo vs Saturday 00:30)', () => {
    // 2026-11-06 is a Friday; Cairo is UTC+2 in November.
    const fri = w('2026-11-06T21:30:00Z'); // Cairo: Fri 23:30
    const sat = w('2026-11-06T22:30:00Z'); // Cairo: Sat 00:30, the next week
    const satLater = w('2026-11-07T08:00:00Z'); // Cairo: Sat 10:00, the same day as `sat`
    expect(cairoDate(fri.finishedAt)).toBe('2026-11-06');
    expect(cairoDate(sat.finishedAt)).toBe('2026-11-07');
    const week = gymWeek(sat.finishedAt);
    const weeks = weeksFrom([fri, sat, satLater], new Date('2026-11-09T10:00:00Z'), week - 1);
    expect(weeks).toHaveLength(2);
    expect(weeks[0]).toMatchObject({ week: week - 1, workouts: 1, trainingDays: 1 });
    expect(weeks[1]).toMatchObject({ week, workouts: 2, trainingDays: 1 });
  });

  it('leaves workouts left open (more than 4 hours) out of the minutes, and tells how many', () => {
    const list = [w('2026-11-10T10:00:00Z', { durationSeconds: 1800 }), w('2026-11-10T12:00:00Z', { durationSeconds: 779 * 60, leftOpen: true }), w('2026-11-11T08:00:00Z', { durationSeconds: LEFT_OPEN_SECONDS, leftOpen: false })];
    const week = weeksFrom(list, now, gymWeek(now)).at(-1);
    expect(week).toMatchObject({ workouts: 3, leftOpen: 1, minutes: Math.round((1800 + LEFT_OPEN_SECONDS) / 60), activeWeek: true });
    // Only left-open ones: no minutes known.
    expect(weeksFrom([w('2026-11-10T10:00:00Z', { durationSeconds: 1395 * 60, leftOpen: true })], now, gymWeek(now)).at(-1)).toMatchObject({ minutes: null, leftOpen: 1 });
  });

  it('planned sets: the sum of the known ones, null when none is known; 2 workouts are not an active week', () => {
    const list = [w('2026-11-10T10:00:00Z', { plannedSets: null, setsDone: 5 }), w('2026-11-11T10:00:00Z', { plannedSets: 12 })];
    expect(weeksFrom(list, now, gymWeek(now)).at(-1)).toMatchObject({ plannedSets: 12, setsDone: 15, activeWeek: false });
    expect(weeksFrom([list[0] as Workout], now, gymWeek(now)).at(-1)?.plannedSets).toBeNull();
    expect(weeksFrom([w('2026-11-10T10:00:00Z', { durationSeconds: null })], now, gymWeek(now)).at(-1)?.minutes).toBeNull();
  });

  it('the first week shown is the joining week, never before, and 12 weeks back at most', () => {
    const thisWeek = gymWeek(now);
    const joined = new Date(now.getTime() - 20 * 86_400_000);
    expect(firstShownWeek(now, joined, null)).toBe(gymWeek(joined));
    expect(thisWeek - firstShownWeek(now, joined, null)).toBeLessThan(5);
    expect(firstShownWeek(now, new Date('2024-01-01T00:00:00Z'), null)).toBe(thisWeek - 11);
    // No joined_at: the first workout. Neither: 12 weeks.
    expect(firstShownWeek(now, null, joined)).toBe(gymWeek(joined));
    expect(firstShownWeek(now, null, null)).toBe(thisWeek - 11);
    // A workout from before the joining date still shows its week.
    expect(firstShownWeek(now, joined, null, new Date(joined.getTime() - 14 * 86_400_000))).toBe(gymWeek(joined) - 2);
    // Joined this week: one row.
    expect(weeksFrom([], now, firstShownWeek(now, now, null))).toHaveLength(1);
  });

  it('the last 4 weeks against the 4 before, average length without left-open ones, sets percent', () => {
    const thisWeek = gymWeek(now);
    const at = (weeksAgo: number) => new Date(now.getTime() - weeksAgo * 7 * 86_400_000).toISOString();
    const list = [
      w(at(0)), w(at(1), { durationSeconds: 2400 }), w(at(2), { durationSeconds: 20 * 3600, leftOpen: true }), w(at(3), { plannedSets: null }),
      w(at(4)), w(at(5)), w(at(9)),
    ];
    expect(gymWeek(new Date(at(4)))).toBe(thisWeek - 4);
    const r = recentStats(list, now);
    expect(r).toMatchObject({ workouts: 4, before: 2, avgMinutes: Math.round((3000 + 2400 + 3000) / 3 / 60) });
    // 3 workouts know their plan: 30 done of 36 planned.
    expect(r.setsPercent).toBe(83);
    expect(recentStats([], now)).toEqual({ workouts: 0, before: 0, avgMinutes: null, setsPercent: null });
    expect(recentStats([w(at(0), { plannedSets: null, durationSeconds: null })], now)).toMatchObject({ avgMinutes: null, setsPercent: null });
  });

  it('records of the last 30 days and days since the last workout (Cairo dates)', () => {
    const p = (daysAgo: number, isRecord: boolean): ExercisePoint => ({ sessionId: 's', exerciseId: 'a', finishedAt: new Date(now.getTime() - daysAgo * 86_400_000), topWeight: 10, repsAtTop: 10, isRecord, cardioSecs: null, cardioMeters: null, isCardio: false, rounds: null, rirAtTop: null, warmupSets: 0 });
    expect(recentRecords([p(1, true), p(29, true), p(31, true), p(2, false)], now)).toBe(2);
    expect(daysSince(null, now)).toBeNull();
    expect(daysSince(now, now)).toBe(0);
    expect(daysSince(new Date('2026-11-10T21:30:00Z'), new Date('2026-11-11T10:00:00Z'))).toBe(1); // Cairo: 23:30 on the 10th
    expect(daysSince(new Date('2026-11-10T22:30:00Z'), new Date('2026-11-11T10:00:00Z'))).toBe(0); // Cairo: 00:30 on the 11th
  });

  it('summarises each exercise: first, latest, best, change, last date, records', () => {
    const p = (ex: string, day: number, weight: number, isRecord = false): ExercisePoint => ({ sessionId: `s${String(day)}${ex}`, exerciseId: ex, finishedAt: new Date(Date.UTC(2026, 10, day)), topWeight: weight, repsAtTop: 10, isRecord, cardioSecs: null, cardioMeters: null, isCardio: false, rounds: null, rirAtTop: null, warmupSets: 0 });
    const rows = exerciseSummary([p('a', 1, 20), p('a', 8, 25, true), p('a', 15, 22.5), p('b', 20, 40), p('c', 3, 0), p('c', 4, 5)]);
    expect(rows.map((r) => r.exerciseId)).toEqual(['b', 'a', 'c']);
    expect(rows[1]).toMatchObject({ first: 20, latest: 22.5, best: 25, change: 2.5, changePercent: 12.5, records: 1 });
    expect(rows[1]?.lastAt).toEqual(new Date(Date.UTC(2026, 10, 15)));
    expect(rows[0]).toMatchObject({ change: null, changePercent: null, best: 40 });
    // A first weight of 0 has no percentage; a drop is negative.
    expect(rows[2]).toMatchObject({ change: 5, changePercent: null });
    expect(exerciseSummary([p('x', 1, 30), p('x', 2, 27.5)])[0]).toMatchObject({ change: -2.5, changePercent: -8.3 });
    expect(exerciseSummary([])).toEqual([]);
  });

  it('who needs training: active trainees a week or more since their last workout, or since joining', () => {
    const day = 86_400_000;
    const ago = (n: number) => new Date(now.getTime() - n * day);
    const trainee = (joined: number | null, status = 'active', role = 'trainee') => ({ role, status, joinedAt: joined === null ? null : ago(joined) });
    const last = (n: number | null) => ({ lastWorkoutAt: n === null ? null : ago(n), workoutsTotal: n === null ? 0 : 5 });
    expect(needsTraining(trainee(60), last(7), now)).toBe(true);
    expect(needsTraining(trainee(60), last(6), now)).toBe(false);
    expect(needsTraining(trainee(60), last(1), now)).toBe(false);
    // Never trained: only once they have been a member for a week.
    expect(needsTraining(trainee(7), undefined, now)).toBe(true);
    expect(needsTraining(trainee(7), last(null), now)).toBe(true);
    expect(needsTraining(trainee(3), last(null), now)).toBe(false);
    expect(needsTraining(trainee(null), last(null), now)).toBe(false);
    // Not trainees, not active.
    expect(needsTraining(trainee(60, 'active', 'owner'), last(30), now)).toBe(false);
    expect(needsTraining(trainee(60, 'active', 'captain'), last(null), now)).toBe(false);
    expect(needsTraining(trainee(60, 'pending'), last(30), now)).toBe(false);
    expect(needsTraining(trainee(60, 'ended'), last(30), now)).toBe(false);
  });

  it('a week average since the first workout', () => {
    const s: Summary = { level: 'beginner', bestLevel: 'beginner', streakWeeks: 0, comeback: false, weeksToNext: 4, workoutsTotal: 10, firstWorkoutAt: new Date(now.getTime() - 27 * 86_400_000), lastWorkoutAt: now };
    expect(perWeek(s, now)).toBeCloseTo(10 / (gymWeek(now) - gymWeek(s.firstWorkoutAt ?? now) + 1), 1);
    expect(perWeek({ ...s, workoutsTotal: 0 }, now)).toBeNull();
  });

  it('groups exercise points oldest first, most recent exercise first', () => {
    const p = (ex: string, day: number, w: number) => ({ sessionId: `s${day}`, exerciseId: ex, finishedAt: new Date(Date.UTC(2026, 10, day)), topWeight: w, repsAtTop: 10, isRecord: false, cardioSecs: null, cardioMeters: null, isCardio: false, rounds: null, rirAtTop: null, warmupSets: 0 });
    const map = byExercise([p('a', 3, 20), p('b', 5, 40), p('a', 1, 18)]);
    expect([...map.keys()]).toEqual(['b', 'a']);
    expect(map.get('a')?.map((x) => x.topWeight)).toEqual([18, 20]);
  });
});

interface Call { table: string; columns?: string; filters: [string, string, unknown][] }
function fake(answer: (c: Call) => unknown) {
  const calls: Call[] = [];
  const builder = (call: Call): any => {
    const b: any = {
      select: (c: string) => ((call.columns = c), b),
      eq: (c: string, v: unknown) => (call.filters.push(['eq', c, v]), b),
      gte: (c: string, v: unknown) => (call.filters.push(['gte', c, v]), b),
      order: () => b,
      limit: () => b,
      maybeSingle: () => b,
      then: (resolve: (v: unknown) => void) => {
        calls.push(call);
        resolve({ data: answer(call), error: null });
      },
    };
    return b;
  };
  return { client: { from: (table: string) => builder({ table, filters: [] }) } as unknown as SupabaseClient, calls };
}

describe('ProgressRepository', () => {
  it('reads three views for one membership with explicit columns; weeks come from the workouts', async () => {
    const { client, calls } = fake((c) => (c.table === 'member_progress_summary' ? null : []));
    const r = await new ProgressRepository(client).load(M, new Date('2026-11-11T10:00:00Z'));
    expect(r).toMatchObject({ ok: true, value: { summary: null, workouts: [], recent: [], points: [] } });
    // No joined_at and no workout: the full 12 weeks, zeros.
    expect(r.ok && r.value.weeks).toHaveLength(12);
    expect(calls.map((c) => c.table).sort()).toEqual(['member_exercise_progress', 'member_progress_summary', 'member_session_stats']);
    for (const c of calls) {
      expect(c.filters).toContainEqual(['eq', 'membership_id', M]);
      expect(c.columns).not.toContain('*');
    }
    // The workouts of the last 12 gym weeks: from (a little before) the Saturday of the oldest one.
    const since = calls.find((c) => c.table === 'member_session_stats')?.filters.find((f) => f[1] === 'finished_at');
    expect(since?.[0]).toBe('gte');
    const from = new Date(String(since?.[2])).getTime();
    const saturday = new Date(`${startOfWeek(gymWeek(new Date('2026-11-11T10:00:00Z')) - 11)}T00:00:00Z`).getTime();
    expect(saturday - from).toBeLessThanOrEqual(3 * 3600_000);
    expect(saturday - from).toBeGreaterThanOrEqual(0);
    expect(calls.find((c) => c.table === 'member_session_stats')?.columns).toContain('skipped_exercise_ids');
  });

  it('keeps cardio points, and every weight figure leaves them out', async () => {
    const point = (exercise: string, extra: Record<string, unknown>) => ({ session_id: S1, exercise_id: exercise, finished_at: '2026-11-10T10:00:00Z', top_weight: 0, reps_at_top: 1, is_record: false, ...extra });
    const session = { session_id: S1, day_id: 'day-1', finished_at: '2026-11-10T10:00:00Z', duration_seconds: 1800, sets_done: 2, sets_logged: 2, planned_sets: 2, skipped_exercise_ids: [] };
    const { client, calls } = fake((c) => {
      if (c.table === 'member_session_stats') return [session];
      if (c.table !== 'member_exercise_progress') return null;
      return [point('outdoor_run', { cardio_secs: 1780, cardio_meters: 5000, is_cardio: true }), point('flat_db_press', { top_weight: 20, reps_at_top: 10, cardio_secs: null, cardio_meters: null, is_cardio: false })];
    });
    const r = await new ProgressRepository(client).load(M, new Date('2026-11-11T10:00:00Z'));
    expect(r.ok && r.value.points.map((p) => p.exerciseId)).toEqual(['outdoor_run', 'flat_db_press']);
    expect(r.ok && exerciseSummary(r.value.points).map((x) => x.exerciseId)).toEqual(['flat_db_press']);
    expect(r.ok && r.value.workouts[0]?.setsDone).toBe(2);
    expect(calls.find((c) => c.table === 'member_exercise_progress')?.columns).toContain('cardio_secs, cardio_meters, is_cardio');
  });

  it('weeks start at the joining week; the recent list is the first 10 of the same query', async () => {
    const now = new Date('2026-11-11T10:00:00Z');
    const rowsOf = Array.from({ length: 14 }, (_, i) => ({ session_id: `${S1.slice(0, -2)}${String(10 + i)}`, day_id: 'day-1', finished_at: new Date(now.getTime() - (i + 1) * 86_400_000).toISOString(), duration_seconds: i === 1 ? 23 * 3600 : 3000, sets_done: 10, sets_logged: 10, planned_sets: 12, skipped_exercise_ids: [] }));
    const { client } = fake((c) => (c.table === 'member_session_stats' ? rowsOf : c.table === 'member_progress_summary' ? null : []));
    const joined = new Date('2026-10-28T10:00:00Z');
    const r = await new ProgressRepository(client).load(M, now, joined);
    expect(r.ok).toBe(true);
    if (!r.ok) return;
    expect(r.value.weeks[0]?.week).toBe(gymWeek(joined));
    expect(r.value.weeks.at(-1)?.week).toBe(gymWeek(now));
    expect(r.value.workouts).toHaveLength(10);
    expect(r.value.recent).toHaveLength(14);
    expect(r.value.workouts[1]?.leftOpen).toBe(true);
    expect(r.value.weeks.reduce((a, x) => a + x.workouts, 0)).toBe(14);
  });

  it('a crafted id never reaches the server', async () => {
    const { client, calls } = fake(() => []);
    expect((await new ProgressRepository(client).load("x' or 1=1")).ok).toBe(false);
    expect((await new ProgressRepository(client).lastWorkouts('../gyms')).ok).toBe(false);
    expect(calls).toHaveLength(0);
  });

  it('last workouts for the members list: valid rows only', async () => {
    const { client } = fake(() => [{ membership_id: M, workouts_total: 3, last_workout_at: '2026-11-10T10:00:00Z' }, { membership_id: 'x', workouts_total: 1 }]);
    const r = await new ProgressRepository(client).lastWorkouts(GYM);
    expect(r.ok && [...r.value.keys()]).toEqual([M]);
  });

  it('routes: the settings page needs a UUID gym id', () => {
    expect(parsePath(`/g/${GYM}/settings`)).toEqual({ name: 'settings', gymId: GYM });
    expect(parsePath('/g/x/settings').name).toBe('not_found');
  });
});

describe('Move games rounds', () => {
  it('use the same day id as the app', () => {
    const dart = readFileSync(resolve(process.cwd(), '../lib/features/workout/domain/entities/workout_session.dart'), 'utf8');
    expect(dart).toContain(`static const moveDayId = '${MOVE_DAY_ID}';`);
  });
});

describe('lastTopSets (the plan editor\'s "Last" line)', () => {
  function client(data: unknown, error: unknown = null) {
    const calls: unknown[][] = [];
    const b: any = new Proxy({}, {
      get: (_t, name: string) =>
        name === 'then'
          ? (resolve: (v: unknown) => void) => { resolve({ data, error }); }
          : (...args: unknown[]) => (calls.push([name, ...args]), b),
    });
    return { client: { from: (table: string) => (calls.push(['from', table]), b) } as unknown as SupabaseClient, calls };
  }
  const row = (exercise: string, day: number, weight: unknown) => ({ session_id: S1, exercise_id: exercise, finished_at: `2026-11-${String(day).padStart(2, '0')}T10:00:00Z`, top_weight: weight, reps_at_top: 5, is_record: false });

  it('gives cardio its newest result; a bare set is not one', async () => {
    const { client: c, calls } = client([{ ...row('run', 10, 20), cardio_secs: null, cardio_meters: null, is_cardio: true }, { ...row('run', 9, 0), cardio_secs: 1780, cardio_meters: 5000, is_cardio: true }, row('a', 8, 100)]);
    const r = await new ProgressRepository(c).lastTopSets(M);
    expect(r.ok && [...r.value].map(([id, p]) => [id, p.cardioSecs])).toEqual([['run', 1780], ['a', null]]);
    expect(String(calls.find(([name]) => name === 'select')?.[1])).toContain('cardio_secs, cardio_meters, is_cardio');
  });

  it('keeps the newest point of each exercise, from the newest 500 rows; bad rows are dropped', async () => {
    const { client: c, calls } = client([row('a', 9, 'heavy'), row('a', 8, 100), row('b', 7, 40), row('a', 1, 90), row('../x', 6, 1)]);
    const r = await new ProgressRepository(c).lastTopSets(M);
    expect(r.ok && [...r.value].map(([id, p]) => [id, p.topWeight])).toEqual([['a', 100], ['b', 40]]);
    expect(calls).toContainEqual(['from', 'member_exercise_progress']);
    expect(calls).toContainEqual(['eq', 'membership_id', M]);
    expect(calls).toContainEqual(['order', 'finished_at', { ascending: false }]);
    expect(calls).toContainEqual(['limit', 500]);
  });

  it('a failure is a failed result; a crafted id never reaches the server', async () => {
    expect((await new ProgressRepository(client(null, { code: '42501', message: 'no' }).client).lastTopSets(M)).ok).toBe(false);
    const crafted = client([]);
    expect((await new ProgressRepository(crafted.client).lastTopSets("x' or 1=1")).ok).toBe(false);
    expect(crafted.calls).toEqual([]);
  });
});

describe('cardio beside weights', () => {
  const p = (exerciseId: string, day: number, over: Partial<ExercisePoint> = {}): ExercisePoint => ({ sessionId: `s${String(day)}`, exerciseId, finishedAt: new Date(Date.UTC(2026, 10, day)), topWeight: 0, repsAtTop: 1, isRecord: false, cardioSecs: null, cardioMeters: null, isCardio: true, rounds: 1, rirAtTop: null, warmupSets: 0, ...over });
  const bare = p('run', 9, { topWeight: 40, isRecord: true });
  const points = [p('run', 1, { cardioMeters: 5000, cardioSecs: 1900 }), p('run', 2, { cardioMeters: 5000, cardioSecs: 1780 }), p('run', 3, { cardioMeters: 5000 }), p('run', 4, { cardioSecs: 4000 }), bare, p('rope', 5, { cardioSecs: 300 }), p('rope', 6, { cardioSecs: 420 }), p('press', 7, { isCardio: false, topWeight: 20, isRecord: true })];

  it('every weight figure leaves cardio out, bare sets too', () => {
    expect(exerciseSummary(points).map((r) => r.exerciseId)).toEqual(['press']);
    expect(recentRecords(points, new Date(Date.UTC(2026, 10, 10)))).toBe(1);
  });

  it('the latest workout, and the best round: longest distance, then shorter time; else longest time', () => {
    const [run, rope] = cardioSummary(points);
    expect(run).toMatchObject({ exerciseId: 'run', latest: bare, workouts: 5, best: { cardioMeters: 5000, cardioSecs: 1780 } });
    expect(rope?.best?.cardioSecs).toBe(420);
    expect(cardioSummary([bare])[0]?.best).toBeNull();
  });

  it('reads the rounds of a workout', () => {
    const row = { session_id: 's', exercise_id: 'run', finished_at: '2026-11-01T10:00:00Z', top_weight: 0, reps_at_top: 1, sets_done: 3 };
    expect(toPoint(row)?.rounds).toBe(3);
    expect(toPoint({ ...row, sets_done: 'x' })?.rounds).toBeNull();
  });
});
