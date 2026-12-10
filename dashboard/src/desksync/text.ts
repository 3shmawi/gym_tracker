// Pure input cleaning for everything a person types at the desk. Text is kept
// as typed (injection-like strings are just text: every query is
// parameterized); only characters that hide or reorder text are removed.
import { DeskError } from './errors';
import { normalizePin } from './pin';

// Control chars, plus the invisible direction and zero-width marks the repo
// bans in source (test/security/dashboard_test.dart): ALM, ZWSP…RLM, the bidi
// embeddings/overrides and isolates, word joiner, BOM.
const isHidden = (code: number): boolean =>
  code <= 0x1f ||
  (code >= 0x7f && code <= 0x9f) ||
  code === 0x061c ||
  (code >= 0x200b && code <= 0x200f) ||
  (code >= 0x202a && code <= 0x202e) ||
  code === 0x2060 ||
  (code >= 0x2066 && code <= 0x2069) ||
  code === 0xfeff;

export function cleanText(input: unknown, max: number, field: string, opts: { required?: boolean } = {}): string | null {
  if (typeof input !== 'string') throw new DeskError('invalid', field);
  // Tabs and newlines are whitespace first, then the other control chars go.
  // (`\s` also matches the BOM, which must vanish, not become a space.)
  const spaced = input.replace(/\uFEFF/g, '').replace(/\s+/g, ' ');
  const kept = Array.from(spaced)
    .filter((ch) => !isHidden(ch.codePointAt(0) ?? 0))
    .join('');
  const text = kept.replace(/ +/g, ' ').trim();
  if (text === '') {
    if (opts.required === true) throw new DeskError('required', field);
    return null;
  }
  if (Array.from(text).length > max) throw new DeskError('too_long', field);
  return text;
}

/** A whole number in [min, max]: a non-number or fraction is `invalid`, outside is `out_of_range`. */
export function cleanInt(input: unknown, min: number, max: number, field: string): number {
  if (typeof input !== 'number' || !Number.isInteger(input)) throw new DeskError('invalid', field);
  if (input < min || input > max) throw new DeskError('out_of_range', field);
  return input;
}

/** Arabic-Indic and Eastern Arabic-Indic digits to ASCII (same map as the PIN). */
export function toLatinDigits(s: string): string {
  return normalizePin(s);
}

/** What search compares: case, digits, alef/teh marbuta/yeh forms and diacritics folded. */
export function searchKey(s: string): string {
  return toLatinDigits(s)
    .toLowerCase()
    .replace(/[أإآٱ]/g, 'ا')
    .replace(/ة/g, 'ه')
    .replace(/ى/g, 'ي')
    .replace(/[ً-ْٰـ]/g, '')
    .replace(/\s+/g, ' ')
    .trim();
}

export function cleanPhone(input: unknown, field = 'phone'): string | null {
  if (typeof input !== 'string') throw new DeskError('invalid', field);
  const phone = toLatinDigits(input).replace(/[\s\-()]/g, '');
  if (phone === '') return null;
  if (!/^\+?\d{6,19}$/.test(phone)) throw new DeskError('invalid', field);
  return phone;
}

export function normalizeBarcode(s: string): string {
  return toLatinDigits(s).trim().toUpperCase().replace(/\s+/g, '');
}

export function isRecord(v: unknown): v is Record<string, unknown> {
  return v !== null && typeof v === 'object' && !Array.isArray(v);
}
