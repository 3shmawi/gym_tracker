// The picture library picker's search, all in the browser over the catalog
// loaded once (media.catalog()): forgiving on typos, partial words, Arabic
// spelling variants and Arabic <-> English synonyms. Pure: no Preact, no I/O.
// Nothing typed here is ever sent to the database.
import type { CatalogPicture } from './types';

export type MuscleGroup = 'chest' | 'back' | 'shoulders' | 'legs' | 'arms' | 'core';
export const MUSCLE_GROUPS: readonly MuscleGroup[] = ['chest', 'back', 'shoulders', 'legs', 'arms', 'core'];
export type EquipmentKind = 'dumbbell' | 'barbell' | 'cable' | 'machine' | 'bodyweight' | 'other';
export const EQUIPMENT_KINDS: readonly EquipmentKind[] = ['dumbbell', 'barbell', 'cable', 'machine', 'bodyweight', 'other'];

export interface CatalogExercise {
  /** ek-0055 */
  readonly exerciseKey: string;
  /** English title (cleaned). */
  readonly title: string;
  /** tension (start) first, then relaxation (end). */
  readonly frames: readonly CatalogPicture[];
  readonly muscles: readonly MuscleGroup[];
  readonly equipment: readonly EquipmentKind[];
  /** Normalized, stemmed words of the title and keywords, deduped. */
  readonly tokens: readonly string[];
}

export interface CatalogRowLike {
  readonly picture: CatalogPicture;
  readonly keywords: readonly string[];
  readonly muscleGroups: readonly string[];
  readonly equipment: readonly string[];
}

const QUERY_MAX_CHARS = 200;
const QUERY_MAX_WORDS = 8;
const WORD_MAX = 30;

/** Lower case, accents and Arabic diacritics/tatweel removed, Arabic letter variants and digits folded. */
export function normalizeText(text: string): string {
  return text
    .toLowerCase()
    .normalize('NFKD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/[\u064b-\u065f\u0670\u0640]/g, '')
    .replace(/[أإآٱ]/g, 'ا')
    .replace(/ة/g, 'ه')
    .replace(/ى/g, 'ي')
    .replace(/ؤ/g, 'و')
    .replace(/ئ/g, 'ي')
    .replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660))
    .replace(/[۰-۹]/g, (d) => String(d.charCodeAt(0) - 0x06f0));
}

function words(text: string, cap: number): string[] {
  const out: string[] = [];
  for (const w of normalizeText(text).split(/[^a-z0-9\u0600-\u06ff]+/u)) {
    if (w === '' || w.length > WORD_MAX || out.includes(w)) continue;
    out.push(w);
    if (out.length >= cap) break;
  }
  return out;
}

/** Normalized words of a typed text: non-strings give none; at most 8 words of ≤ 30 characters from the first 200 characters. */
export function tokenize(text: unknown): string[] {
  if (typeof text !== 'string') return [];
  return words(text.slice(0, QUERY_MAX_CHARS), QUERY_MAX_WORDS);
}

/** Light English stemming: a plural `s` goes (dumbbells -> dumbbell); `ss` stays. */
export function stem(word: string): string {
  return /^[a-z0-9]+$/.test(word) && word.length > 3 && word.endsWith('s') && !word.endsWith('ss') ? word.slice(0, -1) : word;
}

// ---- synonyms ----

