import type { Failure } from '../core/failure';
import type { Lang } from '../core/prefs';
import type { I18n, MessageKey } from '../i18n';
import { formatDate, failureText } from '../ui/memberText';
import type { CoachingError } from './coaching';

type T = I18n['t'];

const ERROR_KEYS: Readonly<Record<CoachingError, MessageKey>> = {
  forbidden: 'fail.forbidden',
  not_found: 'fail.notFound',
  already_decided: 'coach.err.alreadyDecided',
  client_limit: 'coach.err.clientLimit',
  already_member: 'coach.err.alreadyMember',
  rate_limited: 'coach.err.rateLimited',
  bad_phone: 'coach.err.badPhone',
  invalid: 'coach.err.invalid',
  unknown: 'fail.server',
};

/** The message for a refusal the server put inside its answer. Never the server's own text. */
export const coachingErrorText = (t: T, error: CoachingError): string => t(ERROR_KEYS[error]);

/** The message for a failed call (offline, session ended, ...). */
export const coachingFailureText = (t: T, failure: Failure): string => failureText(t, failure);

const DAY = 86_400_000;

/** "today", "yesterday", "3 days ago", or the date after a week. */
export function whenText(t: T, lang: Lang, date: Date, now: Date): string {
  const days = Math.floor((now.getTime() - date.getTime()) / DAY);
  if (days <= 0) return t('coach.when.today');
  if (days === 1) return t('coach.when.yesterday');
  if (days < 7) return t('coach.when.days', { count: days });
  return formatDate(lang, date);
}
