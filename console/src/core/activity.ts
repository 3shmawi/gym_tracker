// A gym's recent activity, with repeats folded: pure.
export interface ActivityLine {
  readonly at: string;
  readonly what: string;
  readonly count: number;
}

/**
 * Neighbours of one kind on one day become one line, with the newest time and
 * how many there were. `day` names the day of a time, as the page shows it.
 */
export function mergeActivity(entries: readonly { readonly at: string; readonly what: string }[], day: (iso: string) => string): ActivityLine[] {
  const lines: ActivityLine[] = [];
  for (const { at, what } of entries) {
    const last = lines.at(-1);
    if (last && last.what === what && day(last.at) === day(at)) lines[lines.length - 1] = { ...last, count: last.count + 1 };
    else lines.push({ at, what, count: 1 });
  }
  return lines;
}
