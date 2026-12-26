import type { Lang } from '../core/prefs';
import { numberLocale, type I18n } from '../i18n';
import type { SumHint } from './meals';
import { shownKcal, type Day, type Followed, type Problem } from './nutrition';

type T = I18n['t'];

const STATE_KEYS = { followed: 'nutrition.followed', partly: 'nutrition.partly', not_followed: 'nutrition.notFollowed' } as const;
/** A day's answer in words; a day without one is "Not logged", and today "Nothing yet". */
export const dayText = (t: T, followed: Followed | null, isToday: boolean): string => t(followed ? STATE_KEYS[followed] : isToday ? 'nutrition.nothingYet' : 'nutrition.notLogged');

/** A day with ticks says how many meals, unless the client said "Not followed". */
export const dayRowText = (t: T, day: Day | undefined, isToday: boolean): string =>
  day?.meals && day.followed !== 'not_followed' ? t('nutrition.mealsDone', { done: day.meals.done, total: day.meals.total }) : dayText(t, day?.followed ?? null, isToday);

/** What the first options add up to, against the targets. */
export function hintText(t: T, hint: SumHint): string {
  if (hint.kind === 'unknown') return t('nutrition.sum.unknown');
  if (hint.kind === 'on') return t('nutrition.sum.on', { kcal: shownKcal(hint.total) });
  return t(hint.kind === 'over' ? 'nutrition.sum.over' : 'nutrition.sum.under', { kcal: shownKcal(hint.total), by: shownKcal(hint.by) });
}

const PROBLEM_KEYS = {
  protein: 'nutrition.err.protein',
  carbs: 'nutrition.err.carbs',
  fat: 'nutrition.err.fat',
  water: 'nutrition.err.water',
  low: 'nutrition.err.low',
  high: 'nutrition.err.high',
  note: 'nutrition.err.note',
} as const;
export const problemText = (t: T, problem: Problem): string => t(PROBLEM_KEYS[problem]);

/** "Sat" for a 'YYYY-MM-DD' calendar date. */
export const shortWeekday = (lang: Lang, day: string): string => new Intl.DateTimeFormat(numberLocale(lang), { weekday: 'short', timeZone: 'UTC' }).format(new Date(`${day}T00:00:00Z`));

export const litresText = (t: T, lang: Lang, ml: number): string => t('nutrition.litres', { l: new Intl.NumberFormat(numberLocale(lang), { maximumFractionDigits: 2 }).format(ml / 1000) });
