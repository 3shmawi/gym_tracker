import { describe, expect, it } from 'vitest';
import { cardioInvalid, distanceText, formatClock, parseKm, parseMeters, parseTime, resolveCardio, switchUnit } from '../src/plans/cardioEntry';

// The rules of lib/features/workout/domain/usecases/cardio_entry.dart.

const value = (n: { value: number | null }) => n.value;
const problem = (n: { problem: string | null }) => n.problem;
const HOSTILE = ['', '   ', 'abc', '<script>', "1' or 1=1", '-5', '+5', '1e9', '0x10', 'Infinity', 'NaN', '5 km', '1.2.3', '9'.repeat(5000), '\u0000', '\u202e5', ':', '::', '1:2:3:4', '5:', ':30', '½', '１２'];

describe('km', () => {
  it.each([['5', 5000], [' 7.25 ', 7250], ['7,25', 7250], ['٧٫٢٥', 7250], ['۵', 5000], ['0.01', 10], ['300', 300_000], ['5.', 5000]])('%s', (text, meters) => {
    expect(value(parseKm(text))).toBe(meters);
  });

  it('refuses more than 2 decimals, zero and too far; "1,000" is never 1', () => {
    expect(problem(parseKm('1,000'))).toBe('tooPrecise');
    expect(problem(parseKm('1.234'))).toBe('tooPrecise');
    expect(problem(parseKm('0'))).toBe('outOfRange');
    expect(problem(parseKm('300.01'))).toBe('outOfRange');
  });
});

describe('metres', () => {
  it('whole numbers only: "1,000" is refused and never read as 1', () => {
    expect(value(parseMeters('٢٠٠٠'))).toBe(2000);
    for (const bad of ['1,000', '1.5', '20٫5']) expect(problem(parseMeters(bad))).toBe('notANumber');
    expect(problem(parseMeters('0'))).toBe('outOfRange');
    expect(problem(parseMeters('300001'))).toBe('outOfRange');
  });
});

describe('time', () => {
  it.each([['30', 1800], ['30:00', 1800], ['29:40', 1780], ['٢٩:٤٠', 1780], ['600', 36_000], ['600:00', 36_000], ['1:05:30', 3930], ['10:00:00', 36_000], ['0:01', 1]])('%s', (text, secs) => {
    expect(value(parseTime(text))).toBe(secs);
  });

  it.each(['0', '0:00', '0:60', '601', '600:01', '10:00:01', '11:00:00', '1:60:00'])('out of range: %s', (text) => {
    expect(problem(parseTime(text))).toBe('outOfRange');
  });

  it.each(['1.5', '1,5', '5:5', '1:2:3', '30 min'])('not a time: %s', (text) => {
    expect(problem(parseTime(text))).toBe('notANumber');
  });
});

it('hostile input never throws and never becomes a value', () => {
  for (const parse of [parseKm, parseMeters, parseTime]) for (const text of HOSTILE) expect(parse(text).value, JSON.stringify(text)).toBeNull();
});

it('writes what it reads', () => {
  expect([formatClock(1780), formatClock(3930), formatClock(1800)]).toEqual(['29:40', '1:05:30', '30:00']);
  expect([distanceText(5000, false), distanceText(7250, false), distanceText(2000, true)]).toEqual(['5', '7.25', '2000']);
});

describe('a typed target', () => {
  const both = { secs: 1800, meters: 5000 };

  it('an empty field turns that target off; one must stay', () => {
    expect(resolveCardio(both, { time: '' })).toMatchObject({ next: { meters: 5000 }, left: {}, none: false });
    expect(resolveCardio({ secs: 600 }, { time: '' })).toMatchObject({ next: null, none: true, left: { time: '' } });
    expect(cardioInvalid({ secs: 600 }, { time: '' })).toBe(true);
    // A distance typed meanwhile takes the emptied time's place.
    expect(resolveCardio({ secs: 600 }, { time: '', distance: '2' })).toMatchObject({ next: { meters: 2000 }, left: {} });
  });

  it('bad text stays out; the other field is still written', () => {
    expect(resolveCardio(both, { time: '31:00', distance: 'far' })).toMatchObject({ next: { secs: 1860, meters: 5000 }, left: { distance: 'far' }, distance: 'notANumber' });
  });

  it('text that matches what is shown never alters the metres', () => {
    expect(resolveCardio({ meters: 5005 }, { distance: '5.01' }).next).toEqual({ meters: 5005 });
  });

  it('km and m keep the distance; to km it is rounded to 10 m, at least 10', () => {
    expect(switchUnit(both, undefined, true).next).toEqual({ secs: 1800, meters: 5000, inMeters: true });
    expect(switchUnit({ meters: 2004, inMeters: true }, undefined, false).next).toEqual({ meters: 2000 });
    expect(switchUnit({ meters: 2005, inMeters: true }, undefined, false).next).toEqual({ meters: 2010 });
    expect(switchUnit({ meters: 3, inMeters: true }, undefined, false).next).toEqual({ meters: 10 });
    expect(switchUnit({ secs: 60 }, undefined, true)).toEqual({ next: { secs: 60, inMeters: true }, left: {} });
  });

  it('with every field emptied the stored target comes back', () => {
    expect(switchUnit({ meters: 2004, inMeters: true }, { distance: '' }, false)).toEqual({ next: { meters: 2000 }, left: {} });
    expect(switchUnit({ secs: 60 }, { time: '' }, true)).toEqual({ next: { secs: 60, inMeters: true }, left: {} });
  });

  it('text that only reads in the new unit is read in it', () => {
    expect(switchUnit(both, { distance: '1000' }, true)).toEqual({ next: { secs: 1800, meters: 1000, inMeters: true }, left: {} });
    expect(switchUnit(both, { distance: 'x' }, true)).toEqual({ next: { secs: 1800, meters: 5000, inMeters: true }, left: { distance: 'x' } });
  });
});
