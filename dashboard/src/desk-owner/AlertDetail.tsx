import type { Lang } from '../core/prefs';
import { Money } from '../desk/Money';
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
          {part.type === 'amount' && part.piastres !== undefined ? <Money lang={lang} piastres={part.piastres} /> : part.type === 'amount' || part.type === 'count' ? <bdi class="num">{part.text}</bdi> : part.type === 'summary' ? <span>{part.text}</span> : <bdi>{part.text}</bdi>}
        </span>
      ))}
    </>
  );
}
