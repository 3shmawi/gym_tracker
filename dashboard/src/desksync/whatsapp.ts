/* eslint-disable no-control-regex -- stripping control characters is the point of this file */
// WhatsApp click-to-chat helpers (docs/designs/renewals_followup.md 6.6). Pure:
// no storage, no network, no Tauri, so the web page can share it (N2b).
// Never log a phone, a name or a message.
import type { Lang } from '../core/prefs';
import type { FollowupList } from './followup';

/** The encoded text of a link is at most this long (F8); `open_whatsapp` checks it again. */
export const MAX_ENCODED = 1800;
/** `open_whatsapp` takes at most this many code points of text. */
export const MAX_TEXT_CODEPOINTS = 1000;
/** A template: code points and lines (checked at save, applied again when rendered). */
export const MAX_TEMPLATE_CODEPOINTS = 500;
export const MAX_TEMPLATE_LINES = 15;
/** Name and package are cut to this many code points inside a message. */
export const MAX_VALUE = 80;

const ELLIPSIS = ' …';

// Invisible direction and zero-width marks: ALM, ZWSP..RLM, embeddings and
// overrides, word joiner, isolates, BOM.
const INVISIBLE = /[\u061C\u200B-\u200F\u202A-\u202E\u2060\u2066-\u2069\uFEFF]/g;
// C0 (newline kept by the caller), DEL and C1, line and paragraph separators.
const CONTROL = /[\u0000-\u001F\u007F-\u009F\u2028\u2029]/g;

const ARABIC_INDIC = '٠١٢٣٤٥٦٧٨٩';
const EASTERN_INDIC = '۰۱۲۳۴۵۶۷۸۹';

const latinDigits = (s: string): string =>
  Array.from(s)
    .map((ch) => {
      const a = ARABIC_INDIC.indexOf(ch);
      if (a >= 0) return String(a);
      const e = EASTERN_INDIC.indexOf(ch);
      return e >= 0 ? String(e) : ch;
    })
    .join('');

// ---------------------------------------------------------------------------
// Numbers

/**
 * The international digits for wa.me (no plus, no zeros in front), or null
 * when the phone is not a mobile number we can message:
 * `01[0125]` + 8 digits (Egypt), `+20`/`0020`/`20` + `1[0125]` + 8 digits,
 * or `+`/`00` + 8-15 digits of another country (a number of country code 20
 * that is not a mobile one, such as a Cairo landline, is refused).
 */
export function waNumber(phone: string | null | undefined): string | null {
  if (typeof phone !== 'string') return null;
  const s = latinDigits(phone).replace(/[\s\-()[\]]/g, '');
  if (/[^+\d]/.test(s)) return null;
  const home = /^01([0125]\d{8})$/.exec(s);
  if (home !== null) return `201${home[1] ?? ''}`;
  const egypt = /^(?:\+20|0020|20)(1[0125]\d{8})$/.exec(s);
  if (egypt !== null) return `20${egypt[1] ?? ''}`;
  const abroad = /^(?:\+|00)([1-9]\d{7,14})$/.exec(s);
  if (abroad !== null) {
    const digits = abroad[1] ?? '';
    return digits.startsWith('20') ? null : digits;
  }
  return null;
}

// ---------------------------------------------------------------------------
// Templates

export const TEMPLATE_KEYS: readonly FollowupList[] = ['expiring', 'expired', 'debt', 'inactive'];

/** Defaults, used for a missing or empty key (design 6.6, Q7). */
export const DEFAULT_TEMPLATES: Record<Lang, Record<FollowupList, string>> = {
  ar: {
    expiring: 'أهلاً {name} 👋 اشتراك {package} بيخلص يوم {end_date}. تحب نجدد لك؟',
    expired: 'وحشتنا يا {name}! اشتراك {package} خلص يوم {end_date}. مستنيينك ترجع.',
    debt: 'أهلاً {name}، فاضل عليك {amount}. ممكن تعدّي على الريسبشن؟',
    inactive: 'أهلاً {name}، وحشتنا! اشتراكك {package} لسه شغال لحد {end_date}. مستنيينك؟',
  },
  en: {
    expiring: 'Hi {name} 👋 your {package} membership ends on {end_date}. Would you like to renew?',
    expired: 'We miss you, {name}! Your {package} membership ended on {end_date}. We would love to see you back.',
    debt: 'Hi {name}, you have {amount} outstanding. Could you stop by the reception?',
    inactive: 'Hi {name}, we miss you! Your {package} is still running until {end_date}. See you soon?',
  },
};

export const PLACEHOLDERS = ['name', 'package', 'end_date', 'amount'] as const;
export type Placeholder = (typeof PLACEHOLDERS)[number];

export const codePoints = (s: string): number => Array.from(s).length;

/** Control characters other than a newline (and the line separators) are not allowed in a template. */
export const hasBadControl = (s: string): boolean => /[\u0000-\u0009\u000B-\u001F\u007F-\u009F\u2028\u2029]/.test(s);

/** The invisible direction marks removed. */
export const stripInvisible = (s: string): string => s.replace(INVISIBLE, '');

