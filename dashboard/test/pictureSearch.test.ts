import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { APP_DRAWINGS } from '../src/exercises/appDrawings';
import { LIBRARY } from '../src/exercises/library';
import { buildCatalog, editDistance, EQUIPMENT_KINDS, equipmentKinds, filterCatalog, MUSCLE_GROUPS, muscleGroups, normalizeText, searchCatalog, tokenize, type CatalogExercise, type CatalogRowLike } from '../src/exercises/pictureSearch';
import type { CatalogPicture } from '../src/exercises/types';

const key = (n: number) => `ek-${String(n).padStart(4, '0')}`;
const pic = (n: number, frame: 'tension' | 'relaxation', title: string): CatalogPicture => ({ publicId: `exercises/${key(n)}-${frame}`, exerciseKey: key(n), frame, title });

function rows(n: number, title: string, keywords: string[], muscles: string[], equipment: string[]): CatalogRowLike[] {
  // Relaxation first on purpose: buildCatalog puts tension first.
  return (['relaxation', 'tension'] as const).map((frame) => ({ picture: pic(n, frame, title), keywords, muscleGroups: muscles, equipment }));
}

const CATALOG: CatalogExercise[] = buildCatalog([
  ...rows(55, 'Dumbbell Bench Press', ['dumbbell', 'press', 'bench', 'chest', 'دمبل', 'صدر'], ['chest'], ['dumbbell', 'flat bench']),
  ...rows(56, 'Incline Dumbbell Press', ['incline', 'dumbbell', 'press', 'chest', 'دمبل', 'صدر'], ['chest'], ['dumbbell', 'bench: incline']),
  ...rows(57, 'Barbell Squat', ['barbell', 'squat', 'legs', 'رجل', 'سكوات'], ['legs'], ['barbell']),
  ...rows(58, 'Leg Press', ['leg', 'press', 'legs', 'machine', 'رجل'], ['legs'], ['machine']),
  ...rows(59, 'Cable Fly', ['cable', 'fly', 'chest', 'صدر', 'كابل'], ['chest'], ['cable']),
  ...rows(60, 'Barbell Curl', ['barbell', 'curl', 'biceps', 'arms', 'باي'], ['arms'], ['barbell']),
  ...rows(61, 'Crunch', ['crunch', 'abs', 'core', 'بطن'], ['core'], ['body']),
]);
const titles = (list: readonly CatalogExercise[]) => list.map((e) => e.title);
const find = (q: string, muscle: Parameters<typeof filterCatalog>[2] = null, equipment: Parameters<typeof filterCatalog>[3] = null) => titles(filterCatalog(CATALOG, q, muscle, equipment));

describe('normalizeText', () => {
  it('folds Arabic letter variants', () => {
    expect(normalizeText('أرجل إدفع آلة ٱسم')).toBe('ارجل ادفع اله اسم');
    expect(normalizeText('ساعة مستشفى مؤمن شائع')).toBe('ساعه مستشفي مومن شايع');
  });
  it('removes diacritics and tatweel', () => {
    expect(normalizeText('صَدْرٌ')).toBe('صدر');
    expect(normalizeText('صـــدر')).toBe('صدر');
    expect(normalizeText('Café')).toBe('cafe');
  });
  it('turns Arabic-Indic digits into digits and lower-cases', () => {
    expect(normalizeText('٣٤ ۵۶ ABC')).toBe('34 56 abc');
  });
});

describe('tokenize', () => {
  it('splits, dedupes and lower-cases', () => {
    expect(tokenize('Bench  PRESS, press!')).toEqual(['bench', 'press']);
  });
  it('gives nothing for non-strings', () => {
    expect(tokenize(42)).toEqual([]);
    expect(tokenize(null)).toEqual([]);
    expect(tokenize(undefined)).toEqual([]);
  });
  it('caps hostile input: first 200 characters, 8 words, words of ≤ 30', () => {
    expect(tokenize('a '.repeat(5000))).toEqual(['a']);
    expect(tokenize(Array.from({ length: 5000 }, (_, i) => `w${i}`).join(' '))).toHaveLength(8);
    expect(tokenize(`${'x'.repeat(31)} ok`)).toEqual(['ok']);
    expect(tokenize(`${'y'.repeat(190)} tail-word-after-200`)).toEqual(['tail', 'word']);
    expect(tokenize(`${'y '.repeat(99)}zzz`)).toEqual(['y', 'zz']);
  });
  it('treats injection-like text and emoji as plain words', () => {
    expect(tokenize("press') or 1=1; drop table--")).toEqual(['press', 'or', '1', 'drop', 'table']);
    expect(tokenize('💪🔥 <script>alert(1)</script>')).toEqual(['script', 'alert', '1']);
  });
});

