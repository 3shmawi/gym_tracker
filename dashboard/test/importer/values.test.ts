import { describe, expect, it } from 'vitest';
import { MAX_PIASTRES, parseCount, parseDate, parseGender, parseMoney, parsePhone, tidy } from '../../src/importer/values';

describe('dates', () => {
  it('reads ISO, d/m/yyyy, dotted, dashed, Date objects and Arabic-Indic digits', () => {
    expect(parseDate('2026-12-27').value).toBe('2026-12-27');
    expect(parseDate('2026-12-27T10:00:00.000Z').value).toBe('2026-12-27');
    expect(parseDate('27/12/2026').value).toBe('2026-12-27');
    expect(parseDate('7/1/2026').value).toBe('2026-01-07');
    expect(parseDate('27-12-2026').value).toBe('2026-12-27');
    expect(parseDate('27.12.2026').value).toBe('2026-12-27');
    expect(parseDate('٢٧/١٢/٢٠٢٦').value).toBe('2026-12-27');
    expect(parseDate('٢٠٢٦-٠١-٠٥').value).toBe('2026-01-05');
    expect(parseDate(new Date(Date.UTC(2026, 11, 27, 12))).value).toBe('2026-12-27');
  });

  it('empty is not a problem; an impossible or odd date is', () => {
    for (const empty of [null, undefined, '', '   ']) expect(parseDate(empty)).toEqual({ value: null, bad: false });
    for (const bad of ['2026-02-30', '31/04/2026', 'yesterday', '1899-12-30', '2999-01-01', 12, true, new Date(Number.NaN), '27/12']) {
      expect(parseDate(bad), String(bad)).toEqual({ value: null, bad: true });
    }
  });
});

describe('money', () => {
  it('turns pounds into whole piastres, from numbers and from text', () => {
    expect(parseMoney(200).value).toBe(20000);
    expect(parseMoney(12.5).value).toBe(1250);
    expect(parseMoney(0.1 + 0.2).value).toBe(30);
    expect(parseMoney('1300.0000').value).toBe(130000);
    expect(parseMoney('1,250.50').value).toBe(125050);
    expect(parseMoney(' 1 250 ').value).toBe(125000);
    expect(parseMoney('١٬٢٥٠٫٥').value).toBe(125050);
    expect(parseMoney(0).value).toBe(0);
    expect(parseMoney(10n).value).toBe(1000);
  });

  it('empty is fine; negative, NaN, text and too-big amounts are problems', () => {
    expect(parseMoney(null)).toEqual({ value: null, bad: false });
    expect(parseMoney('')).toEqual({ value: null, bad: false });
    for (const bad of [-1, '-5', Number.NaN, Number.POSITIVE_INFINITY, 'abc', '12abc', '1.2.3', true, 500_001, String(MAX_PIASTRES)]) {
      expect(parseMoney(bad), String(bad)).toEqual({ value: null, bad: true });
    }
    expect(parseMoney(500_000).value).toBe(MAX_PIASTRES);
  });
});

describe('counts, phones, genders, text', () => {
  it('counts must be whole and in range', () => {
    expect(parseCount(12, 0, 100).value).toBe(12);
    expect(parseCount('30', 1, 3650).value).toBe(30);
    expect(parseCount('٣٠', 1, 3650).value).toBe(30);
    expect(parseCount('12.0', 0, 100).value).toBe(12);
    expect(parseCount(0, 0, 100).value).toBe(0);
    expect(parseCount(null, 0, 100)).toEqual({ value: null, bad: false });
    for (const bad of [1.5, -1, 101, 'x', true]) expect(parseCount(bad, 0, 100).bad, String(bad)).toBe(true);
  });

  it('cleans phones like the member form (Arabic digits, spaces, dashes)', () => {
    expect(parsePhone('0100 000-0001').value).toBe('01000000001');
    expect(parsePhone('٠١٠٠٠٠٠٠٠٠١').value).toBe('01000000001');
    expect(parsePhone('+201000000001').value).toBe('+201000000001');
    expect(parsePhone(1000000001).value).toBe('1000000001');
    expect(parsePhone(null)).toEqual({ value: null, bad: false });
    expect(parsePhone('  ')).toEqual({ value: null, bad: false });
    for (const bad of ['12', 'call me', '0100000000000000000000', "1; DROP TABLE customers", true]) expect(parsePhone(bad).bad, String(bad)).toBe(true);
  });

  it('reads genders in both languages and ignores the rest', () => {
    for (const m of ['m', 'M', 'Male', ' male ', 'ذكر']) expect(parseGender(m)).toBe('m');
    for (const f of ['f', 'FEMALE', 'أنثى', 'انثى']) expect(parseGender(f)).toBe('f');
    for (const other of ['', 'x', null, 1, 'unknown']) expect(parseGender(other)).toBeNull();
  });

  it('tidy strips control and direction characters, collapses spaces, cuts to the cap', () => {
    expect(tidy('  A\u202Eb\u200Fc \u0000 d\n\te ', 80)).toBe('Abc d e');
    expect(tidy('\uFEFF\u2066x\u2069', 10)).toBe('x');
    expect(tidy('   ', 10)).toBeNull();
    expect(tidy(null, 10)).toBeNull();
    expect(tidy(true, 10)).toBeNull();
    expect(tidy(42, 10)).toBe('42');
    expect(Array.from(tidy('x'.repeat(10_000_000), 80) ?? '').length).toBe(80);
    expect(Array.from(tidy('\u{1F600}'.repeat(300), 80) ?? '').length).toBe(80);
  });
});
