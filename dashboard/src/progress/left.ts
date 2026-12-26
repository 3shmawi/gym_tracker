import type { Lang } from '../core/prefs';
import { numberLocale } from '../i18n';
import { LIMITS } from '../plans/model';

/** Reps left as text inside a sentence: "2", or "5+" kept in one piece in right-to-left text. */
export function leftCount(lang: Lang, rir: number): string {
  const n = new Intl.NumberFormat(numberLocale(lang)).format(Math.min(rir, LIMITS.maxTargetRir));
  return rir >= LIMITS.maxTargetRir ? `\u2066${n}+\u2069` : n;
}