describe('editDistance', () => {
  it('counts inserts, deletes, replaces and swaps', () => {
    expect(editDistance('press', 'press')).toBe(0);
    expect(editDistance('dumbel', 'dumbbell')).toBe(2);
    expect(editDistance('dumbell', 'dumbbell')).toBe(1);
    expect(editDistance('pres', 'press')).toBe(1);
    expect(editDistance('prses', 'press')).toBe(1);
    expect(editDistance('cat', 'dog')).toBe(3);
    expect(editDistance('', 'abc')).toBe(3);
  });
  it('stops early above the limit', () => {
    expect(editDistance('abcdefgh', 'zzzzzzzz', 2)).toBe(3);
    expect(editDistance('a', 'abcdef', 2)).toBe(3);
  });
});

describe('equipmentKinds and muscleGroups', () => {
  it('maps the database words to the picker kinds', () => {
    expect(equipmentKinds(['dumbbell', 'Dumbbells', 'flat bench'])).toEqual(['dumbbell', 'other']);
    expect(equipmentKinds(['barbell'])).toEqual(['barbell']);
    expect(equipmentKinds(['bar'])).toEqual(['barbell']);
    expect(equipmentKinds(['cable', 'v-bar'])).toEqual(['cable']);
    expect(equipmentKinds(['smith machine', 'machine: chest', 't-bar machine'])).toEqual(['machine']);
    expect(equipmentKinds(['body', 'pull-up bar', 'parallel bars', 'towel'])).toEqual(['bodyweight']);
    expect(equipmentKinds(['exercise band', 'bosu ball', 'weight plate', 'bench'])).toEqual(['other']);
    expect(equipmentKinds([])).toEqual(['other']);
  });
  it('keeps only known muscles, once', () => {
    expect(muscleGroups(['chest', 'wings', 'chest', 'legs', 'DROP'])).toEqual(['chest', 'legs']);
  });
});

describe('buildCatalog', () => {
  it('groups the frames of an exercise, tension first, with the union of its words', () => {
    const list = buildCatalog([
      { picture: pic(1, 'relaxation', 'Leg Press'), keywords: ['legs'], muscleGroups: ['legs'], equipment: ['machine'] },
      { picture: pic(2, 'tension', 'Crunch'), keywords: ['abs'], muscleGroups: ['core'], equipment: [] },
      { picture: pic(1, 'tension', 'Leg Press'), keywords: ['press', 'machine'], muscleGroups: ['legs', 'core'], equipment: ['machine', 'body'] },
    ]);
    expect(list.map((e) => e.exerciseKey)).toEqual(['ek-0001', 'ek-0002']);
    const first = list[0];
    expect(first?.frames.map((f) => f.frame)).toEqual(['tension', 'relaxation']);
    expect(first?.muscles).toEqual(['legs', 'core']);
    expect(first?.equipment).toEqual(['machine', 'bodyweight']);
    expect(first?.tokens).toEqual(expect.arrayContaining(['leg', 'press', 'machine']));
    expect(new Set(first?.tokens).size).toBe(first?.tokens.length);
    expect(list[1]?.equipment).toEqual(['other']);
  });
});

