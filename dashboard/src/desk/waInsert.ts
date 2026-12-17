/** The `{name}` tokens of a message template, as [start, end) ranges. */
export function tokenRanges(value: string): [number, number][] {
  const ranges: [number, number][] = [];
  for (const match of value.matchAll(/\{[^{}]*\}/g)) ranges.push([match.index, match.index + match[0].length]);
  return ranges;
}

/**
 * Where a chip goes: the caret (or selection) as the person left it, never inside
 * a `{token}`. A caret inside a token moves to just after its `}`; a selection
 * that cuts through a token grows to cover the whole token. No caret yet: the end.
 */
export function insertRange(value: string, caret: { start: number; end: number } | null): { start: number; end: number } {
  if (caret === null) return { start: value.length, end: value.length };
  let start = Math.min(Math.max(0, caret.start), value.length);
  let end = Math.min(Math.max(start, caret.end), value.length);
  const ranges = tokenRanges(value);
  if (start === end) {
    for (const [from, to] of ranges) {
      if (start > from && start < to) {
        start = to;
        end = to;
        break;
      }
    }
    return { start, end };
  }
  for (const [from, to] of ranges) {
    if (start > from && start < to) start = from;
    if (end > from && end < to) end = to;
  }
  return { start, end };
}
