import { describe, expect, it } from 'vitest';
import { parsePath, pathOf } from '../src/app/router';
import { routeAllowed } from '../src/app/access';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import {
  addDays, bestBucket, bucketDays, changeOf, dayLabel, isDay, isGood, lengthOf, parseRangeQuery, presetOf, presetRange, previousRange, rangeLabel, rangeProblem, resolveRange, todayIn, weekStart,
} from '../src/desk-owner/ranges';
import { ReportCache, CACHE_MAX_AGE_MS, CACHE_SIZE } from '../src/desk-owner/reportCache';
import { range } from './moneyFixtures';

const ID = '0b1c2d3e-4f50-4a6b-8c7d-9e0f1a2b3c4d';
// 2026-12-14 is a Monday; its Saturday week starts on 2026-12-12.
const TODAY = '2026-12-14';

describe('days', () => {
  it('knows real calendar days only', () => {
    expect(isDay('2024-02-29')).toBe(true);
    expect(isDay('2026-02-29')).toBe(false);
    expect(isDay('2026-13-01')).toBe(false);
    expect(isDay('2026-1-1')).toBe(false);
    expect(isDay("2026-11-01'; drop table x;--")).toBe(false);
    expect(addDays('2024-02-28', 2)).toBe('2024-03-01');
    expect(lengthOf({ from: '2026-11-01', to: '2026-11-30' })).toBe(30);
  });
  it('weeks start on Saturday', () => {
    expect(weekStart('2026-12-12')).toBe('2026-12-12'); // a Saturday
    expect(weekStart('2026-12-13')).toBe('2026-12-12'); // Sunday
    expect(weekStart('2026-12-18')).toBe('2026-12-12'); // Friday
    expect(weekStart('2026-12-19')).toBe('2026-12-19');
  });
  it('tells today in the gym zone', () => {
    const at = new Date('2026-12-14T22:30:00Z');
    expect(todayIn('Africa/Cairo', at)).toBe('2026-12-15');
    expect(todayIn('America/Los_Angeles', at)).toBe('2026-12-14');
    expect(isDay(todayIn('Not/AZone', at))).toBe(true);
  });
});

describe('presets and their previous period', () => {
  it('lists the presets', () => {
    expect(presetRange('today', TODAY)).toEqual({ from: TODAY, to: TODAY });
    expect(presetRange('yesterday', TODAY)).toEqual({ from: '2026-12-13', to: '2026-12-13' });
    expect(presetRange('this_week', TODAY)).toEqual({ from: '2026-12-12', to: TODAY });
    expect(presetRange('last_week', TODAY)).toEqual({ from: '2026-12-05', to: '2026-12-11' });
    expect(presetRange('this_month', TODAY)).toEqual({ from: '2026-12-01', to: TODAY });
    expect(presetRange('last_month', TODAY)).toEqual({ from: '2026-11-01', to: '2026-11-30' });
    expect(presetRange('custom', TODAY)).toBeNull();
    expect(presetRange('last_month', '2026-01-10')).toEqual({ from: '2025-12-01', to: '2025-12-31' });
  });
  it('compares today with yesterday and a custom range with the same number of days before it', () => {
    expect(previousRange({ from: TODAY, to: TODAY }, '2026-12-20')).toEqual({ from: '2026-12-13', to: '2026-12-13' });
    expect(previousRange({ from: '2026-11-10', to: '2026-11-16' }, TODAY)).toEqual({ from: '2026-11-03', to: '2026-11-09' });
  });
  it('compares a week with the week before up to the same weekday', () => {
    expect(previousRange({ from: '2026-12-12', to: TODAY }, TODAY)).toEqual({ from: '2026-12-05', to: '2026-12-07' });
    expect(previousRange({ from: '2026-12-05', to: '2026-12-11' }, TODAY)).toEqual({ from: '2026-11-28', to: '2026-12-04' });
  });
  it('compares a month with the previous calendar month (March against February, leap years)', () => {
    expect(previousRange({ from: '2026-03-01', to: '2026-03-31' }, '2026-04-15')).toEqual({ from: '2026-02-01', to: '2026-02-28' });
    expect(previousRange({ from: '2024-03-01', to: '2024-03-31' }, '2024-04-15')).toEqual({ from: '2024-02-01', to: '2024-02-29' });
    expect(previousRange({ from: '2026-01-01', to: '2026-01-31' }, '2026-02-15')).toEqual({ from: '2025-12-01', to: '2025-12-31' });
  });
  it('compares "this month" on the 31st with a shorter month by its last day', () => {
    expect(previousRange({ from: '2026-03-01', to: '2026-03-31' }, '2026-03-31')).toEqual({ from: '2026-02-01', to: '2026-02-28' });
    expect(previousRange({ from: '2026-05-01', to: '2026-05-31' }, '2026-05-31')).toEqual({ from: '2026-04-01', to: '2026-04-30' });
    expect(previousRange({ from: '2026-12-01', to: TODAY }, TODAY)).toEqual({ from: '2026-11-01', to: '2026-11-14' });
  });
  it('has no previous period when it would end before 2020, and clamps one that starts before', () => {
    expect(previousRange({ from: '2020-01-01', to: '2020-01-10' }, TODAY)).toBeNull();
    expect(previousRange({ from: '2020-01-05', to: '2020-01-20' }, TODAY)).toEqual({ from: '2020-01-01', to: '2020-01-04' });
  });
  it('never gives a previous range the server would refuse', () => {
    for (const r of [{ from: '2025-12-01', to: '2026-12-01' }, { from: '2026-12-01', to: TODAY }, { from: TODAY, to: TODAY }]) {
      const p = previousRange(r, TODAY);
      expect(p).not.toBeNull();
      expect(p && p.to < r.from && p.from <= p.to && lengthOf(p) <= 366).toBe(true);
    }
  });
  it('names the chip a range is', () => {
    expect(presetOf({ from: '2026-12-01', to: TODAY }, TODAY)).toBe('this_month');
    expect(presetOf({ from: TODAY, to: TODAY }, TODAY)).toBe('today');
    expect(presetOf({ from: '2026-11-02', to: '2026-11-20' }, TODAY)).toBe('custom');
    // Two presets with one range (the first day of a week): the tapped chip stays on.
    const first = presetRange('this_week', TODAY);
    if (first) {
      const week = presetRange('this_week', first.from);
      expect(week).toEqual({ from: first.from, to: first.from });
      expect(presetOf({ from: first.from, to: first.from }, first.from)).toBe('today');
      expect(presetOf({ from: first.from, to: first.from }, first.from, 'this_week')).toBe('this_week');
      expect(presetOf({ from: first.from, to: first.from }, first.from, 'yesterday')).toBe('today');
      expect(presetOf({ from: first.from, to: first.from }, first.from, 'custom')).toBe('today');
    }
  });
});

