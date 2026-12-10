// The words of a subscription (status chip, "18 days left", "Ended 4 days ago"):
// pure, from the derived `SubView`; the boards' texts (Customer / CheckIn).
import type { Lang } from '../core/prefs';
import { daysBetween } from '../desksync/days';
import type { SubView } from '../desksync/derive';
import type { I18n, MessageKey } from '../i18n';
import { shortDay } from './format';

export type StatusTone = 'ok' | 'warn' | 'err' | 'keep' | 'new' | 'quiet';

export interface StatusChip {
  key: MessageKey;
  tone: StatusTone;
}

/** The chip of a customer's current subscription (`null` = never had one). */
export function statusChip(view: SubView | null): StatusChip {
  if (view === null) return { key: 'dk.status.none', tone: 'quiet' };
  switch (view.status) {
    case 'active':
      return { key: 'dk.status.active', tone: 'ok' };
    case 'frozen':
      return { key: 'dk.status.frozen', tone: 'keep' };
    case 'expired':
      return { key: 'dk.status.expired', tone: 'err' };
    case 'no_sessions':
      return { key: 'dk.status.no_sessions', tone: 'warn' };
    case 'not_started':
      return { key: 'dk.status.not_started', tone: 'quiet' };
    case 'voided':
      return { key: 'dk.status.none', tone: 'quiet' };
  }
}

/** "18 days left", "Ended 4 days ago", "Frozen since 3 December", "12 of 12 sessions". */
export function subLine(i18n: I18n, lang: Lang, view: SubView | null, today: string, pkgSessions: number | null): string {
  const { t } = i18n;
  if (view === null) return t('dk.status.none');
  switch (view.status) {
    case 'active': {
      const days = t('dk.sub.daysLeft', { n: view.daysLeft });
      return view.sessionsLeft === null ? days : `${days} · ${t('dk.sub.sessionsLeft', { n: view.sessionsLeft })}`;
    }
    case 'frozen':
      return t('dk.sub.frozenSince', { day: shortDay(lang, view.frozenSince ?? today) });
    case 'expired':
      return t('dk.sub.endedAgo', { n: Math.max(0, daysBetween(view.endDate ?? today, today)) });
    case 'no_sessions':
      return pkgSessions === null ? t('dk.status.no_sessions') : t('dk.sub.sessionsUsed', { used: pkgSessions, total: pkgSessions });
    case 'not_started':
      return t('dk.sub.startsOn', { day: shortDay(lang, view.startDate) });
    case 'voided':
      return t('dk.status.none');
  }
}

/** The first letter of a name, for the avatar. */
export const initialOf = (name: string): string => Array.from(name.trim())[0] ?? '?';

const REFUSED: Record<string, MessageKey> = {
  frozen: 'dk.res.frozen',
  expired: 'dk.res.expired',
  no_sessions: 'dk.res.no_sessions',
  none: 'dk.res.none',
  not_started: 'dk.res.not_started',
};

/** The chip of one check-in row: allowed, override, refused for a reason, or cancelled. */
export function resultChip(result: string, voided: boolean): StatusChip {
  if (voided) return { key: 'dk.res.voided', tone: 'quiet' };
  if (result === 'ok') return { key: 'dk.res.ok', tone: 'ok' };
  if (result === 'override') return { key: 'dk.res.override', tone: 'new' };
  return { key: REFUSED[result] ?? 'dk.res.none', tone: 'err' };
}
