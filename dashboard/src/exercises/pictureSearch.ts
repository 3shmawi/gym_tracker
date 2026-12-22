// The picture library picker's search, all in the browser over the catalog
// loaded once (media.catalog()): forgiving on typos, partial words, Arabic
// spelling variants and Arabic <-> English synonyms. Pure: no Preact, no I/O.
// Nothing typed here is ever sent to the database.
import { APP_DRAWINGS } from './appDrawings';
import { LIBRARY } from './library';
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
  /** The words of the title only (they count more than keywords). */
  readonly titleTokens: readonly string[];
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

/** Light English stemming: plurals go (dumbbells -> dumbbell, crunches -> crunch, flies -> fly); `ss` stays. */
export function stem(word: string): string {
  if (!/^[a-z0-9]+$/.test(word) || word.length <= 3 || !word.endsWith('s') || word.endsWith('ss')) return word;
  if (word === 'calves') return 'calf';
  if (word.endsWith('ies')) return `${word.slice(0, -3)}y`;
  return /(?:ch|sh|x|ss)es$/.test(word) ? word.slice(0, -2) : word.slice(0, -1);
}

// ---- what gym people call things ----

const norm = (w: string): string => stem(normalizeText(w));

/**
 * Names of more than one word, or one word that means several, as the words
 * the library's titles use. Applied to typed text and to titles alike; longer
 * names first. Written normalized on both sides by `norm`.
 */
const PHRASES: readonly (readonly [string, string])[] = (
  [
    ['push up', 'pushup'],
    ['pull up', 'pullup'],
    ['chin up', 'pullup chinup'],
    ['chinup', 'pullup chinup'],
    ['pull down', 'pulldown'],
    ['push down', 'pushdown'],
    ['cross over', 'crossover'],
    ['kick back', 'kickback'],
    ['step up', 'stepup'],
    ['sit up', 'crunch'],
    ['dead lift', 'deadlift'],
    ['body weight', 'bodyweight'],
    ['t bar', 'tbar'],
    ['lat pull down', 'pulldown'],
    ['lat pulldown', 'pulldown'],
    ['reverse pec deck', 'rear raise'],
    ['pec deck', 'chest fly'],
    ['butterfly', 'chest fly'],
    ['face pull', 'rear cable raise'],
    ['military press', 'military shoulder press'],
    ['وزن الجسم', 'bodyweight'],
    ['من فوق', 'high'],
    ['سحب عالي', 'pulldown'],
    ['ظرافة', 'pulldown'],
    ['سحب أرضي', 'seated cable row'],
    ['طرمبة', 'tbar row'],
    ['فراشة خلفي', 'rear raise'],
    ['فراشة', 'chest fly'],
    ['تجميع', 'crossover'],
    ['رفرفة', 'raise'],
    ['جهاز خلفية', 'leg curl machine'],
    ['خلفية', 'leg curl'],
    ['جهاز أمامية', 'leg extension machine'],
    ['أمامية', 'leg extension'],
    ['straight bar', ''],
    ['مسطرة', ''],
    ['على الوش', 'rear cable raise'],
    ['عقلة', 'pullup'],
    ['رست', 'wrist'],
  ] as const
)
  .map(([from, to]) => [from.split(' ').map(norm).join(' '), to.split(' ').map(norm).join(' ')] as const)
  .sort((a, b) => b[0].split(' ').length - a[0].split(' ').length);

/** Words that say nothing about the exercise. */
const STOP = new Set(['with', 'on', 'the', 'to', 'using', 'and', 'or', 'a', 'an', 'of', 'for', 'in', 's', 'from', 'exercise', 'من', 'على', 'علي', 'في', 'و', 'تمرين', 'حر'].map(normalizeText));

/** "بالدمبل", "الصدر" -> the word itself, when that is a word we know. */
function withoutArticle(word: string): string {
  if (SYNONYMS.has(word)) return word;
  const bare = /^(?:وال|بال|ال|لل|ب)(.{2,})$/u.exec(word)?.[1];
  return bare !== undefined && SYNONYMS.has(bare) ? bare : word;
}

/** Normalized words -> stemmed words with the names above written the library's way, without filler words, deduped. */
function meaning(list: readonly string[]): string[] {
  const src = list.map((w) => withoutArticle(stem(w === 'ups' ? 'up' : w)));
  const out: string[] = [];
  for (let i = 0; i < src.length; ) {
    const hit = PHRASES.find(([from]) => {
      const f = from.split(' ');
      return f.every((w, k) => src[i + k] === w);
    });
    if (hit) {
      out.push(...hit[1].split(' '));
      i += hit[0].split(' ').length;
    } else {
      out.push(src[i] ?? '');
      i += 1;
    }
  }
  const unique = [...new Set(out)].filter(Boolean);
  const useful = unique.filter((w) => !STOP.has(w));
  return useful.length > 0 ? useful : unique;
}

