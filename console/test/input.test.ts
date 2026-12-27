import { describe, expect, it } from 'vitest';
import { normalizeCode, parseLabel } from '../src/core/input';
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
