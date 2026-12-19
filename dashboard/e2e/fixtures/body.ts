import type { FakeBody } from './supabase';

// Ahmed's body measurements for the body progress tests (migration 0055), relative to today so
// the "3 months" range always holds them: three of his own and one the gym added.
const now = new Date();
const bid = (n: number) => `dddddddd-0000-4000-8000-00000000000${String(n)}`;
const day = (daysAgo: number) => new Date(now.getTime() - daysAgo * 86_400_000).toISOString();

export const BODY_ENTRY_GYM = bid(4);
export const BODY_ENTRY_SELF = bid(2);

export function ahmedBody(over: Partial<FakeBody> = {}): FakeBody {
  return {
    shared: true,
    photos: false,
    entries: [
      { id: bid(1), measured_at: day(60), kind: 'manual', source: 'self', weight_kg: 86.4, waist_cm: 94 },
      { id: bid(2), measured_at: day(30), kind: 'manual', source: 'self', weight_kg: 84.2, body_fat_pct: 21.5 },
      { id: bid(3), measured_at: day(10), kind: 'manual', source: 'self', weight_kg: 82.9, note: 'After a trip' },
      { id: bid(4), measured_at: day(2), kind: 'inbody', source: 'gym', weight_kg: 81, body_fat_pct: 19.8, muscle_kg: 35.2, bmr_kcal: 1790, inbody_score: 72, note: 'InBody at the desk' },
    ],
    photoRows: [
      { id: 'ffffffff-0000-4000-8000-000000000001', entry_id: bid(4), pose: 'front' },
      { id: 'ffffffff-0000-4000-8000-000000000002', entry_id: bid(4), pose: 'side' },
    ],
    ...over,
  };
}