const SYNONYM_GROUPS: readonly (readonly string[])[] = [
  ['chest', 'pec', 'pectoral', 'pectoralis', 'صدر'],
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
  ['bodyweight', 'وزن'],
  ['press', 'دفع', 'ضغط'],
  ['pushup', 'ضغط'],
  ['squat', 'سكوات', 'اسكوات'],
  ['curl', 'كيرل', 'تكوير'],
  ['row', 'سحب', 'تجديف'],
  ['pulldown', 'سحب'],
  ['fly', 'flye', 'تفتيح'],
  ['raise', 'رفع'],
  ['incline', 'عالي', 'مائل'],
  ['decline', 'واطي'],
  ['flat', 'مستوي'],
  ['bench', 'بنش'],
  ['deadlift', 'ديدلفت'],
  ['lunge', 'لانج', 'طعن'],
  ['calf', 'سمانه'],
  ['forearm', 'wrist', 'ساعد'],
  ['shrug', 'trap', 'trapezius', 'ترابيس', 'ترباس'],
  ['kickback', 'رفس'],
  ['hammer', 'شاكوش', 'همر'],
  ['rope', 'حبل'],
  ['smith', 'سميث'],
  ['preacher', 'حصان', 'الحصان'],
  ['plank', 'بلانك'],
  ['crunch', 'كرنش'],
  ['dip', 'متوازي'],
  ['pullover', 'بلوفر'],
  ['front', 'امامي'],
  ['rear', 'reverse', 'خلفي', 'عكسي'],
  ['lateral', 'side', 'جانبي'],
  ['seated', 'قاعد', 'جالس'],
  ['standing', 'واقف'],
  ['lying', 'نايم'],
  ['close', 'narrow', 'ضيق'],
  ['wide', 'واسع'],
  ['bent', 'منحني'],
  ['alternating', 'تبادل'],
  ['two', 'زوجي'],
  ['overhead', 'فوق'],
];

