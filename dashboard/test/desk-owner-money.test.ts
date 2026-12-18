import { describe, expect, it } from 'vitest';
import { egp, egpNumber, egpOut } from '../src/desk-owner/money';

describe('owner money (piastres to pounds)', () => {
  it('divides by 100 and shows decimals only when they are not zero', () => {
    expect(egpNumber('en', 0)).toBe('0');
    expect(egpNumber('en', 100)).toBe('1');
    expect(egpNumber('en', 745_000)).toBe('7,450');
    expect(egpNumber('en', 12_550)).toBe('125.50');
    expect(egpNumber('en', 5)).toBe('0.05');
    expect(egpNumber('en', 100_000_000_000)).toBe('1,000,000,000');
  });
  it('writes the unit in each language, with Western digits in Arabic', () => {
    expect(egp('en', 745_000)).toBe('7,450 EGP');
    expect(egp('ar', 745_000)).toBe('\u2068\u20667,450\u2069 ج.م\u2069');
    expect(egp('ar', 12_550)).toBe('\u2068\u2066125.50\u2069 ج.م\u2069');
    expect(egp('ar', 12_550)).not.toMatch(/[٠-٩]/);
  });
  it('keeps the minus of a negative amount', () => {
    expect(egp('en', -7_500)).toContain('75');
    expect(egp('en', -7_500)).toMatch(/^[-−]75 EGP$/);
  });
  it('money out always shows a minus, and never for zero', () => {
    expect(egpOut('en', 32_000)).toMatch(/^[-−]320 EGP$/);
    expect(egpOut('en', -32_000)).toMatch(/^[-−]320 EGP$/);
    expect(egpOut('en', 0)).toBe('0 EGP');
  });
});
