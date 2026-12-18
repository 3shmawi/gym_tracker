import type { Lang } from '../core/prefs';
import { numberLocale, translate, type I18n } from '../i18n';
import type { Banner, Chip } from '../desksync/deskState';
import { toLatinDigits } from '../desksync/text';

const MINUTE = 60_000;
const HOUR = 60 * MINUTE;
const DAY = 24 * HOUR;

/** "a moment ago", "5 min ago", "3 h ago", "2 days ago". */
export function ago(i18n: I18n, now: number, at: number): string {
  const diff = Math.max(0, now - at);
  if (diff < MINUTE) return i18n.t('dk.ago.now');
  if (diff < HOUR) return i18n.t('dk.ago.min', { n: Math.floor(diff / MINUTE) });
  if (diff < DAY) return i18n.t('dk.ago.hour', { n: Math.floor(diff / HOUR) });
  return i18n.t('dk.ago.day', { n: Math.floor(diff / DAY) });
}

/** "Tuesday 9 December" and "5:41 PM", digits 0-9 in both languages. */
export function clockParts(lang: Lang, ms: number): { date: string; time: string } {
  const locale = numberLocale(lang);
  return {
    date: new Intl.DateTimeFormat(locale, { weekday: 'long', day: 'numeric', month: 'long' }).format(ms),
    time: new Intl.DateTimeFormat(locale, { hour: 'numeric', minute: '2-digit' }).format(ms),
  };
}

export function formatWhen(lang: Lang, ms: number): string {
  const { date, time } = clockParts(lang, ms);
  return `${date} · ${time}`;
}

/** "Today · 3:10 AM", "Yesterday · 3:05 AM", "7 December · 3:02 AM" (local days). */
export function dayWhen(i18n: I18n, lang: Lang, now: number, ms: number): string {
  const locale = numberLocale(lang);
  const time = new Intl.DateTimeFormat(locale, { hour: 'numeric', minute: '2-digit' }).format(ms);
  const dayOf = (t: number) => new Date(t).toDateString();
  const yesterday = new Date(now);
  yesterday.setDate(yesterday.getDate() - 1);
  let day: string;
  if (dayOf(ms) === dayOf(now)) day = i18n.t('dk.day.today');
  else if (dayOf(ms) === yesterday.toDateString()) day = i18n.t('dk.day.yesterday');
  else day = new Intl.DateTimeFormat(locale, { day: 'numeric', month: 'long' }).format(ms);
  return `${day} · ${time}`;
}

/** m:ss for the lockout countdown. */
export function mmss(ms: number): string {
  const total = Math.max(0, Math.ceil(ms / 1000));
  return `${Math.floor(total / 60)}:${String(total % 60).padStart(2, '0')}`;
}

export function megabytes(lang: Lang, bytes: number): string {
  return new Intl.NumberFormat(numberLocale(lang), { maximumFractionDigits: 1, minimumFractionDigits: 1 }).format(bytes / 1_048_576);
}

export function duration(i18n: I18n, hours: number, minutes: number): string {
  if (hours > 0 && minutes > 0) return i18n.t('dk.dur.hm', { h: hours, m: minutes });
  if (hours > 0) return i18n.t('dk.dur.h', { h: hours });
  return i18n.t('dk.dur.m', { m: minutes });
}

export type Tone = 'info' | 'warn' | 'err';

export interface BannerText {
  tone: Tone;
  title: string;
  body: string;
  /** The action button, when the banner has one. */
  action: string | null;
}

/** The words of a banner (the pure `shellState` only has numbers). */
export function bannerText(banner: Banner, i18n: I18n): BannerText {
  const { t } = i18n;
  switch (banner.kind) {
    case 'retired':
      return { tone: 'err', title: t('dk.banner.retired.title'), body: t('dk.banner.retired.body'), action: null };
    case 'revoked':
      return { tone: 'err', title: t('dk.banner.revoked.title'), body: t('dk.banner.revoked.body'), action: null };
    case 'clock_wrong':
      return {
        tone: 'err',
        title: t(banner.ahead ? 'dk.banner.clockAhead.title' : 'dk.banner.clockBehind.title', { time: duration(i18n, banner.hours, banner.minutes) }),
        body: t('dk.banner.clock.body'),
        action: null,
      };
    case 'no_backup':
      return { tone: 'warn', title: t('dk.banner.noBackup.title', { n: banner.days }), body: t('dk.banner.noBackup.body'), action: t('dk.banner.noBackup.action') };
    case 'not_synced':
      return { tone: 'warn', title: t('dk.banner.notSynced.title', { n: banner.hours }), body: t('dk.banner.notSynced.body', { pending: banner.pending }), action: null };
    case 'cloud_ended':
      return { tone: 'warn', title: t('dk.banner.cloudEnded.title'), body: t('dk.banner.cloudEnded.body'), action: null };
    case 'offline':
      return { tone: 'info', title: t('dk.banner.offline.title'), body: t('dk.banner.offline.body'), action: null };
    case 'trial':
      return { tone: 'info', title: t('dk.banner.trial.title', { n: banner.daysLeft }), body: t('dk.banner.trial.body'), action: null };
    case 'trial_over':
      return { tone: 'err', title: t('dk.banner.trialOver.title'), body: t('dk.banner.trialOver.body'), action: null };
  }
}

