import type { Lang } from '../core/prefs';
import { formatMoney, longDay } from '../desk/format';
import type { FollowupList } from '../desksync/followup';
import { renderTemplate, templateFor, waNumber, waText } from '../desksync/whatsapp';
import type { FollowupItem } from './api';

/**
 * The `https://wa.me/<digits>?text=<message>` link of a row, from the gym's
 * template (or the default of the language), built by the same helpers the desk
 * uses: the number rules, one-pass rendering, the 1,800-character cap. Null when
 * the member has no mobile number we can message, was deleted, or the finished
 * link is not an https wa.me one. Never log the result (it holds a phone).
 */
export function waLink(item: FollowupItem, list: FollowupList, templates: Readonly<Partial<Record<FollowupList, string>>>, lang: Lang): string | null {
  if (item.deleted) return null;
  const digits = waNumber(item.phone);
  if (digits === null) return null;
  const { template } = templateFor(lang, templates, list);
  const message = renderTemplate(template, {
    name: item.name,
    package: item.packageName ?? '',
    end_date: item.endDate === null ? '' : longDay(lang, item.endDate),
    amount: formatMoney(lang, item.debt),
  });
  const url = `https://wa.me/${digits}?text=${waText(message).encoded}`;
  try {
    const parsed = new URL(url);
    return parsed.protocol === 'https:' && parsed.host === 'wa.me' ? url : null;
  } catch {
    return null;
  }
}

/** Opens a link in a new tab with no opener and no referrer. */
export function openLink(url: string): void {
  window.open(url, '_blank', 'noopener,noreferrer');
}
