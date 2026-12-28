import { describe, expect, it } from 'vitest';
import { normalizeCode, parseEmail, parseLabel, parsePlaceName } from '../src/core/input';
import { DASHBOARD_URL, inviteText } from '../src/core/invite';
import { DICTIONARIES } from '../src/i18n';
import { ceremonyError } from '../src/core/passkeys';
import { rightAddress } from '../src/core/origin';
import { parseSupabaseUrl } from '../src/core/config';

describe('the one-time code', () => {
  const code = '0123456789abcdef0123456789abcdef';
  it.each([code, code.toUpperCase(), '0123-4567-89ab-cdef-0123-4567-89ab-cdef', ` ${code.slice(0, 16)} ${code.slice(16)}\n`])('accepts %j', (value) => {
    expect(normalizeCode(value)).toBe(code);
  });
  it.each(['', code.slice(1), `${code}0`, code.replace('a', 'g'), "' OR 1=1 --", '<script>', code + ' '.repeat(100)])('refuses %j', (value) => {
    expect(normalizeCode(value)).toBeNull();
  });
});

describe('a passkey name', () => {
  it.each(['iPhone', ' USB key ', 'مفتاح', '😀'.repeat(60), '<img src=x onerror=alert(1)>'])('accepts %j', (value) => {
    expect(parseLabel(value)).toBe(value.trim());
  });
  it.each(['', '   ', 'a'.repeat(61), 'a'.repeat(500), 'a\u202Eb', 'a\u200Bb', 'a\nb', 'a\u0000b', 'a\u2028b', '\uD800'])('refuses %j', (value) => {
    expect(parseLabel(value)).toBeNull();
  });
});

it('names the browser passkey failures', () => {
  const error = (name: string) => Object.assign(new Error(), { name });
  expect(ceremonyError(error('NotAllowedError'), false)).toBe('cancelled');
  expect(ceremonyError(error('AbortError'), true)).toBe('cancelled');
  expect(ceremonyError(error('InvalidStateError'), true)).toBe('same_passkey');
  expect(ceremonyError(error('InvalidStateError'), false)).toBe('passkey');
  expect(ceremonyError('nonsense', false)).toBe('passkey');
});

it('works at one address only; localhost only in development', () => {
  expect(rightAddress('https://azm-owner.pages.dev', false)).toBe(true);
  for (const other of ['https://preview.azm-owner.pages.dev', 'http://azm-owner.pages.dev', 'https://azm-owner.pages.dev.example.com', 'http://localhost:5174']) {
    expect(rightAddress(other, false)).toBe(false);
  }
  expect(rightAddress('http://localhost:5174', true)).toBe(true);
  expect(rightAddress('http://localhost.example.com', true)).toBe(false);
});

it('the project address must be exactly that', () => {
  expect(parseSupabaseUrl('https://abcdefghijklmnopqrst.supabase.co')).toBe('https://abcdefghijklmnopqrst.supabase.co');
  for (const bad of [undefined, '', 'https://abc.supabase.co', 'https://abcdefghijklmnopqrst.supabase.co.example.com', 'https://abcdefghijklmnopqrst.supabase.co/x']) {
    expect(() => parseSupabaseUrl(bad)).toThrow();
  }
});

describe('a new gym or coach', () => {
  it('takes a name of 1 to 60 visible characters, trimmed', () => {
    expect(parsePlaceName('  Sample Gym  ')).toBe('Sample Gym');
    expect(parsePlaceName('ن'.repeat(60))).toBe('ن'.repeat(60));
    expect(parsePlaceName("'; drop table gyms;--")).toBe("'; drop table gyms;--");
    for (const bad of ['', '   ', 'x'.repeat(61), 'a\nb', 'a\u0000b', 'a\u0085b']) expect(parsePlaceName(bad), bad).toBeNull();
  });

  it('takes one address, lower-cased', () => {
    expect(parseEmail('  Owner@Example.COM ')).toBe('owner@example.com');
    for (const bad of ['', 'nobody', 'a@b', 'a b@example.com', 'a@example.com, b@example.com', `${'a'.repeat(250)}@example.com`, 'a\u0000@example.com']) expect(parseEmail(bad), bad).toBeNull();
  });

  it('writes the invite in both languages, with the name kept apart', () => {
    const invitation = { name: 'Sample Gym', email: 'owner@example.com', until: '03/01/2027', days: 14 } as const;
    expect(inviteText(DICTIONARIES.en, invitation)).toBe(
      [
        'Invitation to manage \u2068Sample Gym\u2069 on Azm',
        `Sign in at ${DASHBOARD_URL} with owner@example.com.`,
        'The invite is valid until 03/01/2027.',
        'The trial lasts 14 days.',
        'If the pilot or subscription ends and is not renewed, gym data may be deleted after 90 days. You can ask for a copy at any time before that.',
      ].join('\n'),
    );
    const arabic = inviteText(DICTIONARIES.ar, { ...invitation, days: null, until: null });
    expect(arabic).toContain('دعوة لإدارة');
    expect(arabic).toContain('لو التجربة أو الاشتراك خلص ومتجددش، بيانات المكان ممكن تتحذف بعد 90 يوم. تقدر تطلب نسخة منها في أي وقت قبل الحذف.');
    expect(arabic.split('\n')).toHaveLength(3);
  });
});