const SYNONYM_GROUPS: readonly (readonly string[])[] = [
  ['chest', 'pec', 'pectoral', 'pectorali', 'صدر'],
  ['back', 'lat', 'ضهر', 'ظهر'],
  ['shoulder', 'delt', 'deltoid', 'كتف', 'اكتاف'],
  ['leg', 'quad', 'quadricep', 'hamstring', 'glute', 'رجل', 'ارجل', 'فخد', 'فخذ'],
  ['arm', 'دراع', 'ذراع'],
  ['bicep', 'باي', 'بايسبس'],
  ['tricep', 'تراي', 'ترايسبس'],
  ['core', 'ab', 'abs', 'abdominal', 'بطن'],
  ['dumbbell', 'db', 'دمبل', 'دامبل', 'دنبل'],
  ['barbell', 'بار'],
  ['cable', 'كابل', 'سلك'],
  ['machine', 'جهاز', 'ماكينه'],
  ['bodyweight', 'body', 'وزن'],
  ['press', 'دفع', 'ضغط'],
  ['squat', 'سكوات', 'اسكوات'],
  ['curl', 'كيرل'],
  ['row', 'سحب', 'تجديف'],
  ['fly', 'flye', 'فراشه', 'تفتيح'],
  ['incline', 'عالي', 'مائل'],
  ['decline', 'واطي'],
  ['bench', 'بنش'],
  ['deadlift', 'ديدلفت'],
  ['lunge', 'لانج'],
  ['calf', 'سمانه'],
  ['forearm', 'ساعد'],
  ['trap', 'trapeziu', 'ترابيس'],
];

const norm = (w: string): string => stem(normalizeText(w));

/** word -> the equivalent words (normalized and stemmed), itself included. */
const SYNONYMS: ReadonlyMap<string, readonly string[]> = (() => {
  const groups = SYNONYM_GROUPS.map((g) => [...new Set(g.map(norm))]);
  const map = new Map<string, readonly string[]>();
  for (const group of groups) for (const w of group) map.set(w, group);
  return map;
})();

// ---- typo distance ----

/**
 * Damerau-Levenshtein distance (optimal string alignment: insert, delete,
 * replace, swap two neighbours). Stops early: when the distance is certainly
 * above `max`, `max + 1` is returned.
 */
export function editDistance(a: string, b: string, max = Number.POSITIVE_INFINITY): number {
  if (a === b) return 0;
  if (Math.abs(a.length - b.length) > max) return max + 1;
  let prev2: number[] = [];
  let prev: number[] = Array.from({ length: b.length + 1 }, (_, j) => j);
  for (let i = 1; i <= a.length; i++) {
    const row: number[] = [i];
    let best = i;
    for (let j = 1; j <= b.length; j++) {
      const cost = a[i - 1] === b[j - 1] ? 0 : 1;
      let d = Math.min((prev[j] ?? 0) + 1, (row[j - 1] ?? 0) + 1, (prev[j - 1] ?? 0) + cost);
      if (i > 1 && j > 1 && a[i - 1] === b[j - 2] && a[i - 2] === b[j - 1]) d = Math.min(d, (prev2[j - 2] ?? 0) + 1);
      row.push(d);
      if (d < best) best = d;
    }
    if (best > max) return max + 1;
    prev2 = prev;
    prev = row;
  }
  return prev[b.length] ?? 0;
}

// ---- scoring ----

const EXACT = 3;
const PREFIX = 2;
const FUZZY = 1;
const TITLE_BONUS = 5;

function fuzzyLimit(length: number): number {
  if (length < 4) return 0;
  return length <= 6 ? 1 : 2;
}

/** A typo of the token, or of its start (a typo in a half-typed word: "dumbel" for "dumbbell"). */
function isTypoOf(word: string, token: string, limit: number): boolean {
  if (Math.abs(token.length - word.length) <= 2 && editDistance(word, token, limit) <= limit) return true;
  return token.length > word.length + 1 && editDistance(word, token.slice(0, word.length + 1), limit) <= limit;
}

/** How well one query word (stemmed) matches the tokens of an exercise: 0 = not at all. */
function wordScore(word: string, tokens: readonly string[]): number {
  let best = 0;
  const alike = SYNONYMS.get(word);
  if (alike) {
    for (const s of alike) if (s !== word && tokens.includes(s)) return EXACT;
  }
  const limit = fuzzyLimit(word.length);
  for (const token of tokens) {
    if (token === word) return EXACT;
    if (word.length >= 2 && token.startsWith(word)) best = Math.max(best, PREFIX);
    else if (best < FUZZY && limit > 0 && isTypoOf(word, token, limit)) best = FUZZY;
  }
  return best;
}