describe('filterCatalog', () => {
  it('"leg press" finds Leg Press, not Barbell Squat', () => {
    expect(find('leg press')).toEqual(['Leg Press']);
  });
  it('"squat press": none has both, so the rarer word ("squat") decides', () => {
    expect(find('squat press')[0]).toBe('Barbell Squat');
  });
  it('forgives typos and plurals: "dumbel", "dumbells"', () => {
    expect(find('dumbel')).toEqual(['Dumbbell Bench Press', 'Incline Dumbbell Press']);
    expect(find('dumbells')).toEqual(['Dumbbell Bench Press', 'Incline Dumbbell Press']);
  });
  it('partial words: "bench pres" puts Dumbbell Bench Press first', () => {
    expect(find('bench pres')[0]).toBe('Dumbbell Bench Press');
  });
  it('Arabic: صدر, دمبل, and ارجل / أرجل (normalization + synonyms)', () => {
    expect(find('صدر')).toEqual(expect.arrayContaining(['Dumbbell Bench Press', 'Incline Dumbbell Press', 'Cable Fly']));
    expect(find('صدر')).not.toContain('Leg Press');
    expect(find('دمبل').slice(0, 2).sort()).toEqual(['Dumbbell Bench Press', 'Incline Dumbbell Press']);
    expect(find('ارجل').sort()).toEqual(['Barbell Squat', 'Leg Press']);
    expect(find('أرجل').sort()).toEqual(['Barbell Squat', 'Leg Press']);
  });
  it('Arabic for a word only the synonym list knows (كابل, بطن)', () => {
    expect(find('بطن')).toEqual(['Crunch']);
    expect(find('كابل')).toEqual(['Cable Fly']);
  });
  it('a word nothing matches gives nothing ("شيست" may match nothing)', () => {
    expect(find('شيست')).toEqual([]);
    expect(find('zzzzzz')).toEqual([]);
  });
  it('"Flat Dumbbell Press" finds the flat one, not every press', () => {
    const list = find('Flat Dumbbell Press');
    expect(list).toEqual(['Dumbbell Bench Press']);
  });
  it('synonyms across languages: "chest" finds the Arabic-keyword ones and "legs" the leg ones', () => {
    expect(find('pecs')).toEqual(expect.arrayContaining(['Dumbbell Bench Press', 'Cable Fly']));
    expect(find('legs').sort()).toEqual(['Barbell Squat', 'Leg Press']);
  });
  it('filters only: muscle legs, equipment machine, both, none matching', () => {
    expect(find('', 'legs')).toEqual(['Barbell Squat', 'Leg Press']);
    expect(find('', null, 'machine')).toEqual(['Leg Press']);
    expect(find('', 'legs', 'barbell')).toEqual(['Barbell Squat']);
    expect(find('', 'core', 'cable')).toEqual([]);
    expect(find('   ')).toHaveLength(CATALOG.length);
    expect(find('')).toEqual([...find('')].sort((a, b) => a.localeCompare(b, 'en')));
  });
  it('filters apply to a query too', () => {
    expect(find('press', 'legs')).toEqual(['Leg Press']);
    expect(find('dumbbell', 'legs')).toEqual([]);
  });
  it('hostile and huge input is harmless', () => {
    expect(() => filterCatalog(CATALOG, "press') or 1=1; drop table exercise_images; --", null, null)).not.toThrow();
    expect(find("press') or 1=1; drop table exercise_images; --")).toContain('Leg Press');
    expect(() => filterCatalog(CATALOG, 'x'.repeat(10_000), null, null)).not.toThrow();
    // No words at all: the list as it is (the filters alone decide).
    expect(find('💪🔥')).toHaveLength(CATALOG.length);
  });
});

