import type { Lang } from '../core/prefs';
import type { I18n, MessageKey } from '../i18n';
import type { IconName } from '../ui/icons';
import type { AlertKind } from './api';
import { egp } from './money';

// The words of the 20 alert kinds (Appendix C of docs/designs/gym_desk.md), shared
// by the Today and Alerts pages. Everything the server sent (staff name, reason) is
// plain text: cut here, wrapped in <bdi> by the pages, never markup. The `refs`
// of an alert are ids and counters and never go on screen.

type T = I18n['t'];

/** The longest piece of server text that is shown. */
export const MAX_TEXT = 120;

export const clip = (text: string): string => (text.length > MAX_TEXT ? `${text.slice(0, MAX_TEXT)}…` : text);

/** The part of an alert the line needs. */
export interface AlertLike {
  readonly kind: AlertKind;
  readonly staffName: string | null;
  readonly amount: number | null;
  readonly reason: string | null;
  /** Ids and counters only; used by the weekly summary, whose numbers are in them. */
  readonly refs?: Readonly<Record<string, string | number | boolean>> | undefined;
}

const titleKey = (kind: AlertKind): MessageKey => `owa.k.${kind}`;

/** The title of a kind. For a cash difference, the sign of the amount says short (negative) or over. */
export function alertTitle(t: T, kind: AlertKind, amount?: number | null): string {
  if (kind === 'cash_difference' && typeof amount === 'number' && amount !== 0) return t(amount < 0 ? 'owa.k.cash_short' : 'owa.k.cash_over');
  return t(titleKey(kind));
}

export interface DetailPart {
  readonly type: 'staff' | 'amount' | 'count' | 'reason' | 'summary';
  /** Plain text. Staff and reason are server text: show them inside <bdi>. */
  readonly text: string;
  /** For an amount: the money itself (integer piastres), so the page can show it as a <Money>. */
  readonly piastres?: number;
}

/** "+12%" / "-8%" / "0%"; ASCII sign and digits, so the line reads the same in both languages. */
export const pctText = (pct: number): string => `${pct > 0 ? '+' : ''}${Math.round(pct)}%`;

/** Who, how much and why, in that order; what is missing is left out. */
export function alertParts(lang: Lang, alert: AlertLike, t?: T): DetailPart[] {
  const parts: DetailPart[] = [];
  if (alert.kind === 'weekly_summary') {
    // Money in, the change against the week before, new subscriptions, members who stopped coming.
    if (alert.amount !== null) parts.push({ type: 'amount', text: egp(lang, alert.amount), piastres: alert.amount });
    const refs = alert.refs ?? {};
    const num = (key: string): number | null => {
      const value = refs[key];
      return typeof value === 'number' && Number.isFinite(value) ? value : null;
    };
    const pct = num('change_pct');
    const fresh = num('new');
    const gone = num('inactive');
    const words: string[] = [];
    if (pct !== null) words.push(pctText(pct));
    if (t && fresh !== null) words.push(t('owa.weeklyNew', { n: fresh }));
    if (t && gone !== null) words.push(t('owa.weeklyInactive', { n: gone }));
    if (words.length > 0) parts.push({ type: 'summary', text: words.join(' · ') });
    return parts;
  }
  if (alert.staffName) parts.push({ type: 'staff', text: clip(alert.staffName) });
  // The pending app check-ins keep their number in `amount`: a count, not money.
  if (alert.kind === 'app_checkin_pending' && alert.amount !== null && t) parts.push({ type: 'count', text: t('owa.pendingCount', { n: alert.amount }) });
  else if (alert.amount !== null) {
    const piastres = alert.kind === 'cash_difference' ? Math.abs(alert.amount) : alert.amount;
    parts.push({ type: 'amount', text: egp(lang, piastres), piastres });
  }
  if (alert.reason) parts.push({ type: 'reason', text: clip(alert.reason) });
  if (alert.kind === 'member_request' && t) {
    // Renewal or freeze, and "still waiting" once the server says the request sat for hours. Ids are never shown.
    const refs = alert.refs ?? {};
    const words = [t(refs.kind === 'freeze' ? 'dk.req.kind.freeze' : 'dk.req.kind.renew')];
    if (refs.stuck === true) words.push(t('owa.reqStuck'));
    parts.push({ type: 'summary', text: words.join(' · ') });
  }
  return parts;
}

/** The detail line as one string ("Sara · 75 EGP · closing the shift"). */
export const alertDetail = (_t: T, lang: Lang, alert: AlertLike): string => alertParts(lang, alert, _t).map((p) => p.text).join(' · ');

const ICONS: Readonly<Record<AlertKind, IconName>> = {
  void: 'close',
  refund: 'receipt',
  check_in_void: 'close',
  override: 'shield',
  discount_over_limit: 'receipt',
  extended: 'clock',
  owner_pin_used: 'lock',
  pin_lockout: 'lock',
  cash_difference: 'cash',
  ops_gap: 'alert',
  ops_break: 'alert',
  ops_rollback: 'alert',
  restore_from_local: 'backup',
  desk_conflict: 'alert',
  late_ops: 'swap',
  clock_wrong: 'clock',
  desk_silent: 'offline',
  desk_paired: 'monitor',
  app_checkin_pending: 'clock',
  app_checkin_far: 'scan',
  weekly_summary: 'chart',
  member_request: 'swap',
  door_code_changed: 'scan',
};

export const alertIcon = (kind: AlertKind): IconName => ICONS[kind];


