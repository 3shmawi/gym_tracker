import { describe, expect, it } from 'vitest';
import { dayWhen } from '../src/desk/format';
import { makeI18n } from '../src/i18n';

describe('dayWhen', () => {
  const now = new Date(2026, 11, 10, 17, 0).getTime();
  const at = (d: number, h: number, m: number) => new Date(2026, 11, d, h, m).getTime();

  it('says today, yesterday or the date, with the time', () => {
    const en = makeI18n('en');
    expect(dayWhen(en, 'en', now, at(10, 3, 10))).toMatch(/^Today · 3:10\sAM$/);
    expect(dayWhen(en, 'en', now, at(9, 3, 5))).toMatch(/^Yesterday · 3:05\sAM$/);
    expect(dayWhen(en, 'en', now, at(7, 3, 2))).toMatch(/^(7 December|December 7) · 3:02\sAM$/);
  });

  it('uses the Egyptian words in Arabic', () => {
    const ar = makeI18n('ar');
    expect(dayWhen(ar, 'ar', now, at(10, 3, 10)).startsWith('النهارده · ')).toBe(true);
    expect(dayWhen(ar, 'ar', now, at(9, 3, 5)).startsWith('امبارح · ')).toBe(true);
  });
});
