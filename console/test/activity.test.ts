import { describe, expect, it } from 'vitest';
import { mergeActivity } from '../src/core/activity.ts';

const day = (iso: string) => iso.slice(0, 10);
const at = (date: string, what: string) => ({ at: `${date}Z`, what });

describe('mergeActivity', () => {
  it('folds neighbours of one kind on one day, keeping the newest time', () => {
    expect(mergeActivity([at('2026-12-21T19:56', 'exercises'), at('2026-12-21T19:55', 'exercises'), at('2026-12-21T19:52', 'exercises')], day)).toEqual([
      { at: '2026-12-21T19:56Z', what: 'exercises', count: 3 },
    ]);
  });

  it('keeps another day, another kind and an interrupted run apart', () => {
    const lines = mergeActivity(
      [at('2026-12-21T09:00', 'desk'), at('2026-12-20T09:00', 'desk'), at('2026-12-20T08:00', 'staff'), at('2026-12-20T07:00', 'desk')],
      day,
    );
    expect(lines.map((line) => [line.what, line.count])).toEqual([['desk', 1], ['desk', 1], ['staff', 1], ['desk', 1]]);
  });

  it('is empty for nothing', () => {
    expect(mergeActivity([], day)).toEqual([]);
  });
});
