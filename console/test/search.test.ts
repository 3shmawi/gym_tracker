import { describe, expect, it } from 'vitest';
import { relativeParts } from '../src/core/relative';
import { DAY_MS, filterGyms, normalizeSearch, renewal, type Filter } from '../src/core/search';
import type { GymRow } from '../src/core/shapes';

const NOW = Date.parse('2026-12-28T12:00:00Z');
const at = (days: number, ms = 0) => new Date(NOW + days * DAY_MS + ms).toISOString();
const gym = (change: Partial<GymRow>): GymRow => ({
  id: 'x',
  name: 'Sample',
  kind: 'gym',
  demo: false,
  owner: null,
  ownerPending: false,
  license: null,
  trialUntil: null,
  cloudUntil: null,
  members: 0,
  createdAt: at(-100),
  lastActivity: at(0),
  ...change,
});
const found = (rows: GymRow[], filter: Filter = 'all', search = '', demo = false) => filterGyms(rows, { filter, search, demo }, NOW).map((g) => g.name);

it.each([
  ['أحمد', 'احمد'],
  ['إسلام', 'اسلام'],
  ['آمال', 'امال'],
  ['ٱلنور', 'النور'],
  ['مُحَمَّدٌ', 'محمد'],
  ['جـــيم', 'جيم'],
  ['مستشفى', 'مستشفي'],
  ['صالة', 'صاله'],
  ['  Power HOUSE ', 'power house'],
])('%s is searched as %s', (from, to) => {
  expect(normalizeSearch(from)).toBe(to);
});

describe('the search', () => {
  const rows = [gym({ name: 'صالة الأبطال', owner: 'Sample Owner' }), gym({ name: 'Other', owner: 'إيمان' })];
  it('looks at the name and the owner, ignoring case and spelling variants', () => {
    expect(found(rows, 'all', 'الابطال')).toEqual(['صالة الأبطال']);
    expect(found(rows, 'all', 'صاله')).toEqual(['صالة الأبطال']);
    expect(found(rows, 'all', 'SAMPLE own')).toEqual(['صالة الأبطال']);
    expect(found(rows, 'all', 'ايمان')).toEqual(['Other']);
    expect(found(rows, 'all', '.*')).toEqual([]);
    expect(found(rows, 'all', '   ')).toHaveLength(2);
  });
});

describe('the filters', () => {
  it('by type, and demos only when asked', () => {
    const rows = [gym({ name: 'g' }), gym({ name: 'c', kind: 'coach' }), gym({ name: 'd', demo: true })];
    expect(found(rows)).toEqual(['g', 'c']);
    expect(found(rows, 'gym')).toEqual(['g']);
    expect(found(rows, 'coach')).toEqual(['c']);
    expect(found(rows, 'gym', '', true)).toEqual(['g', 'd']);
  });

  it('renews within 30 days: the trial end for a trial, else Cloud, passed dates too', () => {
    const rows = [
      gym({ name: 'at30', cloudUntil: at(30) }),
      gym({ name: 'after30', cloudUntil: at(30, 1) }),
      gym({ name: 'passed', cloudUntil: at(-60) }),
      gym({ name: 'none' }),
      gym({ name: 'trial', license: 'trial', trialUntil: at(5), cloudUntil: at(300) }),
      gym({ name: 'trial later', license: 'trial', trialUntil: at(90), cloudUntil: at(1) }),
      gym({ name: 'paid', license: 'perpetual', trialUntil: at(5), cloudUntil: at(300) }),
    ];
    expect(found(rows, 'renews')).toEqual(['at30', 'passed', 'trial']);
    expect(renewal(rows[4]!)).toBe(at(5));
    expect(renewal(rows[6]!)).toBe(at(300));
  });

  it('quiet for 14 days: by last activity, else by the day it was added', () => {
    const rows = [
      gym({ name: 'at14', lastActivity: at(-14) }),
      gym({ name: 'older', lastActivity: at(-14, -1) }),
      gym({ name: 'new, nothing yet', lastActivity: null, createdAt: at(-3) }),
      gym({ name: 'old, nothing yet', lastActivity: null }),
    ];
    expect(found(rows, 'quiet')).toEqual(['older', 'old, nothing yet']);
  });
});

it.each([
  [0, [0, 'minute']],
  [59, [0, 'minute']],
  [60, [-1, 'minute']],
  [3599, [-59, 'minute']],
  [3600, [-1, 'hour']],
  [86_399, [-23, 'hour']],
  [86_400, [-1, 'day']],
  [30 * 86_400, [-1, 'month']],
  [365 * 86_400, [-1, 'year']],
  [-500, [0, 'minute']],
])('%i seconds ago is %j', (seconds, parts) => {
  expect(relativeParts(NOW - seconds * 1000, NOW)).toEqual(parts);
});
