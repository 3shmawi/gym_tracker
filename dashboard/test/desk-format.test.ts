import { describe, expect, it } from 'vitest';
import { dayWhen, formatMoney, shortDay } from '../src/desk/format';
import { errorKey, errorField } from '../src/desk/errorText';
import { statusChip, subLine } from '../src/desk/memberText';
import { subscriptionView } from '../src/desksync/derive';
import { DeskError } from '../src/desksync/errors';
import { DeskRuleError } from '../src/desksync/store';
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

describe('money and days', () => {
  it('writes piastres as EGP, no decimals when whole, digits 0-9', () => {
    expect(formatMoney('en', 20_000)).toBe('200 EGP');
    expect(formatMoney('en', 12_550)).toBe('125.50 EGP');
    expect(formatMoney('ar', 123_400_000)).toBe('1,234,000 ج.م');
    expect(formatMoney('en', 0)).toBe('0 EGP');
  });

  it('writes a plain day without zone shifts', () => {
    expect(shortDay('en', '2026-12-27')).toMatch(/^(27 December|December 27)$/);
    expect(shortDay('ar', '2026-01-01')).toContain('1');
    expect(shortDay('en', 'garbage')).toBe('garbage');
  });
});

describe('subscription words', () => {
  const sub = { id: 's', customer_id: 'c', pkg_name: 'M', pkg_days: 30, pkg_sessions: null, start_date: '2026-12-01', list_price: 1, discount: 0, agreed_price: 1, created_at: 1 };
  const en = makeI18n('en');

  it('says days left, ended days ago, sessions and frozen since', () => {
    const active = subscriptionView(sub, [], 0, '2026-12-10');
    expect(subLine(en, 'en', active, '2026-12-10', null)).toBe('20 days left');
    expect(statusChip(active)).toEqual({ key: 'dk.status.active', tone: 'ok' });
    const ended = subscriptionView(sub, [], 0, '2027-01-04');
    expect(subLine(en, 'en', ended, '2027-01-04', null)).toBe('Ended 5 days ago');
    const spent = subscriptionView({ ...sub, pkg_sessions: 12 }, [], 12, '2026-12-10');
    expect(subLine(en, 'en', spent, '2026-12-10', 12)).toBe('12 of 12 sessions');
    const frozen = subscriptionView(sub, [{ id: 'e', subscription_id: 's', kind: 'frozen', on_date: '2026-12-03', days: null, created_at: 2 }], 0, '2026-12-10');
    expect(subLine(en, 'en', frozen, '2026-12-10', null)).toMatch(/^Frozen since (3 December|December 3)$/);
    expect(subLine(en, 'en', null, '2026-12-10', null)).toBe('No subscription');
  });
});

describe('error words', () => {
  it('maps codes to short messages and never echoes the raw error', () => {
    expect(errorKey(new DeskError('required', 'name'))).toBe('dk.err.required');
    expect(errorKey(new DeskError('freeze_limit'))).toBe('dk.err.rule');
    expect(errorKey(new DeskRuleError('read_only'))).toBe('dk.err.read_only');
    expect(errorKey(new DeskRuleError('bad_shape'))).toBe('dk.err.generic');
    expect(errorKey(new Error('sqlite: /secret/path'))).toBe('dk.err.generic');
    expect(errorField(new DeskError('invalid', 'phone'))).toBe('phone');
    expect(errorField(new Error('x'))).toBeNull();
  });
});
