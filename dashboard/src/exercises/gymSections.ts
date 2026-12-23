import type { SupabaseClient } from '@supabase/supabase-js';
import { CodedError } from '../core/failure';
import { failed, guard, unwrap, type Result } from '../core/result';
import { isGymId } from '../gyms/gyms';
import { cleanPlanName, LIMITS, nameFrom, nameLength, type PlanName, type StrengthUnit } from '../plans/model';
import { isGymExerciseId } from './catalog';
import { isExerciseId } from './media';
import type { ExerciseLike } from './types';

// A gym's own sections, exercises and placements (migration 0032, design
// docs/designs/exercise_sections.md "Phase 2 spec"):
// - gym_exercise_sections: two levels (a section, a sub-section), at most 50;
// - gym_exercises: gx_ ids, targets as the plan's limits, archived or
//   deleted (0033: its media go with it), at most 500 (archived included);
// - gym_exercise_placement: a library or ex-… exercise moved into a section
//   and/or hidden, at most 1000.
// Every rule lives in the database; this file only asks, checks what it sends
// (the same rules, so a refusal is rare) and checks what comes back: rows
// outside the rules are dropped, never shown. Failures are Failure kinds with
// a stable reason, never the server's text.

export const MAX_SECTIONS = 50;
export const MAX_GYM_EXERCISES = 500;
export const MAX_PLACEMENTS = 1000;
const MAX_SECTION_POSITION = 1000;
const MAX_EXERCISE_POSITION = 10_000;

/** The units a gym exercise can carry: the plan's own (no lb). */
export const UNITS: readonly StrengthUnit[] = ['kg', 'plate', 'reps', 'seconds'];

export interface GymSection {
  readonly id: string;
  /** null = a section; a section's id = a sub-section of it. */
  readonly parentId: string | null;
  readonly name: PlanName;
  readonly position: number;
}

export interface GymExercise {
  readonly id: string;
  readonly sectionId: string;
  readonly name: PlanName;
  readonly sets: number;
  readonly reps: number;
  /** Seconds. */
  readonly rest: number;
  readonly step: number;
  readonly unit: StrengthUnit;
  readonly position: number;
  readonly archived: boolean;
}

export interface Placement {
  readonly exerciseId: string;
  readonly sectionId: string | null;
  readonly hidden: boolean;
}

export interface GymSectionsData {
  readonly sections: readonly GymSection[];
  readonly exercises: readonly GymExercise[];
  readonly placements: readonly Placement[];
}

export const EMPTY_GYM_DATA: GymSectionsData = { sections: [], exercises: [], placements: [] };

/** What a new or edited gym exercise holds (names already cleaned). */
export interface ExerciseInput {
  readonly sectionId: string;
  readonly name: PlanName;
  readonly sets: number;
  readonly reps: number;
  readonly rest: number;
  readonly step: number;
  readonly unit: StrengthUnit;
}

// ----------------------------------------------------------------- rows ----

interface SectionRow {
  id: unknown;
  parent_id: unknown;
  name_ar: unknown;
  name_en: unknown;
  position: unknown;
}
interface ExerciseRow {
  id: unknown;
  section_id: unknown;
  name_ar: unknown;
  name_en: unknown;
  sets: unknown;
  reps: unknown;
  rest_seconds: unknown;
  step: unknown;
  unit: unknown;
  position: unknown;
  archived_at: unknown;
}
interface PlacementRow {
  exercise_id: unknown;
  section_id: unknown;
  hidden: unknown;
}

const intIn = (v: unknown, min: number, max: number): number | null => (typeof v === 'number' && Number.isInteger(v) && v >= min && v <= max ? v : null);

/** A stored name: each language cleaned, at most 40 characters, at least one written; an empty one takes the other's text. */
function readName(ar: unknown, en: unknown): PlanName | null {
  if (typeof ar !== 'string' || typeof en !== 'string') return null;
  const a = cleanPlanName(ar);
  const e = cleanPlanName(en);
  if ((a === '' && e === '') || nameLength(a) > LIMITS.maxNameLength || nameLength(e) > LIMITS.maxNameLength) return null;
  return { ar: a === '' ? e : a, en: e === '' ? a : e };
}

const isUnit = (v: unknown): v is StrengthUnit => typeof v === 'string' && (UNITS as readonly string[]).includes(v);