/** The exercises for a typed text and the chosen filters, best first. */
export function filterCatalog(catalog: readonly CatalogExercise[], query: string, muscle: MuscleGroup | null, equipment: EquipmentKind | null): CatalogExercise[] {
  const pool = catalog.filter((e) => (muscle === null || e.muscles.includes(muscle)) && (equipment === null || e.equipment.includes(equipment)));
  const queryWords = [...new Set(tokenize(query).map(stem))];
  if (queryWords.length === 0) return [...pool].sort((a, b) => a.title.localeCompare(b.title, 'en'));
  const whole = queryWords.join(' ');
  const scored = pool.map((exercise) => {
    let matched = 0;
    let score = 0;
    for (const w of queryWords) {
      const s = wordScore(w, exercise.tokens);
      if (s > 0) {
        matched += 1;
        score += s;
      }
    }
    if (matched > 0 && normalizeText(exercise.title).includes(whole)) score += TITLE_BONUS;
    return { exercise, matched, score };
  });
  const all = scored.some((s) => s.matched === queryWords.length);
  return scored
    .filter((s) => (all ? s.matched === queryWords.length : s.matched >= 1))
    .sort((a, b) => b.matched - a.matched || b.score - a.score || a.exercise.title.localeCompare(b.exercise.title, 'en'))
    .map((s) => s.exercise);
}

// ---- the catalog ----

/** The picker's equipment kinds for the database's free-form equipment words. */
export function equipmentKinds(raw: readonly string[]): EquipmentKind[] {
  const out: EquipmentKind[] = [];
  for (const item of raw) {
    const v = item.toLowerCase().trim();
    let kind: EquipmentKind;
    if (v.includes('dumbbell')) kind = 'dumbbell';
    else if (v.includes('barbell') || v === 'bar') kind = 'barbell';
    else if (v.includes('cable') || v === 'v-bar') kind = 'cable';
    else if (v.includes('machine')) kind = 'machine';
    else if (v === 'body' || v === 'bodyweight' || v === 'pull-up bar' || v === 'parallel bars' || v === 'towel') kind = 'bodyweight';
    else kind = 'other';
    if (!out.includes(kind)) out.push(kind);
  }
  return out.length > 0 ? out : ['other'];
}

export function muscleGroups(raw: readonly string[]): MuscleGroup[] {
  const out: MuscleGroup[] = [];
  for (const item of raw) {
    const g = MUSCLE_GROUPS.find((m) => m === item);
    if (g && !out.includes(g)) out.push(g);
  }
  return out;
}

/** One entry per exercise from the rows (two frames each), in the order the exercises first appear. */
export function buildCatalog(rows: readonly CatalogRowLike[]): CatalogExercise[] {
  const groups = new Map<string, CatalogRowLike[]>();
  for (const row of rows) {
    const list = groups.get(row.picture.exerciseKey) ?? [];
    list.push(row);
    groups.set(row.picture.exerciseKey, list);
  }
  const out: CatalogExercise[] = [];
  for (const [exerciseKey, list] of groups) {
    const frames: CatalogPicture[] = [];
    for (const frame of ['tension', 'relaxation'] as const) {
      const row = list.find((r) => r.picture.frame === frame);
      if (row) frames.push(row.picture);
    }
    const first = frames[0];
    if (!first) continue;
    const text = [first.title, ...list.flatMap((r) => r.keywords)];
    const tokens = new Set<string>();
    for (const part of text) for (const w of words(part, Number.MAX_SAFE_INTEGER)) tokens.add(stem(w));
    out.push({
      exerciseKey,
      title: first.title,
      frames,
      muscles: muscleGroups(list.flatMap((r) => r.muscleGroups)),
      equipment: equipmentKinds(list.flatMap((r) => r.equipment)),
      tokens: [...tokens],
    });
  }
  return out;
}
