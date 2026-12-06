import { describe, expect, it } from 'vitest';
import { LIBRARY } from '../src/exercises/library';
import { groupIntoSections, placeOf, SECTION_ORDER, SUB_SECTIONS } from '../src/exercises/sections';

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