/** The sections the rules allow: valid rows, a sub-section only under a section of the list. */
export function toSections(rows: readonly SectionRow[]): GymSection[] {
  const all: GymSection[] = [];
  const seen = new Set<string>();
  for (const row of rows) {
    if (typeof row.id !== 'string' || !isGymId(row.id) || seen.has(row.id)) continue;
    const parentId = row.parent_id === null ? null : typeof row.parent_id === 'string' && isGymId(row.parent_id) ? row.parent_id : undefined;
    const name = readName(row.name_ar, row.name_en);
    const position = intIn(row.position, 1, MAX_SECTION_POSITION);
    if (parentId === undefined || name === null || position === null || parentId === row.id) continue;
    seen.add(row.id);
    all.push({ id: row.id, parentId, name, position });
  }
  const top = new Set(all.filter((s) => s.parentId === null).map((s) => s.id));
  return all.filter((s) => s.parentId === null || top.has(s.parentId)).slice(0, MAX_SECTIONS);
}

export function toExercises(rows: readonly ExerciseRow[], sectionIds: ReadonlySet<string>): GymExercise[] {
  const found: GymExercise[] = [];
  const seen = new Set<string>();
  for (const row of rows) {
    if (typeof row.id !== 'string' || !isGymExerciseId(row.id) || seen.has(row.id)) continue;
    if (typeof row.section_id !== 'string' || !sectionIds.has(row.section_id)) continue;
    const name = readName(row.name_ar, row.name_en);
    const sets = intIn(row.sets, LIMITS.minSets, LIMITS.maxSets);
    const reps = intIn(row.reps, LIMITS.minReps, LIMITS.maxReps);
    const rest = intIn(row.rest_seconds, LIMITS.minRest, LIMITS.maxRest);
    const position = intIn(row.position, 1, MAX_EXERCISE_POSITION);
    const step = typeof row.step === 'number' && Number.isFinite(row.step) && row.step > 0 && row.step <= LIMITS.maxWeightStep ? row.step : null;
    if (name === null || sets === null || reps === null || rest === null || rest % LIMITS.restStep !== 0 || position === null || step === null || !isUnit(row.unit)) continue;
    if (row.archived_at !== null && typeof row.archived_at !== 'string') continue;
    seen.add(row.id);
    found.push({ id: row.id, sectionId: row.section_id, name, sets, reps, rest, step, unit: row.unit, position, archived: row.archived_at !== null });
  }
  return found.slice(0, MAX_GYM_EXERCISES);
}

export function toPlacements(rows: readonly PlacementRow[], sectionIds: ReadonlySet<string>): Placement[] {
  const found = new Map<string, Placement>();
  for (const row of rows) {
    if (typeof row.exercise_id !== 'string' || !isExerciseId(row.exercise_id) || isGymExerciseId(row.exercise_id) || found.has(row.exercise_id)) continue;
    if (typeof row.hidden !== 'boolean') continue;
    const sectionId = row.section_id === null ? null : typeof row.section_id === 'string' && sectionIds.has(row.section_id) ? row.section_id : undefined;
    if (sectionId === undefined || (sectionId === null && !row.hidden)) continue;
    found.set(row.exercise_id, { exerciseId: row.exercise_id, sectionId, hidden: row.hidden });
  }
  return [...found.values()].slice(0, MAX_PLACEMENTS);
}

// -------------------------------------------------------------- helpers ----

/** Top-level sections in their order. */
export function topSections(sections: readonly GymSection[]): GymSection[] {
  return orderByPosition(sections.filter((s) => s.parentId === null));
}

/** The sub-sections of a section in their order. */
export function subSections(sections: readonly GymSection[], parentId: string): GymSection[] {
  return orderByPosition(sections.filter((s) => s.parentId === parentId));
}

function orderByPosition(list: readonly GymSection[]): GymSection[] {
  return [...list].sort((a, b) => a.position - b.position || a.id.localeCompare(b.id));
}

/** The position a new sibling gets: after the last one. */
export function nextPosition(siblings: readonly { readonly position: number }[], max: number): number {
  return Math.min(max, siblings.reduce((m, s) => Math.max(m, s.position), 0) + 1);
}

/** Why an exercise's fields cannot be saved, or null (checked on the cleaned values). */
export type ExerciseProblem = 'name' | 'name_long' | 'section' | 'sets' | 'reps' | 'rest' | 'step' | 'unit';

export function exerciseProblem(input: ExerciseInput, sections: readonly GymSection[]): ExerciseProblem | null {
  if (!isValidNameOrNull(input.name)) return input.name.ar === '' && input.name.en === '' ? 'name' : 'name_long';
  if (!sections.some((s) => s.id === input.sectionId)) return 'section';
  if (intIn(input.sets, LIMITS.minSets, LIMITS.maxSets) === null) return 'sets';
  if (intIn(input.reps, LIMITS.minReps, LIMITS.maxReps) === null) return 'reps';
  if (intIn(input.rest, LIMITS.minRest, LIMITS.maxRest) === null || input.rest % LIMITS.restStep !== 0) return 'rest';
  if (!Number.isFinite(input.step) || input.step <= 0 || input.step > LIMITS.maxWeightStep) return 'step';
  if (!isUnit(input.unit)) return 'unit';
  return null;
}

