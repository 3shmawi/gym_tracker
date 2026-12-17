import type { Lang } from '../core/prefs';
import { useI18n } from '../i18n';
import { alertParts, type AlertLike } from './alertText';

/** Who, how much and why, as plain text. Server text (staff, reason) is inside <bdi>, so Arabic and Latin mix safely. */
export function AlertDetail({ lang, alert }: { readonly lang: Lang; readonly alert: AlertLike }) {
  const { t } = useI18n();
  return (
    <>
      {alertParts(lang, alert, t).map((part, i) => (
        <span key={part.type}>
          {i > 0 ? ' · ' : ''}
          {part.type === 'amount' || part.type === 'count' ? <span class="num">{part.text}</span> : part.type === 'summary' ? <span>{part.text}</span> : <bdi>{part.text}</bdi>}
        </span>
      ))}
    </>
  );
}