/**
 * What the template is when it is used: invisible marks and bad control
 * characters out, then cut to 500 code points and 15 lines. (The editor
 * refuses longer text; a template stored by another desk build is cut here.)
 */
export function clipTemplate(template: string): string {
  const lines = stripInvisible(template.replace(/\r\n?/g, '\n'))
    .replace(/[\u0000-\u0009\u000B-\u001F\u007F-\u009F\u2028\u2029]/g, ' ')
    .split('\n')
    .slice(0, MAX_TEMPLATE_LINES)
    .join('\n');
  return Array.from(lines).slice(0, MAX_TEMPLATE_CODEPOINTS).join('');
}

/** The template to use for [list]: the stored one when it has text, else the default of the language. */
export function templateFor(lang: Lang, stored: Readonly<Record<string, string>>, list: FollowupList): { template: string; custom: boolean } {
  const own = Object.hasOwn(stored, list) ? stored[list] : undefined;
  if (typeof own === 'string' && own.trim() !== '') return { template: own, custom: true };
  return { template: DEFAULT_TEMPLATES[lang][list], custom: false };
}

/** A member's name or a package name inside a message: no control characters or marks, one line, 80 code points. */
export function cleanValue(value: string): string {
  return Array.from(stripInvisible(value).replace(CONTROL, ' '))
    .slice(0, MAX_VALUE)
    .join('')
    .trim();
}

/**
 * Fills the placeholders in ONE pass: a value is never scanned again (a member
 * named "{amount}" stays "{amount}"), and `{x}` of another name stays as typed.
 * Plain text out; every value is cleaned.
 */
export function renderTemplate(template: string, values: Readonly<Record<Placeholder, string>>): string {
  return clipTemplate(template).replace(/\{(name|package|end_date|amount)\}/g, (_whole, key: Placeholder) => cleanValue(values[key]));
}

// ---------------------------------------------------------------------------
// The link text

const UNRESERVED = /[A-Za-z0-9\-._~]/;
const encoder = new TextEncoder();

/**
 * RFC 3986 percent-encoding exactly as `open_whatsapp` does it: every byte
 * outside `A-Z a-z 0-9 - . _ ~` becomes `%XX` (so `! ' ( ) *` are encoded too,
 * unlike `encodeURIComponent`).
 */
export function percentEncode(text: string): string {
  let out = '';
  for (const ch of Array.from(text)) {
    if (UNRESERVED.test(ch)) out += ch;
    else for (const byte of encoder.encode(ch)) out += `%${byte.toString(16).toUpperCase().padStart(2, '0')}`;
  }
  return out;
}

/** Encoded length of one piece of text (cheaper than building the string). */
function encodedLength(text: string): number {
  let n = 0;
  for (const ch of Array.from(text)) n += UNRESERVED.test(ch) ? 1 : encoder.encode(ch).length * 3;
  return n;
}

function graphemes(text: string): string[] {
  if (typeof Intl.Segmenter === 'function') return Array.from(new Intl.Segmenter(undefined, { granularity: 'grapheme' }).segment(text), (s) => s.segment);
  return Array.from(text);
}

export interface WaText {
  /** What is opened: the message, cut when it was too long. */
  message: string;
  /** `message` percent-encoded as `open_whatsapp` will (at most 1,800 characters). */
  encoded: string;
  shortened: boolean;
}

/**
 * The cap of design 6.6. A message whose encoding is at most 1,800 characters
 * (and at most 1,000 code points, the Rust limit) is kept. Otherwise: the longest
 * prefix of whole characters (an emoji with its joiners is one) that, with " …",
 * fits; cut back to the last space or newline when there is one in its last 40
 * code points; then " …" is added.
 */
export function waText(input: string): WaText {
  const message = stripInvisible(input.replace(/\r\n?/g, '\n')).replace(/[\u0000-\u0009\u000B-\u001F\u007F-\u009F\u2028\u2029]/g, ' ');
  const fits = encodedLength(message) <= MAX_ENCODED && codePoints(message) <= MAX_TEXT_CODEPOINTS;
  if (fits) return { message, encoded: percentEncode(message), shortened: false };

  const budget = MAX_ENCODED - encodedLength(ELLIPSIS);
  const points = MAX_TEXT_CODEPOINTS - codePoints(ELLIPSIS);
  let kept: string[] = [];
  let used = 0;
  let count = 0;
  for (const piece of graphemes(message)) {
    const cost = encodedLength(piece);
    const length = codePoints(piece);
    if (used + cost > budget || count + length > points) break;
    kept.push(piece);
    used += cost;
    count += length;
  }
  // Back to the last space or newline, when one is near the end.
  const tail = kept.slice(-40);
  const cut = tail.findLastIndex((piece) => piece === ' ' || piece === '\n');
  if (cut >= 0) kept = kept.slice(0, kept.length - tail.length + cut);
  const cutMessage = `${kept.join('').trimEnd()}${ELLIPSIS}`;
  return { message: cutMessage, encoded: percentEncode(cutMessage), shortened: true };
}

/** The numbers the template editor shows: "1,240 / 1,800". */
export function budgetOf(message: string): { used: number; max: number } {
  return { used: encodedLength(message), max: MAX_ENCODED };
}
