import { isGymExerciseId } from './catalog';
import { EMPTY_GYM_DATA, subSections, topSections, type GymSection, type GymSectionsData } from './gymSections';
import type { Muscle } from './types';

// Phase 1 of docs/designs/exercise_sections.md: the Exercises page and the
// plan editor's picker group the library by muscle, then by target. A fixed
// map (no backend); test/sections.test.ts fails when a library id has no place.

/** The order sections are shown in. "Written by you" (ex-…) always comes last. */
export const SECTION_ORDER: readonly Muscle[] = ['chest', 'back', 'shoulders', 'legs', 'arms', 'core', 'cardio'];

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
  | 'core_all'
  | 'cardio_all';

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
  cardio: [{ id: 'cardio_all', ids: ['treadmill', 'outdoor_run', 'outdoor_walk', 'stationary_bike', 'elliptical', 'rowing_machine', 'stair_climber', 'jump_rope'] }],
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

// ---------------------------------------------------------------------------
// Phase 2 (migration 0032): the gym's own sections and moves on top of the
// built-in ones. Pure: the page and the plan editor's picker both call it.
// ---------------------------------------------------------------------------

/** What heads a group of items inside a section. */
export type GroupHeading =
  | { readonly kind: 'none' } //                          a gym section's own exercises
  | { readonly kind: 'sub'; readonly sub: SubSection } //   a built-in target (Quads, Biceps…)
  | { readonly kind: 'gym'; readonly section: GymSection }; // a gym sub-section

export interface ArrangedGroup<T> {
  readonly key: string;
  readonly heading: GroupHeading;
  readonly items: readonly T[];
}

export type ArrangedKind = 'gym' | 'muscle' | 'own' | 'hidden';

export interface ArrangedSection<T> {
  /** Unique, stable: `gym-<uuid>`, a muscle name, `own` or `hidden`. */
  readonly key: string;
  readonly kind: ArrangedKind;
  readonly muscle?: Muscle;
  readonly gym?: GymSection;
  /** Shown with sub-headings when there is more than one (or a gym sub-section). */
  readonly groups: readonly ArrangedGroup<T>[];
  /** Every item of the section, in shown order. */
  readonly items: readonly T[];
}

export interface ArrangeOptions {
  /** Keep gym sections (and sub-sections) that hold nothing: the Exercises page does, when nothing is searched or filtered. */
  readonly keepEmptyGym?: boolean;
  /** `drop`: hidden exercises are left out (the plan editor's picker); default `section`: a last "Hidden" section. */
  readonly hidden?: 'section' | 'drop';
}

/**
 * The shown sections, in order: the gym's own (their order, sub-sections
 * inside, a section's own exercises first), the built-in muscle sections with
 * every library exercise the gym did not move or hide, "Written by you"
 * (plan-written, not moved), then "Hidden". Gym exercises sit in their
 * section; an archived one, or one whose section is unknown, is left out.
 * Without gym data (loading failed) it is the phase 1 grouping.
 */
export function arrangeForGym<T extends { readonly id: string }>(items: readonly T[], gymData: GymSectionsData | null, options: ArrangeOptions = {}): ArrangedSection<T>[] {
  const data = gymData ?? EMPTY_GYM_DATA;
  const sectionById = new Map(data.sections.map((s) => [s.id, s]));
  const placement = new Map(data.placements.map((p) => [p.exerciseId, p]));
  const gymExercise = new Map(data.exercises.map((e) => [e.id, e]));

  const inSection = new Map<string, { gym: { item: T; position: number }[]; moved: T[] }>();
  const bucket = (sectionId: string) => {
    let b = inSection.get(sectionId);
    if (!b) {
      b = { gym: [], moved: [] };
      inSection.set(sectionId, b);
    }
    return b;
  };
  const rest: T[] = [];
  const hidden: T[] = [];
  for (const item of items) {
    if (isGymExerciseId(item.id)) {
      const e = gymExercise.get(item.id);
      if (e && !e.archived && sectionById.has(e.sectionId)) bucket(e.sectionId).gym.push({ item, position: e.position });
      continue;
    }
    const p = placement.get(item.id);
    if (p?.hidden) hidden.push(item);
    else if (p?.sectionId && sectionById.has(p.sectionId)) bucket(p.sectionId).moved.push(item);
    else rest.push(item);
  }
  const itemsOf = (sectionId: string): T[] => {
    const b = inSection.get(sectionId);
    if (!b) return [];
    return [...[...b.gym].sort((x, y) => x.position - y.position).map((g) => g.item), ...b.moved];
  };

  const arranged: ArrangedSection<T>[] = [];
  const keepEmpty = options.keepEmptyGym === true;
  for (const top of topSections(data.sections)) {
    const groups: ArrangedGroup<T>[] = [];
    const direct = itemsOf(top.id);
    if (direct.length > 0) groups.push({ key: `gym-${top.id}`, heading: { kind: 'none' }, items: direct });
    for (const sub of subSections(data.sections, top.id)) {
      const list = itemsOf(sub.id);
      if (list.length > 0 || keepEmpty) groups.push({ key: `gym-${sub.id}`, heading: { kind: 'gym', section: sub }, items: list });
    }
    const all = groups.flatMap((g) => g.items);
    if (all.length > 0 || keepEmpty) arranged.push({ key: `gym-${top.id}`, kind: 'gym', gym: top, groups, items: all });
  }
  for (const sec of groupIntoSections(rest)) {
    if (sec.id === 'own') arranged.push({ key: 'own', kind: 'own', groups: [], items: sec.items });
    else arranged.push({ key: sec.id, kind: 'muscle', muscle: sec.id, groups: sec.groups.map((g) => ({ key: g.sub, heading: { kind: 'sub', sub: g.sub }, items: g.items })), items: sec.items });
  }
  if (hidden.length > 0 && options.hidden !== 'drop') arranged.push({ key: 'hidden', kind: 'hidden', groups: [], items: hidden });
  return arranged;
}
