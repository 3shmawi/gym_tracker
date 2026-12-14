import type { ReportRange } from './api';
import type { DateRange } from './ranges';

// The last few Money replies, in memory only (M9): money data on a shared browser
// must never be written to browser storage. A page keeps one; it goes with the page (gym switch,
// sign-out), and is emptied by a refresh and by any `forbidden`.

export const CACHE_SIZE = 5;
/** A reply older than this is asked for again. */
export const CACHE_MAX_AGE_MS = 5 * 60_000;

export class ReportCache {
  private readonly entries = new Map<string, { readonly report: ReportRange; readonly at: number }>();

  static key(gymId: string, range: DateRange, previous: DateRange | null): string {
    return `${gymId}|${range.from}|${range.to}|${previous?.from ?? ''}|${previous?.to ?? ''}`;
  }

  get(key: string, now = Date.now()): ReportRange | null {
    const hit = this.entries.get(key);
    if (!hit) return null;
    if (now - hit.at > CACHE_MAX_AGE_MS) {
      this.entries.delete(key);
      return null;
    }
    return hit.report;
  }

  set(key: string, report: ReportRange, now = Date.now()): void {
    this.entries.delete(key);
    this.entries.set(key, { report, at: now });
    while (this.entries.size > CACHE_SIZE) {
      const oldest = this.entries.keys().next();
      if (oldest.done) break;
      this.entries.delete(oldest.value);
    }
  }

  clear(): void {
    this.entries.clear();
  }

  get size(): number {
    return this.entries.size;
  }
}
