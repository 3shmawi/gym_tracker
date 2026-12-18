import { describe, expect, it } from 'vitest';
import { ALERT_KINDS } from '../src/desk-owner/api';
import { MAX_TEXT, alertDetail, alertIcon, alertParts, alertTitle, clip } from '../src/desk-owner/alertText';
import { makeI18n, messageTables } from '../src/i18n';

const en = makeI18n('en');
const ar = makeI18n('ar');
const alert = (over: Partial<{ staffName: string | null; amount: number | null; reason: string | null }> = {}) => ({ kind: 'void' as const, staffName: null, amount: null, reason: null, ...over });

describe('alert kind texts', () => {
  it('has an English and an Arabic title for each of the 23 kinds, and an icon', () => {
    expect(ALERT_KINDS).toHaveLength(23);
    for (const kind of ALERT_KINDS) {
      expect(messageTables.en[`owa.k.${kind}`], kind).toBeTruthy();
      expect(messageTables.ar[`owa.k.${kind}`], kind).toBeTruthy();
      expect(alertTitle(en.t, kind), kind).toBe(messageTables.en[`owa.k.${kind}`]);
      expect(alertTitle(ar.t, kind), kind).toBe(messageTables.ar[`owa.k.${kind}`]);
      expect(alertIcon(kind), kind).toBeTruthy();
    }
  });
  it('a member request alert says renewal or freeze, and still waiting once stuck', () => {
    const base = { kind: 'member_request' as const, staffName: null, amount: 50_000, reason: null };
    expect(alertDetail(en.t, 'en', { ...base, refs: { kind: 'renew', request_id: 'x' } })).toBe('500 EGP · Renewal');
    expect(alertDetail(en.t, 'en', { ...base, amount: null, refs: { kind: 'freeze', stuck: true } })).toBe('Freeze · still waiting');
    expect(alertDetail(ar.t, 'ar', { ...base, amount: null, refs: { kind: 'freeze', stuck: true } })).toContain('لسه مستني رد');
  });
  it('a cash difference is short for a negative amount and over for a positive one', () => {
    expect(alertTitle(en.t, 'cash_difference', -7_500)).toBe('Drawer is short');
    expect(alertTitle(en.t, 'cash_difference', 2_000)).toBe('Drawer is over');
    expect(alertTitle(ar.t, 'cash_difference', -7_500)).toBe('الدرج ناقص');
    expect(alertTitle(ar.t, 'cash_difference', 2_000)).toBe('الدرج زايد');
    expect(alertTitle(ar.t, 'cash_difference')).toBe('الدرج ناقص/زايد');
    expect(alertTitle(en.t, 'cash_difference', 0)).toBe('Drawer is short or over');
    expect(alertTitle(en.t, 'refund', -100)).toBe('Refund');
  });
  it('the weekly summary line has the money, the change, the new ones and the ones who stopped coming', () => {
    const weekly = (refs: Record<string, string | number | boolean>, amount: number | null = 1_250_000) => ({ kind: 'weekly_summary' as const, staffName: null, amount, reason: null, refs });
    expect(alertDetail(en.t, 'en', weekly({ week_start: '2026-11-07', change_pct: 12, new: 4, inactive: 7 }))).toBe('12,500 EGP · +12% · 4 new · 7 stopped coming');
    expect(alertDetail(ar.t, 'ar', weekly({ change_pct: -8, new: 0, inactive: 2 }))).toBe('\u2068\u206612,500\u2069 ج.م\u2069 · -8% · 0 جديد · 2 بطّلوا ييجوا');
    // A null change is not in the refs: the percentage is left out.
    expect(alertDetail(en.t, 'en', weekly({ new: 1, inactive: 0 }))).toBe('12,500 EGP · 1 new · 0 stopped coming');
    expect(alertDetail(en.t, 'en', weekly({}, null))).toBe('');
    expect(alertDetail(en.t, 'en', weekly({ change_pct: 0 }))).toBe('12,500 EGP · 0%');
    // Hostile values in refs are not numbers: they are left out, never printed.
    expect(alertDetail(en.t, 'en', weekly({ change_pct: '<b>x</b>', new: 'many' }))).toBe('12,500 EGP');
    expect(alertIcon('weekly_summary')).toBe('chart');
    expect(alertParts('en', weekly({ new: 1 }), en.t).map((p) => p.type)).toEqual(['amount', 'summary']);
  });
  it('uses the board wording in Arabic', () => {
    expect(alertTitle(ar.t, 'ops_break')).toBe('تسلسل السجلات اتكسر');
    expect(alertTitle(ar.t, 'late_ops')).toBe('سجلات من الجهاز القديم');
  });
  it('the detail line is staff, amount, reason; the amount of a cash difference has no sign', () => {
    expect(alertDetail(en.t, 'en', alert({ staffName: 'Sara', amount: 7_500, reason: 'closing' }))).toBe('Sara · 75 EGP · closing');
    expect(alertDetail(en.t, 'en', { ...alert({ staffName: 'Sara', amount: -7_500 }), kind: 'cash_difference' })).toBe('Sara · 75 EGP');
    expect(alertDetail(ar.t, 'ar', alert({ amount: 12_550 }))).toBe('\u2068\u2066125.50\u2069 ج.م\u2069');
    expect(alertDetail(en.t, 'en', alert())).toBe('');
    // The pending app check-ins keep a count in `amount`: never shown as money.
    expect(alertDetail(en.t, 'en', { ...alert({ amount: 3 }), kind: 'app_checkin_pending' })).toBe('3 waiting');
    expect(alertDetail(ar.t, 'ar', { ...alert({ amount: 3 }), kind: 'app_checkin_pending' })).toBe('3 مستنيين');
    expect(alertParts('en', alert({ staffName: 'Sara', reason: 'why' })).map((p) => p.type)).toEqual(['staff', 'reason']);
  });
  it('server text stays plain text: hostile strings are kept as text, cut to 120 characters, never parsed', () => {
    const rtl = '\u202Eabc';
    const markup = '<img src=x onerror=alert(1)>';
    const huge = 'x'.repeat(10_000);
    expect(alertParts('en', alert({ staffName: rtl }))[0]?.text).toBe(rtl);
    expect(alertParts('en', alert({ reason: markup }))[0]?.text).toBe(markup);
    const cut = alertParts('en', alert({ staffName: huge, reason: huge }));
    for (const part of cut) {
      expect(part.text.length).toBe(MAX_TEXT + 1);
      expect(part.text.endsWith('…')).toBe(true);
    }
    expect(clip('short')).toBe('short');
    expect(clip('y'.repeat(MAX_TEXT))).toHaveLength(MAX_TEXT);
  });
});