/** word -> the equivalent words (normalized and stemmed), itself included. A word may be in more than one group. */
const SYNONYMS: ReadonlyMap<string, readonly string[]> = (() => {
  const map = new Map<string, readonly string[]>();
  for (const group of SYNONYM_GROUPS.map((g) => [...new Set(g.map(norm))])) {
    for (const w of group) map.set(w, [...new Set([...(map.get(w) ?? []), ...group])]);
  }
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

// How sure a match of one word is, 0-1. The title says what the picture shows;
// keywords also name helper muscles and the bench, so they count less.
const TITLE = 1;
const TITLE_SYNONYM = 0.9;
const TITLE_PREFIX = 0.7;
const KEYWORD = 0.55;
const KEYWORD_PREFIX = 0.4;
const HELPER_MUSCLE = 0.3;
const TYPO_FACTOR = 0.8;
/** How near the best result another one must score to be listed. */
const NEAR = 0.6;

function fuzzyLimit(length: number): number {
  if (length < 4) return 0;
  return length <= 6 ? 1 : 2;
}

/**
 * A typo of the token, or of its start (a typo in a half-typed word: "dumbel" for "dumbbell").
 * In a short word the first letter must be right: "deck" is not a typo of "neck".
 */
function isTypoOf(word: string, token: string, limit: number): boolean {
  if (word.length < 6 && word[0] !== token[0]) return false;
  if (Math.abs(token.length - word.length) <= 2 && editDistance(word, token, limit) <= limit) return true;
  return token.length > word.length + 1 && editDistance(word, token.slice(0, word.length + 1), limit) <= limit;
}

const muscleOf = (word: string): MuscleGroup | undefined => {
  const alike = SYNONYMS.get(word) ?? [word];
  return MUSCLE_GROUPS.find((m) => alike.includes(stem(m)));
};

/** How sure one word of the text matches an exercise: 0 = not at all. */
function wordMatch(word: string, e: CatalogExercise): number {
  if (e.titleTokens.includes(word)) return TITLE;
  const alike = SYNONYMS.get(word) ?? [];
  if (alike.some((s) => e.titleTokens.includes(s))) return TITLE_SYNONYM;
  const muscle = muscleOf(word);
  if (muscle && e.muscles.includes(muscle)) return TITLE_SYNONYM;
  if (e.tokens.includes(word) || alike.some((s) => e.tokens.includes(s))) return muscle ? HELPER_MUSCLE : KEYWORD;
  if (word.length < 2) return 0;
  if (e.titleTokens.some((t) => t.startsWith(word))) return TITLE_PREFIX;
  return e.tokens.some((t) => t.startsWith(word)) ? KEYWORD_PREFIX : 0;
}

/** The known words a word nothing matches may be a typo of, nearest first. */
function corrections(word: string, vocabulary: ReadonlySet<string>): string[] {
  const limit = fuzzyLimit(word.length);
  if (limit === 0) return [];
  const near = [...vocabulary].filter((t) => isTypoOf(word, t, limit)).map((t) => ({ t, d: Math.min(editDistance(word, t), editDistance(word, t.slice(0, word.length + 1)) + 0.5) }));
  const best = Math.min(...near.map((n) => n.d));
  return near.filter((n) => n.d === best).map((n) => n.t);
}

/** Every name of an app exercise -> the library drawing the app itself uses for it. */
const APP_NAMES: ReadonlyMap<string, { readonly key: string; readonly same: boolean }> = (() => {
  const map = new Map<string, { key: string; same: boolean }>();
  for (const e of LIBRARY) {
    const drawing = APP_DRAWINGS[e.id];
    if (drawing) for (const name of [e.en, e.ar]) map.set(words(name, QUERY_MAX_WORDS).join(' '), drawing);
  }
  return map;
})();

export interface SearchResult {
  /** Best first. */
  readonly results: readonly CatalogExercise[];
  /** No picture has every word: these are only the closest ones. */
  readonly closest: boolean;
  /** How many the same text finds without the filters. */
  readonly unfiltered: number;
}

/**
 * The exercises for a typed text and the chosen filters, best first.
 * - A rare word ("lunge") says more than a common one ("dumbbell"), and the
 *   title more than the keywords.
 * - A word is treated as a typo only when it matches nothing as it is written.
 * - The text is matched against the whole catalog and the filters then only
 *   take away, so one more filter never shows something new.
 * - The name of an app exercise puts the drawing the app uses first.
 */
export function searchCatalog(catalog: readonly CatalogExercise[], query: string, muscle: MuscleGroup | null, equipment: EquipmentKind | null): SearchResult {
  const passes = (e: CatalogExercise) => (muscle === null || e.muscles.includes(muscle)) && (equipment === null || e.equipment.includes(equipment));
  const byTitle = (a: CatalogExercise, b: CatalogExercise) => a.title.localeCompare(b.title, 'en');
  const typed = tokenize(query);
  if (typed.length === 0) return { results: catalog.filter(passes).sort(byTitle), closest: false, unfiltered: catalog.length };

  let vocabulary: Set<string> | null = null;
  let known = true;
  const total = catalog.map(() => 0);
  const everyWord = catalog.map(() => true);
  for (const word of meaning(typed)) {
    let match = catalog.map((e) => wordMatch(word, e));
    if (match.every((m) => m === 0)) {
      vocabulary ??= new Set([...catalog.flatMap((e) => e.tokens), ...SYNONYMS.keys()]);
      const fixed = corrections(word, vocabulary);
      match = catalog.map((e) => Math.max(0, ...fixed.map((w) => wordMatch(w, e))) * TYPO_FACTOR);
    }
    const found = match.filter((m) => m > 0).length;
    // A word the library does not know can't choose between pictures.
    if (found === 0) {
      known = false;
      continue;
    }
    const weight = Math.log(1 + catalog.length / found);
    match.forEach((m, i) => {
      total[i] = (total[i] ?? 0) + m * weight;
      if (m === 0) everyWord[i] = false;
    });
  }

  const pinned = APP_NAMES.get(typed.join(' '));
  const asked = new Set(meaning(typed).flatMap((w) => [w, ...(SYNONYMS.get(w) ?? [])]));
  const scored = catalog.map((exercise, i) => {
    // Between equals, the title with the fewest words nobody asked for ("Barbell Squat" before "Front Squat to Bench").
    const plain = exercise.titleTokens.filter((t) => asked.has(t)).length / Math.max(1, exercise.titleTokens.length);
    return { exercise, every: everyWord[i] ?? false, pin: exercise.exerciseKey === pinned?.key, score: (total[i] ?? 0) * (1 + 0.2 * plain) };
  });
  const best = Math.max(0, ...scored.map((s) => s.score));
  // When the best one has every word, only those with every word are listed.
  const whole = best > 0 && scored.some((s) => s.every && s.score === best);
  const found = scored
    .filter((s) => s.pin || (s.score > 0 && s.score >= best * NEAR && (s.every || !whole)))
    .sort((a, b) => Number(b.pin) - Number(a.pin) || b.score - a.score || byTitle(a.exercise, b.exercise))
    .map((s) => s.exercise);
  const pinnedSame = pinned?.same === true && scored.some((s) => s.pin);
  return { results: found.filter(passes), closest: found.length > 0 && !(known && whole) && !pinnedSame, unfiltered: found.length };
}

export function filterCatalog(catalog: readonly CatalogExercise[], query: string, muscle: MuscleGroup | null, equipment: EquipmentKind | null): readonly CatalogExercise[] {
  return searchCatalog(catalog, query, muscle, equipment).results;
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
    for (const part of text) for (const w of meaning(words(part, Number.MAX_SAFE_INTEGER))) tokens.add(w);
    const titleTokens = meaning(words(first.title, Number.MAX_SAFE_INTEGER));
    // The library never says "flat": a bench press that is not incline or decline is.
    if (titleTokens.includes('bench') && titleTokens.includes('press') && !titleTokens.includes('incline') && !titleTokens.includes('decline')) titleTokens.push('flat');
    for (const w of titleTokens) tokens.add(w);
    out.push({
      exerciseKey,
      title: first.title,
      frames,
      muscles: muscleGroups(list.flatMap((r) => r.muscleGroups)),
      equipment: equipmentKinds(list.flatMap((r) => r.equipment)),
      tokens: [...tokens],
      titleTokens,
    });
  }
  return out;
}
