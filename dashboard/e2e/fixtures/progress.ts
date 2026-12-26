import type { FakeProgress } from './supabase';

// Ahmed's progress for the D5 tests: weeks, workouts and weights relative to
// today, so the "last 12 weeks" always contain them.
const now = new Date();
const sid = (n: number) => `c0000000-0000-4000-8000-00000000000${String(n)}`;
const day = (daysAgo: number) => new Date(now.getTime() - daysAgo * 86_400_000).toISOString();

export function ahmedProgress(): FakeProgress {
  return {
    summary: { level: 'intermediate', best_level: 'intermediate', streak_weeks: 5, comeback: false, weeks_to_next: 6, workouts_total: 38, first_workout_at: day(80), last_workout_at: day(1) },
    sessions: [
      { session_id: sid(1), day_id: 'day-1', finished_at: day(1), duration_seconds: 3120, sets_done: 18, sets_logged: 20, planned_sets: 21, skipped_exercise_ids: ['abs'] },
      { session_id: sid(2), day_id: 'day-gone', finished_at: day(9), duration_seconds: null, sets_done: 12, sets_logged: 12, planned_sets: null, skipped_exercise_ids: null },
      // Left open on the phone for 23 hours: shown as "Left open", never counted in minutes.
      { session_id: sid(4), day_id: 'day-2', finished_at: day(11), duration_seconds: 23 * 3600, sets_done: 9, sets_logged: 9, planned_sets: 9, skipped_exercise_ids: [] },
      { session_id: sid(5), day_id: 'day-1', finished_at: day(16), duration_seconds: 2900, sets_done: 20, sets_logged: 21, planned_sets: 21, skipped_exercise_ids: [] },
      { session_id: sid(3), day_id: 'day-1', finished_at: day(20), duration_seconds: 3300, sets_done: 19, sets_logged: 21, planned_sets: 21, skipped_exercise_ids: [] },
      { session_id: sid(6), day_id: 'day-2', finished_at: day(23), duration_seconds: 2700, sets_done: 9, sets_logged: 9, planned_sets: 9, skipped_exercise_ids: [] },
    ],
    points: [
      { session_id: 'c0000000-0000-4000-8000-000000000003', exercise_id: 'flat_db_press', finished_at: day(20), top_weight: 20, reps_at_top: 12, is_record: false },
      { session_id: 'c0000000-0000-4000-8000-000000000002', exercise_id: 'flat_db_press', finished_at: day(9), top_weight: 22.5, reps_at_top: 10, is_record: true },
      { session_id: 'c0000000-0000-4000-8000-000000000001', exercise_id: 'flat_db_press', finished_at: day(1), top_weight: 22.5, reps_at_top: 12, is_record: false },
      // Cardio: in its own section, never in the weight table.
      { session_id: 'c0000000-0000-4000-8000-000000000001', exercise_id: 'outdoor_run', finished_at: day(1), top_weight: 0, reps_at_top: 1, is_record: false, cardio_secs: 1780, cardio_meters: 5000, is_cardio: true, sets_done: 1 },
    ],
  };
}

/** Ahmed's progress with warm-ups and reps left (docs/designs/set_effort.md): extra keys only. */
export function ahmedEffort(): FakeProgress {
  const base = ahmedProgress();
  const extra: Record<string, unknown>[] = [{}, { rir_at_top: 5 }, { rir_at_top: 2, warmup_sets: 2 }];
  return {
    ...base,
    sessions: (base.sessions ?? []).map((row, i) => (i === 0 ? { ...row, warmup_sets: 2 } : i === 1 ? { ...row, warmup_sets: 1 } : row)),
    points: (base.points ?? []).map((row, i) => ({ ...row, ...extra[i] })),
  };
}
