import type { Muscle } from './types';

// Phase 1 of docs/designs/exercise_sections.md: the Exercises page and the
// plan editor's picker group the library by muscle, then by target. A fixed
// map (no backend); test/sections.test.ts fails when a library id has no place.

/** The order sections are shown in. "Written by you" (ex-…) always comes last. */
export const SECTION_ORDER: readonly Muscle[] = ['chest', 'back', 'shoulders', 'legs', 'arms', 'core'];

export type SubSection =
  | 'chest_upper'
  | 'chest_middle'
  | 'chest_flies'
  | 'back_width'
  | 'back_thickness'
  | 'shoulders_front'
  | 'shoulders_side'
  | 'shoulders_rear'
  | 'shoulders_traps'
  | 'legs_quads'
  | 'legs_hamstrings'
  | 'legs_calves'
  | 'arms_biceps'
  | 'arms_triceps'
  | 'arms_forearms'
  | 'core_all';

/** Sub-sections of each section, in order, with their library ids in order. */
export const SUB_SECTIONS: Readonly<Record<Muscle, readonly { readonly id: SubSection; readonly ids: readonly string[] }[]>> = {
  chest: [
    { id: 'chest_upper', ids: ['incline_machine_press', 'incline_barbell_press', 'incline_db_press'] },
    { id: 'chest_middle', ids: ['flat_barbell_press', 'flat_db_press', 'flat_machine_press', 'push_ups'] },
    { id: 'chest_flies', ids: ['pec_deck', 'high_cable_crossover'] },
  ],
  back: [
    { id: 'back_width', ids: ['wide_lat_pulldown', 'lat_pulldown_machine', 'pull_ups', 'straight_arm_pulldown'] },
    { id: 'back_thickness', ids: ['barbell_row', 'close_grip_row', 'alternating_cable_row', 'wide_t_bar_row', 'hammer_close_grip_row'] },
  ],
  shoulders: [
    { id: 'shoulders_front', ids: ['db_shoulder_press', 'machine_shoulder_press', 'db_front_raise'] },
    { id: 'shoulders_side', ids: ['db_lateral_raise'] },
    { id: 'shoulders_rear', ids: ['reverse_pec_deck', 'face_pull'] },
    { id: 'shoulders_traps', ids: ['db_shrug', 'smith_shrug'] },
  ],
  legs: [
    { id: 'legs_quads', ids: ['barbell_squat', 'leg_press', 'db_lunge', 'leg_extension'] },
    { id: 'legs_hamstrings', ids: ['leg_curl'] },
    { id: 'legs_calves', ids: ['machine_calf_raise'] },
  ],
  arms: [
    { id: 'arms_biceps', ids: ['alternating_db_curl', 'hammer_curl', 'cable_bar_curl', 'preacher_curl'] },
    { id: 'arms_triceps', ids: ['rope_pushdown', 'cable_kickback', 'db_overhead_extension'] },
    { id: 'arms_forearms', ids: ['barbell_wrist_curl', 'reverse_wrist_curl'] },
  ],
  core: [{ id: 'core_all', ids: ['abs', 'plank'] }],
};

export type SectionId = Muscle | 'own';

export interface Group<T> {
  readonly sub: SubSection;
  readonly items: readonly T[];
}

export interface Section<T> {
  readonly id: SectionId;
  /** Empty for "own"; one group means no sub-heading is shown. */
  readonly groups: readonly Group<T>[];
  /** Every item of the section, in shown order. */
  readonly items: readonly T[];
}

const PLACE = new Map<string, { muscle: Muscle; sub: SubSection; index: number }>();
let order = 0;
for (const muscle of SECTION_ORDER) {
  for (const g of SUB_SECTIONS[muscle]) {
    for (const id of g.ids) PLACE.set(id, { muscle, sub: g.id, index: order++ });
  }
}

/** Where a library id sits, or undefined (an ex-… id, or a library id missing from the map). */
export function placeOf(id: string): { readonly muscle: Muscle; readonly sub: SubSection } | undefined {
  return PLACE.get(id);
}

/**
 * Splits items into the fixed sections, in order, hiding empty ones.
 * Items with no place (written into plans, or unmapped) go to "own", last, in the order given.
 */
export function groupIntoSections<T extends { readonly id: string }>(items: readonly T[]): Section<T>[] {
  const byMuscle = new Map<Muscle, T[]>();
  const own: T[] = [];
  for (const item of items) {
    const p = PLACE.get(item.id);
    if (!p) {
      own.push(item);
      continue;
    }
    const list = byMuscle.get(p.muscle) ?? [];
    list.push(item);
    byMuscle.set(p.muscle, list);
  }
  const sections: Section<T>[] = [];
  for (const muscle of SECTION_ORDER) {
    const list = byMuscle.get(muscle);
    if (!list || list.length === 0) continue;
    list.sort((a, b) => (PLACE.get(a.id)?.index ?? 0) - (PLACE.get(b.id)?.index ?? 0));
    const groups: Group<T>[] = [];
    for (const g of SUB_SECTIONS[muscle]) {
      const inGroup = list.filter((i) => PLACE.get(i.id)?.sub === g.id);
      if (inGroup.length > 0) groups.push({ sub: g.id, items: inGroup });
    }
    sections.push({ id: muscle, groups, items: list });
  }
  if (own.length > 0) sections.push({ id: 'own', groups: [], items: own });
  return sections;
}
