// "3 days ago": the largest whole unit that fits.
const UNITS: readonly (readonly [Intl.RelativeTimeFormatUnit, number])[] = [
  ['year', 365 * 24 * 60 * 60],
  ['month', 30 * 24 * 60 * 60],
  ['day', 24 * 60 * 60],
  ['hour', 60 * 60],
  ['minute', 60],
];

/** The count (negative: in the past) and its unit. A time ahead of this device's clock is now. */
export function relativeParts(at: number, now: number): [number, Intl.RelativeTimeFormatUnit] {
  const seconds = Math.max(0, (now - at) / 1000);
  for (const [unit, size] of UNITS) {
    if (seconds >= size) return [-Math.floor(seconds / size), unit];
  }
  return [0, 'minute'];
}
