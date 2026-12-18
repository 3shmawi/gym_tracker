import { describe, expect, it } from 'vitest';
import { DeskError } from '../../src/desksync/errors';
import { barcodeCandidates, cleanInt, cleanPhone, cleanText, fromArabicKeyboard, normalizeBarcode, searchKey, toLatinDigits } from '../../src/desksync/text';

const code = (fn: () => unknown): string | undefined => {
  try {
    fn();
  } catch (error: unknown) {
    if (error instanceof DeskError) return `${error.code}:${error.field ?? ''}`;
    throw error;
  }
  return undefined;
};

describe('cleanText', () => {
  it('trims and collapses whitespace', () => {
    expect(cleanText('  Ahmed \t\n  Ali  ', 80, 'name')).toBe('Ahmed Ali');
  });

  it('strips control characters and bidi overrides', () => {
    expect(cleanText('A\u0000b\u007fc\u0085d\u202Ee\u2066f\u2069g', 80, 'name')).toBe('Abcdefg');
  });

  it('keeps injection-like text verbatim', () => {
    expect(cleanText("'; DROP TABLE customers; --", 80, 'name')).toBe("'; DROP TABLE customers; --");
  });

  it('empty is null, or required when asked', () => {
    expect(cleanText('   ', 80, 'n')).toBeNull();
    expect(cleanText('\u202E', 80, 'n')).toBeNull();
    expect(cleanText('A\u061Cb\u200Bc\u200Ed\u200Fe\u2060f\uFEFFg', 80, 'n')).toBe('Abcdefg');
    expect(code(() => cleanText('  ', 80, 'name', { required: true }))).toBe('required:name');
  });

  it('counts code points against the cap', () => {
    expect(cleanText('😀'.repeat(80), 80, 'n')).not.toBeNull();
    expect(code(() => cleanText('a'.repeat(81), 80, 'name'))).toBe('too_long:name');
    expect(code(() => cleanText('x'.repeat(10_000), 80, 'name'))).toBe('too_long:name');
  });

  it('refuses a non-string', () => {
    for (const bad of [5, null, undefined, {}, [], ['a'], true]) expect(code(() => cleanText(bad, 80, 'name'))).toBe('invalid:name');
  });
});

describe('cleanInt', () => {
  it('accepts whole numbers in range', () => {
    expect(cleanInt(5, 1, 10, 'x')).toBe(5);
  });
  it('separates invalid from out of range', () => {
    for (const bad of ['5', Number.NaN, 1.5, Infinity, null, undefined, [], {}]) expect(code(() => cleanInt(bad, 1, 10, 'x'))).toBe('invalid:x');
    for (const bad of [0, -1, 11]) expect(code(() => cleanInt(bad, 1, 10, 'x'))).toBe('out_of_range:x');
  });
});

describe('digits, phone, barcode, search key', () => {
  it('maps Arabic digits', () => {
    expect(toLatinDigits('٠١٢٣٤٥٦٧٨٩ ۰۱۲۳۴۵۶۷۸۹')).toBe('0123456789 0123456789');
  });

  it('cleans a phone', () => {
    expect(cleanPhone('+20 (100) 123-4567')).toBe('+201001234567');
    expect(cleanPhone('٠١٠٠١٢٣٤٥٦٧')).toBe('01001234567');
    expect(cleanPhone('  ')).toBeNull();
  });

  it('refuses a bad phone', () => {
    for (const bad of ['12345', 'abc123456', '1'.repeat(21), '+', '0100-123-456x', '012\u202E345678']) expect(code(() => cleanPhone(bad))).toBe('invalid:phone');
    expect(code(() => cleanPhone(1_001_234_567))).toBe('invalid:phone');
    expect(code(() => cleanPhone({}))).toBe('invalid:phone');
  });

  it('normalizes a barcode', () => {
    expect(normalizeBarcode(' a٠٠٠ ٠٠٠١٢ ')).toBe('A00000012');
  });

  it('folds Arabic spellings for search', () => {
    expect(searchKey('  أحمد   عَلِيّ ')).toBe(searchKey('احمد علي'));
    expect(searchKey('فاطمة')).toBe(searchKey('فاطمه'));
    expect(searchKey('مصطفى')).toBe(searchKey('مصطفي'));
    expect(searchKey('كــريم')).toBe('كريم');
    expect(searchKey('ABC ١٢٣')).toBe('abc 123');
  });
});

describe('barcode typed on an Arabic keyboard', () => {
  it('folds Arabic-Indic digits', () => {
    expect(barcodeCandidates('١٢٢')).toEqual(['122']);
    expect(barcodeCandidates('۱۲۳')).toEqual(['123']);
  });

  it('maps the Arabic layout back to the Latin keys a scanner pressed', () => {
    expect(fromArabicKeyboard('شلا12')).toBe('ab12');
    expect(barcodeCandidates('شف١')).toEqual(['شف1', 'AT1']);
  });

  it('gives nothing for empty or blank input and never throws on hostile text', () => {
    expect(barcodeCandidates('')).toEqual([]);
    expect(barcodeCandidates('   ')).toEqual([]);
    expect(() => barcodeCandidates("'; DROP TABLE products; --".repeat(50))).not.toThrow();
  });
});