describe('filterCatalog on the real library (migration 0014)', () => {
  const sql = readFileSync('../supabase/migrations/0014_exercise_images_seed.sql', 'utf8');
  const list = (text = '') => [...text.matchAll(/'((?:[^']|'')*)'/g)].map((m) => (m[1] ?? '').replace(/''/g, "'"));
  const ROW = /^ {2}\('(exercises\/[^']+)', '([^']+)', '(tension|relaxation)', '((?:[^']|'')*)', array\[(.*?)\]::text\[\], array\[(.*?)\]::text\[\], array\[.*?\]::text\[\], array\[(.*?)\]::text\[\]/gm;
  const real = buildCatalog(
    [...sql.matchAll(ROW)].map((m) => ({
      picture: { publicId: m[1] ?? '', exerciseKey: m[2] ?? '', frame: m[3] === 'tension' ? 'tension' : 'relaxation', title: (m[4] ?? '').replace(/''/g, "'") },
      keywords: list(m[5]),
      muscleGroups: list(m[6]),
      equipment: list(m[7]),
    })),
  );

  it('reads the whole seed', () => {
    expect(real.length).toBeGreaterThan(250);
  });

  it('"Pec Deck" finds chest flys, not the neck press ("deck" is no typo of "neck")', () => {
    const chest = titles(filterCatalog(real, 'Pec Deck', 'chest', null));
    expect(chest).not.toContain('Barbell Neck Press');
    expect(chest).toContain('Dumbbell Flys');
    expect(chest.length).toBeGreaterThan(5);
    for (const title of titles(filterCatalog(real, 'Pec Deck', 'chest', 'dumbbell'))) expect(chest).toContain(title);
  });

  it('knows the drawing the app uses for its own exercises (same as assets/exercises/manifest.json)', () => {
    const manifest = JSON.parse(readFileSync('../assets/exercises/manifest.json', 'utf8')) as { images: { exercise: string; sourceFile: string; substitute?: boolean }[] };
    const expected = manifest.images.flatMap((i) => {
      const n = /^src\/exercises\/(\d{4})\//.exec(i.sourceFile)?.[1];
      return n ? [[i.exercise, { key: `ek-${n}`, same: i.substitute !== true }]] : [];
    });
    expect(APP_DRAWINGS).toEqual(Object.fromEntries(expected));
  });

  it('the full name of an app exercise, English or Arabic, puts that drawing first', () => {
    for (const e of LIBRARY) {
      const drawing = APP_DRAWINGS[e.id];
      if (!drawing) continue;
      for (const name of [e.en, e.ar]) expect(filterCatalog(real, name, null, null)[0]?.exerciseKey, name).toBe(drawing.key);
    }
  });

  it.each([
    ['dumbbell lunges', 'Lunges: Dumbbell'],
    ['لانج دمبل', 'Lunges: Dumbbell'],
    ['طعن بالدمبل', 'Lunges: Dumbbell'],
    ['pullup', 'Pull Ups'],
    ['pull-up', 'Pull Ups'],
    ['عقله', 'Pull Ups'],
    ['pushups', 'Push Up: Body Weight'],
    ['ترابيس دمبل', 'Shoulder Shrugs: Dumbbell'],
    ['بلانك', 'Side Plank'],
    ['سكوات بار', 'Barbell Squat'],
    ['barbel sqaut', 'Barbell Squat'],
    ['flat barbell press', 'Bench Press: Barbell'],
    ['بنش بار مستوي', 'Bench Press: Barbell'],
    ['شاكوش دمبل باي تمرين', 'Biceps Curl: Dumbbell (Hammer)'],
    ['rope push down', 'Triceps Pushdown: Cable (Rope)'],
    ['رفرفة جانبي دمبل', 'Lateral Dumbbell Raises'],
    ['leg extention', 'Leg Extensions'],
    ['romanian deadlift', 'Romanian Dead Lift'],
  ])('"%s" puts %s first', (text, title) => {
    expect(titles(filterCatalog(real, text, null, null))[0]).toBe(title);
  });

  it('says when there is no such picture and these are only the closest, and what the filters hide', () => {
    expect(searchCatalog(real, 'Leg Press', null, null).closest).toBe(false);
    expect(searchCatalog(real, 'zzzzqq leg press', null, null).closest).toBe(true);
    expect(searchCatalog(real, 'Plank', null, null).results.length).toBeGreaterThan(0);
    expect(searchCatalog(real, 'Leg Press', 'chest', null)).toEqual({ results: [], closest: false, unfiltered: searchCatalog(real, 'Leg Press', null, null).results.length });
    expect(searchCatalog(real, 'zzzzqq', null, null)).toEqual({ results: [], closest: false, unfiltered: 0 });
  });

  it('one more filter only takes away, for the name of every app exercise', () => {
    for (const { en } of LIBRARY) {
      const all = filterCatalog(real, en, null, null);
      for (const muscle of MUSCLE_GROUPS) {
        const some = filterCatalog(real, en, muscle, null);
        expect(some, `${en} / ${muscle}`).toEqual(all.filter((e) => e.muscles.includes(muscle)));
        for (const kind of EQUIPMENT_KINDS) expect(filterCatalog(real, en, muscle, kind), `${en} / ${muscle} / ${kind}`).toEqual(some.filter((e) => e.equipment.includes(kind)));
      }
    }
  });
});