function isValidNameOrNull(name: PlanName): boolean {
  const a = cleanPlanName(name.ar);
  const e = cleanPlanName(name.en);
  return a === name.ar && e === name.en && (a !== '' || e !== '') && nameLength(a) <= LIMITS.maxNameLength && nameLength(e) <= LIMITS.maxNameLength;
}

/** A fresh gym exercise id: "gx_" + the time in microseconds (base 36) + 3 random characters, at most 20 after the prefix. */
export function newGymExerciseId(nowMs: number, random: () => number = Math.random): string {
  const time = (Math.floor(nowMs) * 1000).toString(36);
  let tail = '';
  for (let i = 0; i < 3; i++) tail += Math.floor(random() * 36).toString(36);
  return `gx_${time}${tail}`;
}

/** A gym exercise in the shape the lists and the exercise page need (no muscle: it lives in the gym's own section). */
export const gymExerciseLike = (e: GymExercise): ExerciseLike => ({ id: e.id, en: e.name.en, ar: e.name.ar, muscle: null, libraryVideo: false, custom: false, gym: true });

const refuse = (code: string, reason: string) => new CodedError(code, reason);

const dbCode = (error: unknown): string => {
  const code = (error as { code?: unknown } | null)?.code;
  return typeof code === 'string' ? code : '';
};

// ----------------------------------------------------------- repository ----

export class GymSectionsRepository {
  constructor(
    private readonly supabase: SupabaseClient,
    private readonly newId: () => string = () => newGymExerciseId(Date.now()),
  ) {}

