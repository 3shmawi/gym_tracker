import { OFFERED_LIBRARY } from '../src/exercises/catalog';
import { describe, expect, it } from 'vitest';
import { LIBRARY } from '../src/exercises/library';
import { arrangeForGym, groupIntoSections, placeOf, SECTION_ORDER, SUB_SECTIONS } from '../src/exercises/sections';
import { EMPTY_GYM_DATA, type GymSectionsData } from '../src/exercises/gymSections';
import { gymEx, placement, sampleData, SEC, section } from './fakeSections';

const mapped = SECTION_ORDER.flatMap((muscle) => SUB_SECTIONS[muscle].flatMap((g) => g.ids.map((id) => ({ id, muscle }))));

describe('exercise sections map', () => {
  it('places every library id exactly once', () => {
    for (const e of LIBRARY) {
      const n = mapped.filter((x) => x.id === e.id).length;
      expect(n, `library exercise "${e.id}" needs one place in SUB_SECTIONS (found ${n})`).toBe(1);
    }
  });

  it('has no unknown or duplicate ids', () => {
    const known = new Set(LIBRARY.map((e) => e.id));
    const seen = new Set<string>();
    for (const { id } of mapped) {
      expect(known.has(id), `"${id}" is in SUB_SECTIONS but not in LIBRARY`).toBe(true);
      expect(seen.has(id), `"${id}" appears twice in SUB_SECTIONS`).toBe(false);
      seen.add(id);
    }
  });

  it('puts each id in the section of its muscle', () => {
    for (const e of LIBRARY) expect(placeOf(e.id)?.muscle, e.id).toBe(e.muscle);
  });
});

describe('groupIntoSections', () => {
  it('orders sections, hides empty ones, and puts unknown ids last in input order', () => {
    const items = [{ id: 'ex-b' }, { id: 'plank' }, { id: 'leg_curl' }, { id: 'unknown' }, { id: 'barbell_squat' }, { id: 'ex-a' }];
    const out = groupIntoSections(items);
    expect(out.map((s) => s.id)).toEqual(['legs', 'core', 'own']);
    expect(out[2]?.items.map((i) => i.id)).toEqual(['ex-b', 'unknown', 'ex-a']);
    expect(out[2]?.groups).toEqual([]);
    expect(out[0]?.groups.map((g) => g.sub)).toEqual(['legs_quads', 'legs_hamstrings']);
  });

  it('full library: library order, core has 1 group, legs has 3', () => {
    const out = groupIntoSections(LIBRARY);
    expect(out.map((s) => s.id)).toEqual([...SECTION_ORDER]);
    expect(out.find((s) => s.id === 'core')?.groups).toHaveLength(1);
    expect(out.find((s) => s.id === 'legs')?.groups).toHaveLength(3);
  });
});

// ---------------------------------------------------------------------------
// Phase 2: the gym's own sections on top of the built-in ones
// ---------------------------------------------------------------------------


const item = (id: string) => ({ id });
const LIB = LIBRARY.map((e) => item(e.id));
const keys = (list: readonly { key: string }[]) => list.map((s) => s.key);
const idsOf = (s: { items: readonly { id: string }[] }) => s.items.map((i) => i.id);

