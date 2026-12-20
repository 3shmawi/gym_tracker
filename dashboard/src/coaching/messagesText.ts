import type { Lang } from '../core/prefs';
import type { I18n } from '../i18n';
import type { MessageError, MessageProblem } from './messages';

type T = I18n['t'];

/** "12 Dec, 14:05" / "١٢ ديسمبر" with Western digits, in the browser's time zone. */
export function formatDateTime(lang: Lang, date: Date): string {
  return new Intl.DateTimeFormat(lang === 'ar' ? 'ar-EG-u-nu-latn' : 'en-GB', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' }).format(date);
}

/** The message for a refusal the server put inside its answer. Never the server's own text. */
export function messageErrorText(t: T, error: MessageError): string {
  switch (error) {
    case 'muted':
      return t('coach.msg.err.muted');
    case 'rate_limited':
      return t('coach.msg.err.rateLimited');
    case 'invalid':
      return t('coach.msg.err.invalid');
    case 'too_late':
      return t('coach.msg.err.tooLate');
    case 'not_found':
      return t('coach.msg.err.notFound');
    case 'forbidden':
      return t('fail.forbidden');
    default:
      return t('fail.server');
  }
}

export function problemText(t: T, problem: MessageProblem): string {
  return problem === 'empty' ? t('coach.msg.err.empty') : problem === 'too_long' ? t('coach.msg.err.long') : t('coach.msg.err.chars');
}
