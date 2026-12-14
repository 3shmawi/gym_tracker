// Parsing of the old program's cells: dates, money, phones, genders, text.
// Each parser answers { value, bad }: `value` null with `bad: false` means the
// cell was empty; `bad: true` means it was there but not usable (a "problem").
import { addDays, isDate } from '../desksync/days';
import { cleanPhone, cleanText, toLatinDigits } from '../desksync/text';
import { DeskError } from '../desksync/errors';

export interface Parsed<T> {
  value: T | null;
  bad: boolean;
}

const EMPTY = { value: null, bad: false } as const;
const BAD = { value: null, bad: true } as const;

const isBlank = (v: unknown): boolean => v === null || v === undefined || (typeof v === 'string' && v.trim() === '');

/** The most money one amount may be (piastres), as in the desk's rules. */
export const MAX_PIASTRES = 50_000_000;

/** Text: cleaned (control and direction characters out) and cut to [max] characters. Numbers become text; anything else is empty. */
export function tidy(cell: unknown, max: number): string | null {
  let raw: string;
  if (typeof cell === 'string') raw = cell;
  else if (typeof cell === 'number' && Number.isFinite(cell)) raw = String(cell);
  else if (typeof cell === 'bigint') raw = String(cell);
  else return null;
  // Cut first so a huge cell never costs more than a small one; cleaning can only shorten it.
  const cut = Array.from(raw.length > max * 4 ? raw.slice(0, max * 4) : raw)
    .slice(0, max)
    .join('');
  return cleanText(cut, max, 'text');
}

const YEAR_MIN = 1950;
const YEAR_MAX = 2100;

function ymd(y: number, m: number, d: number): string | null {
  if (y < YEAR_MIN || y > YEAR_MAX) return null;
  const text = `${String(y).padStart(4, '0')}-${String(m).padStart(2, '0')}-${String(d).padStart(2, '0')}`;
  return isDate(text) ? text : null;
}

/** `YYYY-MM-DD` from a JS Date, an ISO string, `d/m/yyyy` (also `-` and `.`), or Arabic-Indic digits. */
export function parseDate(cell: unknown): Parsed<string> {
  if (isBlank(cell)) return EMPTY;
  if (cell instanceof Date) {
    if (Number.isNaN(cell.getTime())) return BAD;
    const text = ymd(cell.getUTCFullYear(), cell.getUTCMonth() + 1, cell.getUTCDate());
    return text === null ? BAD : { value: text, bad: false };
  }
  if (typeof cell !== 'string') return BAD;
  const s = toLatinDigits(cell).trim();
  const iso = /^(\d{4})-(\d{1,2})-(\d{1,2})(?:[T ].*)?$/.exec(s);
  if (iso !== null) {
    const text = ymd(Number(iso[1]), Number(iso[2]), Number(iso[3]));
    return text === null ? BAD : { value: text, bad: false };
  }
  const dmy = /^(\d{1,2})[/.-](\d{1,2})[/.-](\d{4})(?:[T ].*)?$/.exec(s);
  if (dmy !== null) {
    const text = ymd(Number(dmy[3]), Number(dmy[2]), Number(dmy[1]));
    return text === null ? BAD : { value: text, bad: false };
  }
  return BAD;
}

/** Whole piastres from pounds: a number, or text with commas, spaces and Arabic digits. Negative, NaN or too big is bad. */
export function parseMoney(cell: unknown): Parsed<number> {
  if (isBlank(cell)) return EMPTY;
  let pounds: number;
  if (typeof cell === 'number') pounds = cell;
  else if (typeof cell === 'bigint') pounds = Number(cell);
  else if (typeof cell === 'string') {
    const s = toLatinDigits(cell)
      .replace(/٫/g, '.')
      .replace(/[٬,\s]/g, '');
    if (!/^-?\d+(\.\d+)?$/.test(s)) return BAD;
    pounds = Number(s);
  } else return BAD;
  if (!Number.isFinite(pounds) || pounds < 0) return BAD;
  const piastres = Math.round(pounds * 100);
  return piastres > MAX_PIASTRES ? BAD : { value: piastres, bad: false };
}

/** A whole number in [min, max] (days, sessions). */
export function parseCount(cell: unknown, min: number, max: number): Parsed<number> {
  if (isBlank(cell)) return EMPTY;
  let n: number;
  if (typeof cell === 'number') n = cell;
  else if (typeof cell === 'string') {
    const s = toLatinDigits(cell).trim();
    if (!/^\d+(\.0+)?$/.test(s)) return BAD;
    n = Number(s);
  } else return BAD;
  return Number.isInteger(n) && n >= min && n <= max ? { value: n, bad: false } : BAD;
}

export function parsePhone(cell: unknown): Parsed<string> {
  if (isBlank(cell)) return EMPTY;
  const text = typeof cell === 'number' && Number.isFinite(cell) ? String(Math.trunc(cell)) : typeof cell === 'string' ? cell : null;
  if (text === null) return BAD;
  try {
    const phone = cleanPhone(text.slice(0, 60));
    return phone === null ? EMPTY : { value: phone, bad: false };
  } catch (error: unknown) {
    if (error instanceof DeskError) return BAD;
    throw error;
  }
}

const MALE = new Set(['m', 'male', 'man', 'boy', 'ذكر', 'ذكور']);
const FEMALE = new Set(['f', 'female', 'woman', 'girl', 'أنثى', 'انثى', 'أنثي', 'انثي', 'سيدة', 'انسه']);

/** `m` / `f` from m, f, male, female, the Arabic words; anything else is null (not a problem). */
export function parseGender(cell: unknown): 'm' | 'f' | null {
  if (typeof cell !== 'string') return null;
  const s = cell.trim().toLowerCase();
  if (MALE.has(s)) return 'm';
  if (FEMALE.has(s)) return 'f';
  return null;
}

/** The last day of a subscription that starts on [start] and lasts [days] days. */
export const lastDay = (start: string, days: number): string => addDays(start, days - 1);
