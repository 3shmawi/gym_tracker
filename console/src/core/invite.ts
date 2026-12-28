// The invite text the owner sends by hand: Azm sends no email for it.
import { fill } from '../i18n/index.ts';
import type { Strings } from '../i18n/en.ts';

/** Where a gym owner or a coach signs in (docs/features/dashboard.md). */
export const DASHBOARD_URL = 'https://azmm-dash.pages.dev';

export const TRIAL_DAYS = [7, 14, 30] as const;
export type TrialDays = (typeof TRIAL_DAYS)[number];

export const daysText = (t: Strings, days: TrialDays): string => t[`days${days}`];

export interface Invitation {
  readonly name: string;
  readonly email: string;
  /** The last day, already written out; null before it exists. */
  readonly until: string | null;
  readonly days: TrialDays | null;
}

export function inviteLines(t: Strings, { name, email, until, days }: Invitation): { title: string; lines: string[] } {
  // Isolated, so that a name in the other direction can't reorder the sentence.
  const own = (text: string) => `\u2068${text}\u2069`;
  return {
    title: fill(t.msgTitle, { name: own(name) }),
    lines: [
      fill(t.msgSignIn, { url: DASHBOARD_URL, email }),
      ...(until === null ? [] : [fill(t.msgUntil, { date: until })]),
      ...(days === null ? [] : [fill(t.msgTrial, { days: daysText(t, days) })]),
      t.msgDeletion,
    ],
  };
}

export function inviteText(t: Strings, invitation: Invitation): string {
  const { title, lines } = inviteLines(t, invitation);
  return [title, ...lines].join('\n');
}
