// The help search: the same scoring as the app's `SearchGuide` (lib/features/guide/domain/usecases/search_guide.dart).
import { normalizeText } from './normalize';

/** Characters of the query that count; the rest is ignored. */
export const MAX_QUERY_LENGTH = 300;
/** Most results shown. */
export const MAX_RESULTS = 5;

/** One action in one language: a title and keywords. */
export interface GuideEntry<A extends string> {
  readonly action: A;
  readonly title: string;
  readonly keywords: string;
}

const wordsOf = (text: string): string[] => normalizeText(text).split(' ').filter((w) => w !== '');

/**
 * The `available` actions that fit `query`, best first. Each query word scores 2 against an entry when it
 * equals a word of its title or keywords, 1 when it is a prefix (two letters or more) of one. `entries` holds
 * one entry per action and language and their scores add up; ties keep the order of `order`.
 */
export function searchGuide<A extends string>(query: string, entries: readonly GuideEntry<A>[], available: ReadonlySet<A>, order: readonly A[]): A[] {
  const words = wordsOf(Array.from(query).slice(0, MAX_QUERY_LENGTH).join(''));
  if (words.length === 0) return [];
  const scores = new Map<A, number>();
  for (const entry of entries) {
    if (!available.has(entry.action)) continue;
    const terms = new Set([...wordsOf(entry.title), ...wordsOf(entry.keywords)]);
    let score = 0;
    for (const word of words) {
      if (terms.has(word)) score += 2;
      else if (Array.from(word).length >= 2 && [...terms].some((term) => term.startsWith(word))) score += 1;
    }
    if (score > 0) scores.set(entry.action, (scores.get(entry.action) ?? 0) + score);
  }
  return [...scores.keys()]
    .sort((a, b) => (scores.get(b) ?? 0) - (scores.get(a) ?? 0) || order.indexOf(a) - order.indexOf(b))
    .slice(0, MAX_RESULTS);
}
