import type { Lang } from '../core/prefs';
import { formatPlain, formatSigned, moneyUnit } from './format';

export interface MoneyProps {
  lang: Lang;
  /** Integer piastres; negative amounts keep their minus inside the number. */
  piastres: number;
  /** Show "+10" / "−75" (zero has no sign). */
  signed?: boolean;
  /** Leave the unit out (a number-only cell whose column name carries the unit). */
  bare?: boolean;
  /** An amount that went out: shown with a minus (never for zero). */
  out?: boolean;
}

/**
 * An amount of money. Only the number is a left-to-right island (so a minus
 * stays on the number: "−60"); the unit sits beside it in the page direction,
 * so Arabic reads "850 ج.م" from the right and English "850 EGP".
 */
export function Money({ lang, piastres, signed = false, bare = false, out = false }: MoneyProps) {
  const value = out && piastres > 0 ? -piastres : piastres;
  const number = signed ? formatSigned(lang, value) : formatPlain(lang, value);
  return (
    <span class="money">
      <bdi dir="ltr">{number}</bdi>
      {bare ? null : <> {moneyUnit(lang)}</>}
    </span>
  );
}
