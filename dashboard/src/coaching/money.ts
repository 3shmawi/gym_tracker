import type { Lang } from '../core/prefs';
import { numberLocale } from '../i18n';

// Money the coach types and reads (docs/designs/online_coaching.md §6.4). The server holds piastres (1 EGP = 100),
// at most 1,000,000 EGP in one amount (migration 0062). This file turns a typed amount into piastres and back.

/** The most one amount can be, in piastres (1,000,000 EGP). */
export const MAX_PIASTRES = 100_000_000;
/** Longest text we look at before refusing it: a number never needs more. */
const RAW_MAX = 24;

const EASTERN = /[\u0660-\u0669]/g;
const PERSIAN = /[\u06F0-\u06F9]/g;

/** Arabic-Indic (٠-٩) and Persian digits become 0-9. */
export function westernDigits(raw: string): string {
  return raw.replace(EASTERN, (c) => String(c.charCodeAt(0) - 0x0660)).replace(PERSIAN, (c) => String(c.charCodeAt(0) - 0x06f0));
}

/**
 * A typed amount in EGP → piastres, or null when it is not an amount: "1,500", "1500.50", "١٬٥٠٠", "١٥٠٠٫٥".
 * Refused: empty, a sign, letters, more than 2 decimals, more than one decimal point, zero (unless `zero`), over 1,000,000.
 * The thousands marks (`,` and `٬`) are dropped; `.` and `٫` are the decimal point.
 */
export function parseAmount(raw: string, options: { readonly zero?: boolean } = {}): number | null {
  if (typeof raw !== 'string' || raw.length > RAW_MAX) return null;
  const text = westernDigits(raw).replace(/[\s\u00a0,\u066c]/g, '').replace(/\u066b/g, '.');
  const m = /^(\d{1,7})(?:\.(\d{1,2}))?$/.exec(text);
  if (!m?.[1]) return null;
  const piastres = Number(m[1]) * 100 + Number((m[2] ?? '').padEnd(2, '0'));
  if (!Number.isSafeInteger(piastres) || piastres > MAX_PIASTRES) return null;
  if (piastres === 0 && options.zero !== true) return null;
  return piastres;
}

/** Piastres → "EGP 1,500" / "1,500 ج.م." (Western digits in both, like the rest of the page); two decimals only when there are some. */
export function formatMoney(lang: Lang, piastres: number): string {
  const whole = piastres % 100 === 0;
  return new Intl.NumberFormat(numberLocale(lang), { style: 'currency', currency: 'EGP', minimumFractionDigits: whole ? 0 : 2, maximumFractionDigits: 2 }).format(piastres / 100);
}

/** Piastres → the plain text of an amount field ("1500", "1500.5"): what the form starts with. */
export function amountField(piastres: number): string {
  return piastres % 100 === 0 ? String(piastres / 100) : (piastres / 100).toFixed(2);
}