describe('the 366-day rule and the address', () => {
  it('checks a typed range', () => {
    expect(rangeProblem('2025-12-14', TODAY, TODAY)).toBeNull(); // 366 days
    expect(rangeProblem('2025-12-13', TODAY, TODAY)).toBe('too_long'); // 367 days
    expect(rangeProblem('2026-12-02', '2026-12-01', TODAY)).toBe('order');
    expect(rangeProblem('', '2026-12-01', TODAY)).toBe('incomplete');
    expect(rangeProblem('2026-02-30', '2026-12-01', TODAY)).toBe('incomplete');
    expect(rangeProblem('2019-12-31', '2020-01-02', TODAY)).toBe('too_early');
    expect(rangeProblem('2026-12-01', '2026-12-15', TODAY)).toBe('future');
  });
  it('falls back to this month for a missing, malformed, too long or future range', () => {
    const month = { from: '2026-12-01', to: TODAY };
    expect(resolveRange(undefined, undefined, TODAY)).toEqual(month);
    expect(resolveRange('2026-11-01', undefined, TODAY)).toEqual(month);
    expect(resolveRange('2025-01-01', '2026-12-01', TODAY)).toEqual(month);
    expect(resolveRange('x', 'y', TODAY)).toEqual(month);
    expect(resolveRange('2026-12-01', '2027-01-01', TODAY)).toEqual(month);
    expect(resolveRange('2026-11-01', '2026-11-30', TODAY)).toEqual({ from: '2026-11-01', to: '2026-11-30' });
  });
  it('round-trips the query string through the router', () => {
    const route = { name: 'money' as const, gymId: ID, from: '2026-11-01', to: '2026-11-30' };
    expect(pathOf(route)).toBe(`/g/${ID}/money?from=2026-11-01&to=2026-11-30`);
    expect(parsePath(`/g/${ID}/money`, '?from=2026-11-01&to=2026-11-30')).toEqual(route);
    expect(parsePath(`/g/${ID}/money`)).toEqual({ name: 'money', gymId: ID });
    expect(pathOf({ name: 'money', gymId: ID })).toBe(`/g/${ID}/money`);
    expect(parsePath(`/g/${ID}/money/`, '?from=2026-11-01&to=2026-11-30').name).toBe('money');
  });
  it('drops a bad or too long range from the address, and never lets the path wander', () => {
    for (const search of ['?from=2026-11-30&to=2026-11-01', '?from=2025-01-01&to=2026-12-01', '?from=<script>&to=x', '?from=2026-11-01', '?from=2019-01-01&to=2019-02-01', '?from=2026-02-30&to=2026-03-01', '?from[]=1&to=2']) {
      expect(parseRangeQuery(search), search).toEqual({});
      expect(parsePath(`/g/${ID}/money`, search)).toEqual({ name: 'money', gymId: ID });
    }
    for (const bad of [`/g/x/money`, `/g/${ID}/money/extra`, `/g/${ID.toUpperCase()}/money`, `/g/${ID}//money`, `/g/${ID}/money%2f..`]) {
      expect(parsePath(bad).name, bad).toBe('not_found');
    }
  });
  it('is the owner\'s and the captain with desk_reports\'', () => {
    const route = { name: 'money' as const, gymId: ID };
    expect(routeAllowed(route, { role: 'owner', permissions: new Set() })).toBe(true);
    expect(routeAllowed(route, { role: 'captain', permissions: new Set(['desk_reports' as const]) })).toBe(true);
    expect(routeAllowed(route, { role: 'captain', permissions: ALL_PERMISSIONS })).toBe(false);
  });
});