  /** Everything of the gym: sections, gym exercises (archived too) and placements. Bad rows are dropped. */
  async load(gymId: string): Promise<Result<GymSectionsData>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    return guard(async () => {
      const [sectionRows, exerciseRows, placementRows] = await Promise.all([
        this.supabase
          .from('gym_exercise_sections')
          .select('id, parent_id, name_ar, name_en, position')
          .eq('gym_id', gymId)
          .order('position')
          .limit(MAX_SECTIONS)
          .overrideTypes<SectionRow[], { merge: false }>(),
        this.supabase
          .from('gym_exercises')
          .select('id, section_id, name_ar, name_en, sets, reps, rest_seconds, step, unit, position, archived_at')
          .eq('gym_id', gymId)
          .order('position')
          .limit(MAX_GYM_EXERCISES)
          .overrideTypes<ExerciseRow[], { merge: false }>(),
        this.supabase
          .from('gym_exercise_placement')
          .select('exercise_id, section_id, hidden')
          .eq('gym_id', gymId)
          .limit(MAX_PLACEMENTS)
          .overrideTypes<PlacementRow[], { merge: false }>(),
      ]);
      const sections = toSections(unwrap(sectionRows) ?? []);
      const ids = new Set(sections.map((s) => s.id));
      return { sections, exercises: toExercises(unwrap(exerciseRows) ?? [], ids), placements: toPlacements(unwrap(placementRows) ?? [], ids) };
    });
  }

  /** Adds a section (`parentId` null) or a sub-section. `position` is its place among its siblings. */
  async addSection(gymId: string, parentId: string | null, name: PlanName, position: number): Promise<Result<void>> {
    return guard(async () => {
      if (!isGymId(gymId) || (parentId !== null && !isGymId(parentId)) || !isValidNameOrNull(name) || intIn(position, 1, MAX_SECTION_POSITION) === null) {
        throw refuse('22023', 'invalid_section');
      }
      unwrap(await this.supabase.from('gym_exercise_sections').insert({ gym_id: gymId, parent_id: parentId, name_ar: name.ar, name_en: name.en, position }));
    });
  }

  async renameSection(gymId: string, sectionId: string, name: PlanName): Promise<Result<void>> {
    return guard(async () => {
      if (!isGymId(gymId) || !isGymId(sectionId) || !isValidNameOrNull(name)) throw refuse('22023', 'invalid_section');
      await this.changeSection(gymId, sectionId, { name_ar: name.ar, name_en: name.en });
    });
  }

  /**
   * Moves a section one place earlier or later among its siblings (given in
   * their shown order): the list is renumbered 1..n and every row whose
   * number changed is written. At an end nothing happens.
   */
  async moveSection(gymId: string, sectionId: string, direction: 'up' | 'down', siblings: readonly GymSection[]): Promise<Result<void>> {
    return guard(async () => {
      if (!isGymId(gymId) || !isGymId(sectionId)) throw refuse('22023', 'invalid_section');
      const list = orderByPosition(siblings);
      const from = list.findIndex((s) => s.id === sectionId);
      const to = direction === 'up' ? from - 1 : from + 1;
      if (from < 0) throw refuse('22023', 'invalid_section');
      if (to < 0 || to >= list.length) return;
      const moved = [...list];
      const [item] = moved.splice(from, 1);
      if (!item) return;
      moved.splice(to, 0, item);
      for (const [index, s] of moved.entries()) {
        if (s.position !== index + 1) await this.changeSection(gymId, s.id, { position: index + 1 });
      }
    });
  }

  /** Deletes an empty section. A section with sub-sections, exercises or moved exercises is refused: reason `section_not_empty`. */
  async deleteSection(gymId: string, sectionId: string): Promise<Result<void>> {
    return guard(async () => {
      if (!isGymId(gymId) || !isGymId(sectionId)) throw refuse('22023', 'invalid_section');
      const { data, error } = await this.supabase.from('gym_exercise_sections').delete().eq('gym_id', gymId).eq('id', sectionId).select('id').overrideTypes<{ id: unknown }[], { merge: false }>();
      if (error) throw dbCode(error) === '23503' ? refuse('23503', 'section_not_empty') : error;
      // No row: it is gone already, or the policy hides it.
      if (data.length === 0) throw refuse('PGRST116', 'not_found');
    });
  }

  /** Adds a gym exercise; answers its new id. A clash of ids (never expected) is retried once with a new one. */
  async addExercise(gymId: string, input: ExerciseInput, sections: readonly GymSection[], position: number): Promise<Result<string>> {
    return guard(async () => {
      if (!isGymId(gymId) || exerciseProblem(input, sections) !== null || intIn(position, 1, MAX_EXERCISE_POSITION) === null) throw refuse('22023', 'invalid_exercise');
      for (let attempt = 0; ; attempt++) {
        const id = this.newId();
        const { error } = await this.supabase.from('gym_exercises').insert({
          id,
          gym_id: gymId,
          section_id: input.sectionId,
          name_ar: input.name.ar,
          name_en: input.name.en,
          sets: input.sets,
          reps: input.reps,
          rest_seconds: input.rest,
          step: input.step,
          unit: input.unit,
          position,
        });
        if (!error) return id;
        if (dbCode(error) === '23505' && attempt === 0) continue;
        throw error;
      }
    });
  }

  /** Saves the editable fields of a gym exercise (and its section: moving it). */
  async updateExercise(gymId: string, exerciseId: string, input: ExerciseInput, sections: readonly GymSection[]): Promise<Result<void>> {
    return guard(async () => {
      if (!isGymId(gymId) || !isGymExerciseId(exerciseId) || exerciseProblem(input, sections) !== null) throw refuse('22023', 'invalid_exercise');
      await this.changeExercise(gymId, exerciseId, {
        section_id: input.sectionId,
        name_ar: input.name.ar,
        name_en: input.name.en,
        sets: input.sets,
        reps: input.reps,
        rest_seconds: input.rest,
        step: input.step,
        unit: input.unit,
      });
    });
  }

  /** Archives a gym exercise: it leaves the list and the plan editor; plans that use it keep it. */
  async archiveExercise(gymId: string, exerciseId: string): Promise<Result<void>> {
    return guard(async () => {
      if (!isGymId(gymId) || !isGymExerciseId(exerciseId)) throw refuse('22023', 'invalid_exercise');
      await this.changeExercise(gymId, exerciseId, { archived_at: new Date().toISOString() });
    });
  }

  /**
   * Deletes a gym exercise for good (migration 0033), archived or not: its
   * pictures, video and steps go with it; plans that use it keep it.
   */
  async deleteExercise(gymId: string, exerciseId: string): Promise<Result<void>> {
    return guard(async () => {
      if (!isGymId(gymId) || !isGymExerciseId(exerciseId)) throw refuse('22023', 'invalid_exercise');
      const rows = unwrap(await this.supabase.from('gym_exercises').delete().eq('gym_id', gymId).eq('id', exerciseId).select('id').overrideTypes<{ id: unknown }[], { merge: false }>());
      // No row: it is gone already, or the policy hides it.
      if ((rows ?? []).length === 0) throw refuse('PGRST116', 'not_found');
    });
  }

  /** Moves a library or plan-written exercise into a section (keeping it hidden if it is). */
  async place(gymId: string, exerciseId: string, sectionId: string): Promise<Result<void>> {
    return guard(async () => {
      if (!isGymId(gymId) || !isGymId(sectionId) || !this.placeable(exerciseId)) throw refuse('22023', 'invalid_placement');
      await this.upsertPlacement(gymId, exerciseId, { section_id: sectionId }, { section_id: sectionId });
    });
  }

  /** Back to its own section: the placement goes (an exercise that is also hidden stays hidden). */
  async unplace(gymId: string, exerciseId: string): Promise<Result<void>> {
    return guard(async () => {
      if (!isGymId(gymId) || !this.placeable(exerciseId)) throw refuse('22023', 'invalid_placement');
      unwrap(await this.supabase.from('gym_exercise_placement').delete().eq('gym_id', gymId).eq('exercise_id', exerciseId).eq('hidden', false));
      unwrap(await this.supabase.from('gym_exercise_placement').update({ section_id: null }).eq('gym_id', gymId).eq('exercise_id', exerciseId).eq('hidden', true));
    });
  }

  /** Hides a library or plan-written exercise from the gym's list, or shows it again. */
  async hide(gymId: string, exerciseId: string, hidden: boolean): Promise<Result<void>> {
    return guard(async () => {
      if (!isGymId(gymId) || !this.placeable(exerciseId)) throw refuse('22023', 'invalid_placement');
      if (hidden) {
        await this.upsertPlacement(gymId, exerciseId, { hidden: true }, { hidden: true });
        return;
      }
      // A row that only hides goes; one that also moves keeps its section.
      unwrap(await this.supabase.from('gym_exercise_placement').delete().eq('gym_id', gymId).eq('exercise_id', exerciseId).is('section_id', null));
      unwrap(await this.supabase.from('gym_exercise_placement').update({ hidden: false }).eq('gym_id', gymId).eq('exercise_id', exerciseId));
    });
  }

  private placeable(exerciseId: string): boolean {
    return isExerciseId(exerciseId) && !isGymExerciseId(exerciseId);
  }

  private async changeSection(gymId: string, id: string, patch: Record<string, unknown>): Promise<void> {
    const rows = unwrap(await this.supabase.from('gym_exercise_sections').update(patch).eq('gym_id', gymId).eq('id', id).select('id').overrideTypes<{ id: unknown }[], { merge: false }>());
    if ((rows ?? []).length === 0) throw refuse('PGRST116', 'not_found');
  }

  private async changeExercise(gymId: string, id: string, patch: Record<string, unknown>): Promise<void> {
    const rows = unwrap(await this.supabase.from('gym_exercises').update(patch).eq('gym_id', gymId).eq('id', id).select('id').overrideTypes<{ id: unknown }[], { merge: false }>());
    if ((rows ?? []).length === 0) throw refuse('PGRST116', 'not_found');
  }

  /**
   * Not an upsert (PostgREST would write gym_id and exercise_id in DO UPDATE
   * SET, and they have no update grant): update, else insert, and on a race
   * (the row appeared meanwhile) update again.
   */
  private async upsertPlacement(gymId: string, exerciseId: string, patch: Record<string, unknown>, row: Record<string, unknown>): Promise<void> {
    const update = async (): Promise<boolean> => {
      const rows = unwrap(
        await this.supabase.from('gym_exercise_placement').update(patch).eq('gym_id', gymId).eq('exercise_id', exerciseId).select('exercise_id').overrideTypes<{ exercise_id: unknown }[], { merge: false }>(),
      );
      return (rows ?? []).length > 0;
    };
    if (await update()) return;
    const { error } = await this.supabase.from('gym_exercise_placement').insert({ gym_id: gymId, exercise_id: exerciseId, ...row });
    if (!error) return;
    if (dbCode(error) !== '23505') {
      throw error;
    }
    if (!(await update())) throw refuse('42501', 'forbidden');
  }
}

/** Parses what a form holds into an input, or null when a number is not one. */
export function exerciseInputOf(form: { ar: string; en: string; sectionId: string; sets: string; reps: string; rest: string; step: string; unit: string }): ExerciseInput | null {
  const name = nameFrom(form.ar, form.en);
  const sets = Number(form.sets);
  const reps = Number(form.reps);
  const rest = Number(form.rest);
  const step = Number(form.step);
  if (!name || !isUnit(form.unit) || [sets, reps, rest, step].some((n) => !Number.isFinite(n)) || form.sets.trim() === '' || form.reps.trim() === '') return null;
  return { sectionId: form.sectionId, name, sets, reps, rest, step, unit: form.unit };
}
