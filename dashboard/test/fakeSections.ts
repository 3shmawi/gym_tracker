import { vi } from 'vitest';
import { ok } from '../src/core/result';
import { EMPTY_GYM_DATA, type GymExercise, type GymSection, type GymSectionsData, type GymSectionsRepository, type Placement } from '../src/exercises/gymSections';

/** A recording stand-in for GymSectionsRepository (migration 0032). `state.data` is what the next `load` answers. */
export function fakeSections(data: GymSectionsData = EMPTY_GYM_DATA, over: Record<string, unknown> = {}) {
  const state = { data };
  const done = () => Promise.resolve(ok(undefined));
  const repo = {
    load: vi.fn(() => Promise.resolve(ok(state.data))),
    addSection: vi.fn(done),
    renameSection: vi.fn(done),
    moveSection: vi.fn(done),
    deleteSection: vi.fn(done),
    addExercise: vi.fn(() => Promise.resolve(ok('gx_new0001'))),
    updateExercise: vi.fn(done),
    archiveExercise: vi.fn(done),
    deleteExercise: vi.fn(done),
    place: vi.fn(done),
    unplace: vi.fn(done),
    hide: vi.fn(done),
    ...over,
  };
  return { ...repo, state, repo: repo as unknown as GymSectionsRepository };
}

const uuid = (n: number) => `51000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
export const SEC = { warm: uuid(1), cardio: uuid(2), glutes: uuid(3), empty: uuid(4) } as const;

export const section = (id: string, parentId: string | null, en: string, ar: string, position: number): GymSection => ({ id, parentId, name: { ar, en }, position });
export const gymEx = (id: string, sectionId: string, en: string, over: Partial<GymExercise> = {}): GymExercise => ({ id, sectionId, name: { ar: `${en} ع`, en }, sets: 4, reps: 20, rest: 60, step: 1, unit: 'plate', position: 1, archived: false, ...over });
export const placement = (exerciseId: string, sectionId: string | null, hidden = false): Placement => ({ exerciseId, sectionId, hidden });

/** Warm-up (with a Cardio sub-section holding "Rowing machine"), Glutes, and an empty section. */
export function sampleData(): { sections: GymSection[]; exercises: GymExercise[]; placements: Placement[] } {
  return {
    sections: [section(SEC.warm, null, 'Warm-up', 'إحماء', 1), section(SEC.cardio, SEC.warm, 'Cardio', 'كارديو', 1), section(SEC.glutes, null, 'Glutes', 'مؤخرة', 2), section(SEC.empty, null, 'Empty one', 'فاضي', 3)],
    exercises: [gymEx('gx_rowing01', SEC.cardio, 'Rowing machine'), gymEx('gx_bridge01', SEC.glutes, 'Hip bridge', { position: 1 })],
    placements: [],
  };
}
