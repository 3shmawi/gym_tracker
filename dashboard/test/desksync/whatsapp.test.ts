import { describe, expect, it } from 'vitest';
import { budgetOf, cleanValue, DEFAULT_TEMPLATES, MAX_ENCODED, percentEncode, renderTemplate, templateFor, waNumber, waText } from '../../src/desksync/whatsapp';

const sample = { name: 'Ali', package: 'Monthly', end_date: '20 Dec', amount: '350' };
const encodedLen = (s: string): number => percentEncode(s).length;

describe('waNumber', () => {
  it.each([
    ['01012345678', '201012345678'],
    ['010 1234 5678', '201012345678'],
    ['010-1234-5678', '201012345678'],
    ['+201112345678', '201112345678'],
    ['00201212345678', '201212345678'],
    ['201512345678', '201512345678'],
    ['(010) 12345678', '201012345678'],
    ['٠١٠١٢٣٤٥٦٧٨', '201012345678'],
    ['۰۱۰۱۲۳۴۵۶۷۸', '201012345678'],
    ['+966501234567', '966501234567'],
    ['00441234567890', '441234567890'],
  ])('%s -> %s', (input, want) => {
    expect(waNumber(input)).toBe(want);
  });

  it.each([null, undefined, '', '   ', '0101234567', '010123456789', '01312345678', '0225123456', '+20225123456', '+1234567', '+1234567890123456', 'abc', '0101234567a', '010+1234567', '++201012345678', '+0201012345678', '<script>', '01012345678;rm', '\u202E01012345678'])('refuses %s', (input) => {
    expect(waNumber(input)).toBeNull();
  });
});

describe('renderTemplate', () => {
  it('fills the four fields', () => {
    expect(renderTemplate('Hi {name}, {package} ends {end_date}, {amount}', sample)).toBe('Hi Ali, Monthly ends 20 Dec, 350');
  });

  it('is one pass: a value that looks like a field stays as it is', () => {
    expect(renderTemplate('Hi {name} you owe {amount}', { ...sample, name: '{amount}' })).toBe('Hi {amount} you owe 350');
  });

  it('keeps unknown fields and braces as typed', () => {
    expect(renderTemplate('{foo} {name} {{name}} {', sample)).toBe('{foo} Ali {Ali} {');
  });

  it('removes bidi and zero-width characters from values and from the template', () => {
    const out = renderTemplate('A\u202EB {name}\u200B', { ...sample, name: 'Al\u202Ei\u2066\u200F\uFEFF' });
    expect(out).toBe('AB Ali');
  });

  it('turns control characters in a value into spaces, one line', () => {
    expect(cleanValue('Ali\nHassan\t\u0000x')).toBe('Ali Hassan  x');
  });

  it('cuts a value at 80 code points, never inside an emoji', () => {
    const value = renderTemplate('{name}', { ...sample, name: '\u{1F600}'.repeat(200) });
    expect(Array.from(value)).toHaveLength(80);
    expect(() => encodeURIComponent(value)).not.toThrow();
  });

  it('keeps Arabic, emoji and URL characters as plain text', () => {
    expect(renderTemplate('{name} & # % ?x=1\n{package}', { ...sample, name: 'محمد \u{1F4AA}' })).toBe('محمد \u{1F4AA} & # % ?x=1\nMonthly');
  });
});

describe('percentEncode', () => {
  it('encodes everything but the unreserved set', () => {
    expect(percentEncode("a-b._~Z9 &#%\n!'()*")).toBe('a-b._~Z9%20%26%23%25%0A%21%27%28%29%2A');
    expect(percentEncode('م')).toBe('%D9%85');
    expect(percentEncode('\u{1F600}')).toBe('%F0%9F%98%80');
  });
});

