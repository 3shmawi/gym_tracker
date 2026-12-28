// The Gyms list's search and filters: pure, done in the page.
import type { GymRow } from './shapes.ts';

/** Lower case, without Arabic diacritics or tatweel, and with أإآٱ as ا, ى as ي and ة as ه. */
export function normalizeSearch(text: string): string {
  return (
    text
      // Splits a letter from its hamza or madda, which the next line removes.
      .normalize('NFKD')
      .replace(/[\p{Mn}\u0640]/gu, '')
      .replace(/\u0671/g, 'ا')
      .replace(/ى/g, 'ي')
      .replace(/ة/g, 'ه')
      .toLowerCase()
      .trim()
  );
}

export const FILTERS = ['all', 'gym', 'coach', 'renews', 'quiet'] as const;
export type Filter = (typeof FILTERS)[number];

export const DAY_MS = 24 * 60 * 60_000;

/** When the plan runs out: the trial's end, else Cloud's. */
export const renewal = (gym: Pick<GymRow, 'license' | 'trialUntil' | 'cloudUntil'>): string | null =>
  gym.license === 'trial' ? gym.trialUntil : gym.cloudUntil;

function matches(gym: GymRow, filter: Filter, now: number): boolean {
  switch (filter) {
    case 'all':
      return true;
    case 'gym':
    case 'coach':
      return gym.kind === filter;
    case 'renews': {
      // Within 30 days, or already passed.
      const date = renewal(gym);
      return date !== null && Date.parse(date) <= now + 30 * DAY_MS;
    }
    case 'quiet':
      return Date.parse(gym.lastActivity ?? gym.createdAt) < now - 14 * DAY_MS;
  }
}

export interface Query {
  readonly search: string;
  readonly filter: Filter;
  readonly demo: boolean;
}

export function filterGyms(gyms: readonly GymRow[], query: Query, now: number): GymRow[] {
  const wanted = normalizeSearch(query.search);
  return gyms.filter(
    (gym) =>
      (query.demo || !gym.demo) &&
      matches(gym, query.filter, now) &&
      (wanted === '' || [gym.name, gym.owner ?? ''].some((value) => normalizeSearch(value).includes(wanted))),
  );
}
