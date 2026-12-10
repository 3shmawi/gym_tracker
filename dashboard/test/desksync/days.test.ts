import { describe, expect, it } from 'vitest';
import { addDays, businessDate, daysBetween, isDate, isTimeZone, localDate } from '../../src/desksync/days';

describe('days', () => {
  it('adds and subtracts across months, years and leap days', () => {
    expect(addDays('2026-12-31', 1)).toBe('2027-01-01');
    expect(addDays('2028-02-28', 1)).toBe('2028-02-29');
    expect(addDays('2026-03-01', -1)).toBe('2026-02-28');
    expect(daysBetween('2026-12-09', '2026-12-27')).toBe(18);
    expect(daysBetween('2026-12-27', '2026-12-09')).toBe(-18);
    expect(daysBetween('2026-01-01', '2027-01-01')).toBe(365);
  });

  it('knows real dates', () => {
    expect(isDate('2026-02-28')).toBe(true);
    for (const bad of ['2026-02-30', '2026-13-01', '26-01-01', '2026-1-1', '', 5, null, undefined, '2026-12-09T00:00']) expect(isDate(bad)).toBe(false);
  });

  it('knows time zones', () => {
    expect(isTimeZone('Africa/Cairo')).toBe(true);
    expect(isTimeZone('Mars/Base')).toBe(false);
    expect(isTimeZone('')).toBe(false);
  });

  it('turns a UTC instant into the local date', () => {
    const late = Date.UTC(2026, 11, 9, 23, 30);
    expect(localDate(late, 'UTC')).toBe('2026-12-09');
    expect(localDate(late, 'Africa/Cairo')).toBe('2026-12-10');
    expect(businessDate({ clock: () => late }, { time_zone: 'Africa/Cairo' })).toBe('2026-12-10');
  });
});
