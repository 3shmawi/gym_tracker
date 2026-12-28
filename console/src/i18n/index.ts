import { createContext } from 'preact';
import { useContext } from 'preact/hooks';
import type { ApiError } from '../core/api.ts';
import { LOG_ACTIONS, LOG_RESULTS } from '../core/audit.ts';
import type { CeremonyError } from '../core/passkeys.ts';
import type { Lang } from '../core/prefs.ts';
import { relativeParts } from '../core/relative.ts';
import { ar } from './ar.ts';
import { en, type Strings } from './en.ts';

export const DICTIONARIES: Record<Lang, Strings> = { ar, en };

export const fill = (text: string, values: Record<string, string | number>): string =>
  text.replace(/\{(\w+)\}/g, (all, key: string) => String(values[key] ?? all));

/** `stale` answers are dropped before this is asked. */
export type ErrorKind = Exclude<ApiError, 'stale'> | CeremonyError;

export function errorText(t: Strings, kind: ErrorKind, where: 'sign_in' | 'code' | 'action'): string {
  const texts: Record<ErrorKind, string> = {
    offline: t.errOffline,
    network: t.errNetwork,
    throttled: t.errThrottled,
    refused: where === 'sign_in' ? t.errRefusedSignIn : where === 'code' ? t.errRefusedCode : t.errGeneric,
    not_confirmed: t.errNotConfirmed,
    blocked: t.errBlocked,
    second_passkey: t.errSecondPasskey,
    same_passkey: t.errSamePasskey,
    too_many: t.errTooMany,
    last_two: t.errLastTwo,
    passkey_not_found: t.errNotFound,
    gym_not_found: t.gymGone,
    note_changed: t.noteChanged,
    invalid_note: t.errInvalidNote,
    terms_not_ready: t.errTermsNotReady,
    invalid_place: t.errInvalidPlace,
    already_coach: t.errAlreadyCoach,
    place_exists: t.errPlaceExists,
    no_invite: t.errNoInvite,
    forbidden_origin: t.errOrigin,
    not_found: t.offTitle,
    no_session: t.expiredTitle,
    error: t.errGeneric,
    cancelled: t.errCancelled,
    passkey: t.errPasskey,
  };
  return texts[kind];
}

export function logAction(t: Strings, action: string): { text: string; known: boolean } {
  const known = LOG_ACTIONS.find((a) => a === action);
  return { text: known ? t[`log_${known}`] : t.log_unknown, known: known !== undefined };
}

export function logResult(t: Strings, result: string): { text: string; known: boolean } {
  const known = LOG_RESULTS.find((r) => r === result);
  return { text: known ? t[`result_${known}`] : t.result_unknown, known: known !== undefined };
}

export const LangContext = createContext<Lang>('ar');

export function useI18n() {
  const lang = useContext(LangContext);
  const t = DICTIONARIES[lang];
  // The person's own time zone; Latin digits, as elsewhere in Azm.
  const format = new Intl.DateTimeFormat(lang === 'ar' ? 'ar-EG-u-nu-latn' : 'en-GB', { dateStyle: 'medium', timeStyle: 'short' });
  // Day/month/year in both languages: the Arabic pattern reads backwards in a row of digits.
  const days = new Intl.DateTimeFormat('en-GB', { day: '2-digit', month: '2-digit', year: 'numeric' });
  const relative = new Intl.RelativeTimeFormat(lang === 'ar' ? 'ar-EG-u-nu-latn' : 'en-GB', { numeric: 'auto' });
  return {
    t,
    lang,
    date: (iso: string) => format.format(new Date(iso)),
    /** The date alone. */
    day: (iso: string) => days.format(new Date(iso)),
    ago: (iso: string) => relative.format(...relativeParts(Date.parse(iso), Date.now())),
  };
}
