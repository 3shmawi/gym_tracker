import { describe, expect, it } from 'vitest';
import { code128, code128Symbols, PATTERNS, START_B, STOP } from '../src/desk/code128';

/** A tiny test-only decoder: module widths back to the text, checking start, checksum and stop. */
function decode(widths: readonly number[]): string {
  const symbols: number[] = [];
  let i = 0;
  while (i < widths.length) {
    if (widths.slice(i, i + 7).join('') === PATTERNS[STOP]) {
      symbols.push(STOP);
      i += 7;
      break;
    }
    const chunk = widths.slice(i, i + 6).join('');
    const symbol = PATTERNS.indexOf(chunk);
    if (symbol < 0 || symbol >= STOP) throw new Error(`unknown pattern ${chunk}`);
    symbols.push(symbol);
    i += 6;
  }
  expect(i).toBe(widths.length);
  expect(symbols[0]).toBe(START_B);
  expect(symbols.at(-1)).toBe(STOP);
  const data = symbols.slice(1, -2);
  const check = symbols.at(-2) ?? -1;
  const sum = START_B + data.reduce((acc, s, index) => acc + s * (index + 1), 0);
  expect(check).toBe(sum % 103);
  return data.map((s) => String.fromCharCode(s + 32)).join('');
}

describe('the pattern table', () => {
  it('has 107 patterns: 106 symbols of 11 modules and the 13-module stop', () => {
    expect(PATTERNS).toHaveLength(107);
    PATTERNS.forEach((pattern, index) => {
      const sum = Array.from(pattern).reduce((acc, d) => acc + Number(d), 0);
      expect(sum).toBe(index === STOP ? 13 : 11);
      expect(pattern).toHaveLength(index === STOP ? 7 : 6);
    });
    expect(new Set(PATTERNS).size).toBe(107);
  });

  it('matches the known anchors (space, start B, stop)', () => {
    expect(PATTERNS[0]).toBe('212222');
    expect(PATTERNS[START_B]).toBe('211214');
    expect(PATTERNS[STOP]).toBe('2331112');
  });
});

describe('code128', () => {
  it('encodes A00001247 with start B, the symbols and a mod-103 checksum', () => {
    const symbols = code128Symbols('A00001247');
    // A = 65 - 32 = 33; the digits 0..9 are 16..25.
    expect(symbols.slice(0, -1)).toEqual([104, 33, 16, 16, 16, 16, 17, 18, 20, 23]);
    const expected = (104 + 33 * 1 + 16 * 2 + 16 * 3 + 16 * 4 + 16 * 5 + 17 * 6 + 18 * 7 + 20 * 8 + 23 * 9) % 103;
    expect(symbols.at(-1)).toBe(expected);
  });

  it('is 11 modules per symbol plus the 13-module stop', () => {
    const widths = code128('A00000001');
    expect(widths.reduce((a, b) => a + b, 0)).toBe(11 * (9 + 2) + 13);
    expect(widths).toHaveLength(6 * 11 + 7);
  });

  it('round trips through a decoder', () => {
    for (const value of ['A00001247', 'A00000001', ' ', '~', 'Hello, World! 123', 'x'.repeat(40)]) {
      expect(decode(code128(value))).toBe(value);
    }
  });

  it('refuses empty, too long and non printable ASCII input', () => {
    expect(() => code128('')).toThrow(RangeError);
    expect(() => code128('é')).toThrow(RangeError);
    expect(() => code128('a\nb')).toThrow(RangeError);
    expect(() => code128('أحمد')).toThrow(RangeError);
    expect(() => code128('x'.repeat(41))).toThrow(RangeError);
    expect(() => code128('\u007f')).toThrow(RangeError);
  });
});
