import type { Lang } from '../core/prefs';
import { numberLocale, type I18n } from '../i18n';
import type { Followed, Problem } from './nutrition';

type T = I18n['t'];

const STATE_KEYS = { followed: 'nutrition.followed', partly: 'nutrition.partly', not_followed: 'nutrition.notFollowed' } as const;
/** A day's answer in words; a day without one is "Not logged", and today "Nothing yet". */
export const dayText = (t: T, followed: Followed | null, isToday: boolean): string => t(followed ? STATE_KEYS[followed] : isToday ? 'nutrition.nothingYet' : 'nutrition.notLogged');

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
