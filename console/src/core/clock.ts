// The server's session limits, mirrored so the page forgets what it shows even
// when nothing is asked of the server (migration 0073).

export const IDLE_MS = 15 * 60_000;
export const TOTAL_MS = 8 * 60 * 60_000;
/** A one-time code's session: from its start, used or not. */
export const ENROL_MS = 30 * 60_000;
export const WARN_MS = 2 * 60_000;

export interface Times {
  readonly enrol: boolean;
  readonly signedInAt: number;
  /** When the last call that the server accepted was sent. */
  readonly lastCallAt: number;
}

/** Milliseconds left; 0 or less is over. */
export const remaining = (times: Times, now: number): number =>
  (times.enrol ? times.signedInAt + ENROL_MS : Math.min(times.lastCallAt + IDLE_MS, times.signedInAt + TOTAL_MS)) - now;

/** Whether the 8 hour limit ends it first: then staying signed in is not possible. */
export const atTotalLimit = (times: Times): boolean => times.signedInAt + TOTAL_MS <= times.lastCallAt + IDLE_MS;

export function minutesSeconds(ms: number): string {
  const total = Math.max(0, Math.ceil(ms / 1000));
  const h = Math.floor(total / 3600);
  const m = String(Math.floor(total / 60) % 60).padStart(2, '0');
  const s = String(total % 60).padStart(2, '0');
  return h > 0 ? `${h}:${m}:${s}` : `${m}:${s}`;
}
