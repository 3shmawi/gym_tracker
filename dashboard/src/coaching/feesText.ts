import type { Lang } from '../core/prefs';
import type { I18n } from '../i18n';
import { calendarDate } from './checkinsText';
import type { FeeError, FeeState, Method, PaymentProblem } from './fees';
import { daysBetween } from './fees';

type T = I18n['t'];

const METHOD_KEYS = { cash: 'fees.method.cash', instapay: 'fees.method.instapay', wallet: 'fees.method.wallet', bank: 'fees.method.bank', other: 'fees.method.other' } as const;
export const methodText = (t: T, method: Method): string => t(METHOD_KEYS[method]);

/** The message for a refusal the server put inside its answer. Never the server's own text. */
export function feeErrorText(t: T, error: FeeError): string {
  switch (error) {
    case 'rate_limited':
      return t('fees.err.rateLimited');
    case 'invalid':
      return t('fees.err.invalid');
    case 'not_found':
      return t('fees.err.notFound');
    default:
      return t('fail.server');
  }
}

export function problemText(t: T, problem: PaymentProblem): string {
  switch (problem) {
    case 'amount':
      return t('fees.err.amount');
    case 'method':
      return t('fees.err.method');
    case 'date':
      return t('fees.err.date');
    case 'covers':
      return t('fees.err.covers');
    default:
      return t('fees.err.note');
  }
}

/** "Due since 3 days" / "Due in 2 days" / "Due today", or null when the date is not close or past (paid, or no payment yet). */
export function dueText(t: T, paidUntil: string | null, today: string): string | null {
  if (paidUntil === null) return null;
  const left = daysBetween(today, paidUntil);
  if (left < 0) return t('fees.dueSince', { n: -left });
  if (left === 0) return t('fees.dueToday');
  if (left <= 7) return t('fees.dueIn', { n: left });
  return null;
}

/** The state a date has on `today`, with the server's rules (before today = due; within a week = due soon). */
export function stateOf(paidUntil: string | null, today: string): FeeState {
  if (paidUntil === null) return 'none';
  const left = daysBetween(today, paidUntil);
  return left < 0 ? 'due' : left <= 7 ? 'due_soon' : 'paid';
}

export const dateText = (lang: Lang, date: string): string => calendarDate(lang, date);