export function chipText(chip: Chip, lastSyncAt: number | null, now: number, i18n: I18n): string {
  switch (chip.kind) {
    case 'synced':
      return lastSyncAt === null ? i18n.t('dk.chip.syncedNow') : i18n.t('dk.chip.synced', { when: ago(i18n, now, lastSyncAt) });
    case 'sending':
      return i18n.t('dk.chip.sending', { n: chip.pending });
    case 'offline':
      return i18n.t('dk.chip.offline', { n: chip.pending });
    case 'error':
      return i18n.t('dk.chip.error');
  }
}

/**
 * Piastres as "200 EGP" / "200 ج.م" (digits 0-9, no decimals when whole). In Arabic the whole amount is an
 * isolate (FSI…PDI) and its number a left-to-right island (LRI…PDI): next to a Latin package name, inside a
 * `.num` cell or in any sentence it always reads number then "ج.م", and a minus stays on the number.
 */
export function formatMoney(lang: Lang, piastres: number): string {
  const value = piastres / 100;
  const amount = new Intl.NumberFormat(numberLocale(lang), { minimumFractionDigits: Number.isInteger(value) ? 0 : 2, maximumFractionDigits: 2 }).format(value);
  if (lang !== 'ar') return translate(lang, 'dk.money', { amount });
  return `\u2068${translate(lang, 'dk.money', { amount: `\u2066${amount}\u2069` })}\u2069`;
}

/** "27 December" for a `YYYY-MM-DD` day (no zone shifts: the day is read as UTC). */
export function shortDay(lang: Lang, day: string): string {
  const [y, m, d] = day.split('-').map(Number);
  if (y === undefined || m === undefined || d === undefined) return day;
  return new Intl.DateTimeFormat(numberLocale(lang), { day: 'numeric', month: 'long', timeZone: 'UTC' }).format(Date.UTC(y, m - 1, d));
}

/** "14 December" for a moment, in the PC's zone. */
export function dayOfMoment(lang: Lang, ms: number): string {
  return new Intl.DateTimeFormat(numberLocale(lang), { day: 'numeric', month: 'long' }).format(ms);
}

/** "27 December 2026" for a `YYYY-MM-DD` day (digits 0-9 in both languages; the day is read as UTC). */
export function longDay(lang: Lang, day: string): string {
  const [y, m, d] = day.split('-').map(Number);
  if (y === undefined || m === undefined || d === undefined) return day;
  return new Intl.DateTimeFormat(numberLocale(lang), { day: 'numeric', month: 'long', year: 'numeric', timeZone: 'UTC' }).format(Date.UTC(y, m - 1, d));
}

/** "5:38 PM" in the PC's zone. */
export function timeOf(lang: Lang, ms: number): string {
  return new Intl.DateTimeFormat(numberLocale(lang), { hour: 'numeric', minute: '2-digit' }).format(ms);
}

/**
 * A typed amount in pounds as piastres, or null when it is not an amount.
 * Western, Arabic-Indic and Eastern Arabic-Indic digits; "." "," or the Arabic
 * decimal mark; up to 7 whole digits and 2 decimals. Empty is 0. No sign, no
 * exponent, no spaces inside. The text is split, never multiplied as a float.
 */
export function parseMoney(text: string): number | null {
  const typed = toLatinDigits(text.trim().replace(/[,\u066B]/g, '.'));
  if (typed === '') return 0;
  const match = /^(\d{1,7})(?:\.(\d{1,2}))?$/.exec(typed);
  if (match === null) return null;
  return Number(match[1]) * 100 + Number((match[2] ?? '').padEnd(2, '0'));
}

/** Piastres as the text of an amount field: "200", "12.5", "12.05". */
export function moneyText(piastres: number): string {
  const whole = Math.floor(piastres / 100);
  const cents = piastres % 100;
  return cents === 0 ? String(whole) : `${whole}.${String(cents).padStart(2, '0').replace(/0$/, '')}`;
}

/** Piastres as a plain number for a table cell: "3,420", "12.5" (digits 0-9, no unit). */
export function formatPlain(lang: Lang, piastres: number): string {
  const value = piastres / 100;
  return new Intl.NumberFormat(numberLocale(lang), { minimumFractionDigits: Number.isInteger(value) ? 0 : 2, maximumFractionDigits: 2 }).format(value);
}

/** Like `formatPlain` with the sign always shown: "+10", "−75", "0". */
export function formatSigned(lang: Lang, piastres: number): string {
  if (piastres === 0) return formatPlain(lang, 0);
  return `${piastres > 0 ? '+' : '−'}${formatPlain(lang, Math.abs(piastres))}`;
}

/** The unit word of an amount: "EGP" / "ج.م" (the `dk.money` text without its number). */
export function moneyUnit(lang: Lang): string {
  return translate(lang, 'dk.money', { amount: '' }).trim();
}