describe('labels', () => {
  it('writes ranges with Western digits in both languages', () => {
    const year = String(new Date().getUTCFullYear());
    expect(rangeLabel('en', { from: `${year}-10-01`, to: `${year}-10-14` })).toMatch(/Oct.*1.*14|1.*14.*Oct/);
    expect(rangeLabel('ar', { from: `${year}-10-01`, to: `${year}-10-14` })).toMatch(/1.*14|14.*1/);
    expect(rangeLabel('en', { from: `${year}-10-05`, to: `${year}-10-05` })).toMatch(/Oct/);
    expect(rangeLabel('en', { from: '2025-12-01', to: '2025-12-31' })).toContain('2025');
    expect(dayLabel('ar', '2026-11-12')).toMatch(/12/);
    expect(dayLabel('ar', '2026-11-12')).not.toMatch(/[٠-٩]/);
  });
});

describe('change', () => {
  it('is a whole percent and only when the previous value is not 0', () => {
    expect(changeOf(112, 100)).toEqual({ percent: 12, direction: 'up' });
    expect(changeOf(88, 100)).toEqual({ percent: -12, direction: 'down' });
    expect(changeOf(100, 100)).toEqual({ percent: 0, direction: 'same' });
    expect(changeOf(5, 0)).toBeNull();
  });
  it('reads a negative previous value against its size', () => {
    expect(changeOf(-50, -100)).toEqual({ percent: 50, direction: 'up' });
    expect(changeOf(10, -100)).toEqual({ percent: 110, direction: 'up' });
  });
  it('turns the colour round for money out', () => {
    const up = changeOf(120, 100);
    const down = changeOf(80, 100);
    const same = changeOf(100, 100);
    if (!up || !down || !same) throw new Error('changes');
    expect(isGood(up, false)).toBe(true);
    expect(isGood(up, true)).toBe(false);
    expect(isGood(down, true)).toBe(true);
    expect(isGood(same, true)).toBeNull();
  });
});

describe('the chart buckets', () => {
  const days = (n: number, from = '2026-01-01') => Array.from({ length: n }, (_, i) => ({ date: addDays(from, i), in: 100, refunds: 10, out: 20, net: 70 }));
  it('is one bucket per day up to 62 days and per Saturday week over it', () => {
    expect(bucketDays(days(62))).toHaveLength(62);
    const weeks = bucketDays(days(63));
    expect(weeks.every((b) => b.weekly)).toBe(true);
    expect(weeks.reduce((n, b) => n + b.in, 0)).toBe(6300);
    // 2026-01-01 is a Thursday: the first bucket holds the Thursday and the Friday only.
    expect(weeks[0]).toMatchObject({ date: '2026-01-01', in: 200, out: 40, refunds: 20, net: 140 });
    expect(weeks[1]).toMatchObject({ date: '2026-01-03', in: 700 });
  });
  it('finds the best bucket, the first one on a tie, none when nothing came in', () => {
    const best = bestBucket(bucketDays([{ date: '2026-11-01', in: 0, refunds: 0, out: 0, net: 0 }, { date: '2026-11-02', in: 9, refunds: 0, out: 0, net: 9 }, { date: '2026-11-03', in: 9, refunds: 0, out: 0, net: 9 }]));
    expect(best?.date).toBe('2026-11-02');
    expect(bestBucket(bucketDays([{ date: '2026-11-01', in: 0, refunds: 0, out: 0, net: 0 }]))).toBeNull();
  });
});

describe('the in-memory cache', () => {
  const r = range();
  const k = (n: number) => ReportCache.key(ID, { from: '2026-11-01', to: `2026-11-${String(n).padStart(2, '0')}` }, null);
  it('keeps the last 5 replies and the newest wins', () => {
    const cache = new ReportCache();
    for (let n = 1; n <= CACHE_SIZE + 2; n++) cache.set(k(n), r);
    expect(cache.size).toBe(CACHE_SIZE);
    expect(cache.get(k(1))).toBeNull();
    expect(cache.get(k(CACHE_SIZE + 2))).toBe(r);
  });
  it('forgets old replies, and everything on clear', () => {
    const cache = new ReportCache();
    cache.set(k(1), r, 1000);
    expect(cache.get(k(1), 1000 + CACHE_MAX_AGE_MS)).toBe(r);
    expect(cache.get(k(1), 1001 + CACHE_MAX_AGE_MS)).toBeNull();
    cache.set(k(2), r);
    cache.clear();
    expect(cache.size).toBe(0);
  });
  it('keys by gym, range and previous range', () => {
    expect(ReportCache.key(ID, { from: 'a', to: 'b' }, { from: 'c', to: 'd' })).not.toBe(ReportCache.key(ID, { from: 'a', to: 'b' }, null));
    expect(ReportCache.key('x', { from: 'a', to: 'b' }, null)).not.toBe(ReportCache.key('y', { from: 'a', to: 'b' }, null));
  });
});
