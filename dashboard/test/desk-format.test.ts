import { describe, expect, it } from 'vitest';
import { dayWhen, formatMoney, moneyText, parseMoney, shortDay } from '../src/desk/format';
import { errorKey, errorField, pinErrorKey } from '../src/desk/errorText';
import { statusChip, subLine } from '../src/desk/memberText';
import { subscriptionView } from '../src/desksync/derive';
import { DeskError } from '../src/desksync/errors';
import { StaffError } from '../src/desksync/staff';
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
    // Arabic: the amount is an isolate and its number a left-to-right island, so it always reads number then unit.
    expect(formatMoney('ar', 123_400_000)).toBe('\u2068\u20661,234,000\u2069 ج.م\u2069');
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
    expect(errorKey(new DeskError('freeze_limit'))).toBe('dk.err.freeze_limit');
    for (const code of ['package_inactive', 'not_active', 'already_frozen', 'not_frozen', 'freeze_limit', 'discount_limit', 'overpaid'] as const) {
      expect(errorKey(new DeskError(code))).toBe(`dk.err.${code}`);
    }
    expect(errorKey(new DeskError('owner_row'))).toBe('dk.err.generic');
    expect(errorKey(new DeskRuleError('read_only'))).toBe('dk.err.read_only');
    expect(errorKey(new DeskRuleError('bad_shape'))).toBe('dk.err.generic');
    expect(errorKey(new Error('sqlite: /secret/path'))).toBe('dk.err.generic');
    expect(errorField(new DeskError('invalid', 'phone'))).toBe('phone');
    expect(errorField(new Error('x'))).toBeNull();
  });
});

describe('PIN error words', () => {
  it('maps the Rust codes and never echoes a PIN', () => {
    expect(pinErrorKey(new StaffError('bad_pin'))).toEqual({ key: 'dk.set.pin.bad', field: 'pin' });
    expect(pinErrorKey(new StaffError('owner_pin_wrong'))).toEqual({ key: 'dk.set.pin.ownerWrong', field: 'ownerPin' });
    expect(pinErrorKey(new StaffError('locked'))).toEqual({ key: 'dk.set.pin.ownerWrong', field: 'ownerPin' });
    expect(pinErrorKey(new StaffError('db exploded 123456'))).toEqual({ key: 'dk.set.pin.generic', field: null });
    expect(pinErrorKey(new Error('123456'))).toEqual({ key: 'dk.set.pin.generic', field: null });
  });
});

describe('parseMoney', () => {
  it('reads whole and decimal amounts as piastres', () => {
    expect(parseMoney('200')).toBe(20_000);
    expect(parseMoney(' 200 ')).toBe(20_000);
    expect(parseMoney('12.5')).toBe(1250);
    expect(parseMoney('12.05')).toBe(1205);
    expect(parseMoney('0.1')).toBe(10);
    expect(parseMoney('12,5')).toBe(1250);
    expect(parseMoney('9999999.99')).toBe(999_999_999);
  });

  it('is zero when empty', () => {
    expect(parseMoney('')).toBe(0);
    expect(parseMoney('   ')).toBe(0);
  });

  it('maps Arabic-Indic and Eastern Arabic-Indic digits and the Arabic decimal mark', () => {
    expect(parseMoney('\u0662\u0660\u0660')).toBe(20_000);
    expect(parseMoney('\u06f1\u06f2\u066b\u06f5')).toBe(1250);
    expect(parseMoney('\u0661\u0662,\u0665')).toBe(1250);
  });

  it('refuses everything else', () => {
    for (const bad of ['12.345', '-5', '+5', '1e3', 'abc', '1 000', '12.', '.5', '1.2.3', '12abc', '99999999', '0x10', 'NaN', '1'.repeat(50)]) {
      expect(parseMoney(bad), bad).toBeNull();
    }
  });

  it('writes piastres back as the text of a field', () => {
    expect(moneyText(20_000)).toBe('200');
    expect(moneyText(1250)).toBe('12.5');
    expect(moneyText(1205)).toBe('12.05');
    expect(moneyText(5)).toBe('0.05');
    expect(parseMoney(moneyText(1205))).toBe(1205);
  });
});
