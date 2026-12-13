import type { Lang } from '../core/prefs';
import { numberLocale, translate } from '../i18n';

// Money on the owner pages: integer piastres in, "1,250 EGP" out. The desk
// app's formatter (src/desk/format.ts) is the one the web app already has, so
// this file only adds the number-only and signed forms the report cards need.

/** Piastres as "1,250" (Western digits in both languages); up to 2 decimals, only when they are not zero. */
export function egpNumber(lang: Lang, piastres: number): string {
  const value = piastres / 100;
  return new Intl.NumberFormat(numberLocale(lang), { minimumFractionDigits: Number.isInteger(value) ? 0 : 2, maximumFractionDigits: 2 }).format(value);
}

/** "1,250 EGP" / "1,250 ج.م". A negative amount keeps its minus. */
export const egp = (lang: Lang, piastres: number): string => translate(lang, 'dk.money', { amount: egpNumber(lang, piastres) });

/** "-320 EGP" for an amount that went out (always shown with a minus, never for zero). */
export const egpOut = (lang: Lang, piastres: number): string => egp(lang, piastres > 0 ? -piastres : piastres);