describe('arrangeForGym', () => {
  it('is the phase 1 grouping without gym data', () => {
    const items = [...LIB, item('ex-abc123')];
    for (const data of [null, EMPTY_GYM_DATA]) {
      const arranged = arrangeForGym(items, data);
      const phase1 = groupIntoSections(items);
      expect(keys(arranged)).toEqual(phase1.map((s) => s.id));
      expect(arranged.map((s) => idsOf(s))).toEqual(phase1.map((s) => s.items.map((i) => i.id)));
      expect(arranged.map((s) => s.groups.map((g) => g.items.length))).toEqual(phase1.map((s) => s.groups.map((g) => g.items.length)));
    }
  });

  it('puts the gym sections first, in their order, sub-sections inside, then the muscles, written by you, hidden', () => {
    const data: GymSectionsData = {
      ...sampleData(),
      placements: [placement('plank', null, true), placement('abs', SEC.glutes)],
    };
    const items = [...LIB, item('ex-abc123'), item('ex-hide999'), item('gx_rowing01'), item('gx_bridge01')];
    const arranged = arrangeForGym(items, { ...data, placements: [...data.placements, placement('ex-hide999', null, true)] });
    expect(keys(arranged)).toEqual([`gym-${SEC.warm}`, `gym-${SEC.glutes}`, 'chest', 'back', 'shoulders', 'legs', 'arms', 'cardio', 'own', 'hidden']);
    expect(arranged.map((s) => s.kind)).toEqual(['gym', 'gym', 'muscle', 'muscle', 'muscle', 'muscle', 'muscle', 'muscle', 'own', 'hidden']);
    expect(idsOf(arranged[0] as never)).toEqual(['gx_rowing01']);
    // Glutes: its own gym exercise first, then the library exercise moved into it.
    expect(idsOf(arranged[1] as never)).toEqual(['gx_bridge01', 'abs']);
    // Core lost both abs (moved) and plank (hidden).
    expect(arranged.find((s) => s.key === 'core')).toBeUndefined();
    expect(arranged.find((s) => s.key === 'hidden')?.items.map((i) => i.id)).toEqual(['plank', 'ex-hide999']);
    expect(arranged.find((s) => s.key === 'own')?.items.map((i) => i.id)).toEqual(['ex-abc123']);
  });

  it('has no Cardio section for what the pages offer (not offered on the web yet)', () => {
    const arranged = arrangeForGym(OFFERED_LIBRARY, sampleData());
    expect(arranged.find((x) => x.key === 'cardio')).toBeUndefined();
    expect(OFFERED_LIBRARY).toHaveLength(LIBRARY.length - 8);
  });

  it('shows a section\'s own exercises first, under no sub-heading, then its sub-sections', () => {
    const data = sampleData();
    data.exercises.push(gymEx('gx_direct01', SEC.warm, 'Jumping jacks'));
    const arranged = arrangeForGym([item('gx_rowing01'), item('gx_direct01')], data);
    const warm = arranged[0];
    expect(warm?.groups.map((g) => g.heading.kind)).toEqual(['none', 'gym']);
    expect(warm?.groups.map((g) => g.items.map((i) => i.id))).toEqual([['gx_direct01'], ['gx_rowing01']]);
    expect(warm?.groups[1]?.heading).toMatchObject({ kind: 'gym', section: { id: SEC.cardio } });
  });

  it('orders gym exercises by position, then the moved ones in the order given', () => {
    const data: GymSectionsData = {
      sections: [section(SEC.glutes, null, 'Glutes', 'مؤخرة', 1)],
      exercises: [gymEx('gx_second01', SEC.glutes, 'B', { position: 2 }), gymEx('gx_first001', SEC.glutes, 'A', { position: 1 })],
      placements: [placement('leg_press', SEC.glutes), placement('abs', SEC.glutes)],
    };
    const arranged = arrangeForGym([item('abs'), item('gx_second01'), item('leg_press'), item('gx_first001')], data);
    expect(idsOf(arranged[0] as never)).toEqual(['gx_first001', 'gx_second01', 'abs', 'leg_press']);
  });

  it('leaves out an archived gym exercise, one of an unknown section and one with no row', () => {
    const data = sampleData();
    data.exercises.push(gymEx('gx_archived1', SEC.glutes, 'Old', { archived: true }), gymEx('gx_orphan001', '51000000-0000-4000-8000-0000000000ff', 'Lost'));
    const arranged = arrangeForGym([item('gx_archived1'), item('gx_orphan001'), item('gx_nowhere01'), item('gx_bridge01')], data);
    expect(arranged.flatMap((s) => idsOf(s))).toEqual(['gx_bridge01']);
  });

  it('treats a move into an unknown section as not moved, and hidden as stronger than a move', () => {
    const data: GymSectionsData = {
      ...sampleData(),
      placements: [placement('abs', '51000000-0000-4000-8000-0000000000ff'), placement('plank', SEC.glutes, true)],
    };
    const arranged = arrangeForGym([item('abs'), item('plank')], data);
    expect(keys(arranged)).toEqual(['core', 'hidden']);
    expect(arranged[1]?.items.map((i) => i.id)).toEqual(['plank']);
  });

  it('drops hidden items when asked (the plan editor\'s picker)', () => {
    const data: GymSectionsData = { ...sampleData(), placements: [placement('plank', null, true)] };
    const arranged = arrangeForGym([item('plank'), item('abs')], data, { hidden: 'drop' });
    expect(keys(arranged)).toEqual(['core']);
    expect(arranged[0]?.items.map((i) => i.id)).toEqual(['abs']);
  });

  it('hides empty gym sections, unless asked to keep them', () => {
    const data = sampleData();
    const hiddenEmpty = arrangeForGym([item('gx_rowing01')], data);
    expect(keys(hiddenEmpty)).toEqual([`gym-${SEC.warm}`]);
    const kept = arrangeForGym([item('gx_rowing01')], data, { keepEmptyGym: true });
    expect(keys(kept)).toEqual([`gym-${SEC.warm}`, `gym-${SEC.glutes}`, `gym-${SEC.empty}`]);
    expect(kept[2]?.items).toEqual([]);
    expect(kept[1]?.groups).toEqual([]);
  });

  it('keeps an empty sub-section in a kept section, and drops it otherwise', () => {
    const data: GymSectionsData = {
      sections: [section(SEC.warm, null, 'Warm-up', 'إحماء', 1), section(SEC.cardio, SEC.warm, 'Cardio', 'كارديو', 1)],
      exercises: [],
      placements: [],
    };
    expect(arrangeForGym([], data)).toEqual([]);
    const kept = arrangeForGym([], data, { keepEmptyGym: true });
    expect(kept[0]?.groups.map((g) => [g.heading.kind, g.items.length])).toEqual([['gym', 0]]);
  });

  it('keeps a section whose only content is in a sub-section even when empty ones are dropped', () => {
    const arranged = arrangeForGym([item('gx_rowing01')], sampleData());
    expect(arranged[0]?.groups.map((g) => g.heading.kind)).toEqual(['gym']);
  });

  it('never loses or repeats an item', () => {
    const data: GymSectionsData = { ...sampleData(), placements: [placement('plank', null, true), placement('abs', SEC.glutes), placement('ex-m1', SEC.warm)] };
    const items = [...LIB, item('ex-m1'), item('ex-m2'), item('gx_rowing01'), item('gx_bridge01')];
    const shown = arrangeForGym(items, data).flatMap((s) => idsOf(s));
    expect(shown.length).toBe(new Set(shown).size);
    expect([...shown].sort()).toEqual(items.map((i) => i.id).sort());
  });

  it('shows hostile gym names as data (it only returns them)', () => {
    const data: GymSectionsData = { sections: [section(SEC.warm, null, '<img src=x onerror=alert(1)>', '<b>x</b>', 1)], exercises: [], placements: [] };
    const arranged = arrangeForGym([], data, { keepEmptyGym: true });
    expect(arranged[0]?.gym?.name.en).toBe('<img src=x onerror=alert(1)>');
  });
});