describe('waText', () => {
  it('keeps a short message', () => {
    const r = waText('hello & bye');
    expect(r).toEqual({ message: 'hello & bye', encoded: 'hello%20%26%20bye', shortened: false });
  });

  it('keeps exactly 1,800 encoded characters and cuts at 1,801', () => {
    const at = `${'م'.repeat(266)}${'a'.repeat(204)}`;
    expect(encodedLen(at)).toBe(MAX_ENCODED);
    expect(waText(at).shortened).toBe(false);
    const over = waText(`${at}a`);
    expect(over.shortened).toBe(true);
    expect(over.encoded.length).toBeLessThanOrEqual(MAX_ENCODED);
  });

  it('counts the encoding, not the characters', () => {
    // 100 Arabic letters = 600 characters; 300 of them = 1,800.
    expect(waText('م'.repeat(300)).shortened).toBe(false);
    const cut = waText('م'.repeat(301));
    expect(cut.shortened).toBe(true);
    expect(cut.encoded.length).toBeLessThanOrEqual(MAX_ENCODED);
  });

  it('never splits a code point or an emoji sequence', () => {
    const family = '\u{1F468}\u200D\u{1F469}\u200D\u{1F467}';
    const r = waText(family.repeat(200));
    expect(r.shortened).toBe(true);
    expect(r.encoded.length).toBeLessThanOrEqual(MAX_ENCODED);
    expect(() => encodeURIComponent(r.message)).not.toThrow();
    expect(() => decodeURIComponent(r.encoded)).not.toThrow();
  });

  it('cuts back to a space when one is near the end and adds an ellipsis', () => {
    const r = waText('word '.repeat(400));
    expect(r.shortened).toBe(true);
    expect(r.message.endsWith(' …')).toBe(true);
    expect(r.message.endsWith('word …')).toBe(true);
    expect(encodedLen(r.message)).toBeLessThanOrEqual(MAX_ENCODED);
  });

  it('limits to 1,000 code points even when the encoding is short', () => {
    const r = waText('a'.repeat(1001));
    expect(r.shortened).toBe(true);
    expect(Array.from(r.message).length).toBeLessThanOrEqual(1000);
  });

  it.each([
    ['bidi', 'a\u202Eb\u2067c\u061Cd'],
    ['zero width', 'a\u200Bb\u2060c\uFEFF'],
    ['control', 'a\u0000b\u0007c\u001Bd\u007F'],
    ['line separators', 'a\u2028b\u2029c'],
  ])('removes or flattens %s characters', (_name, input) => {
    const r = waText(input);
    // eslint-disable-next-line no-control-regex
    expect(r.message).not.toMatch(/[\u0000-\u0009\u000B-\u001F\u007F-\u009F\u2028\u2029\u061C\u200B-\u200F\u202A-\u202E\u2060\u2066-\u2069\uFEFF]/);
  });

  it('keeps newlines (as %0A) and normalizes CRLF', () => {
    expect(waText('a\r\nb\rc').encoded).toBe('a%0Ab%0Ac');
  });

  it('stays inside the cap for hostile input', () => {
    for (const input of ['%'.repeat(5000), '&'.repeat(5000), '#?'.repeat(3000), '\n'.repeat(5000), '\u{1F600}'.repeat(5000), 'م'.repeat(5000), `%00%0A${'\u202E'.repeat(10)}`]) {
      const r = waText(input);
      expect(r.encoded.length).toBeLessThanOrEqual(MAX_ENCODED);
      expect(r.encoded).toBe(percentEncode(r.message));
      expect(r.encoded).toMatch(/^[A-Za-z0-9\-._~%]*$/);
    }
  });

  it('budgetOf reports the encoded length against 1,800', () => {
    expect(budgetOf('م')).toEqual({ used: 6, max: 1800 });
  });
});

describe('templates', () => {
  it('uses the saved text, else the default of the language', () => {
    expect(templateFor('en', { debt: 'mine' }, 'debt')).toEqual({ template: 'mine', custom: true });
    expect(templateFor('en', { debt: '  ' }, 'debt')).toEqual({ template: DEFAULT_TEMPLATES.en.debt, custom: false });
    expect(templateFor('ar', {}, 'expired')).toEqual({ template: DEFAULT_TEMPLATES.ar.expired, custom: false });
    expect(templateFor('en', { __proto__: 'x' }, 'expiring').custom).toBe(false);
  });

  it('every default fits the cap with an 80-character name', () => {
    const name = 'Mohamed '.repeat(10).trim();
    for (const lang of ['en', 'ar'] as const) {
      for (const text of Object.values(DEFAULT_TEMPLATES[lang])) {
        expect(waText(renderTemplate(text, { name, package: 'Monthly', end_date: '20 December 2026', amount: '35,000 EGP' })).shortened).toBe(false);
      }
    }
  });
});
