import { beforeEach, describe, expect, it } from 'vitest';
import { atTotalLimit, ENROL_MS, IDLE_MS, minutesSeconds, remaining, TOTAL_MS } from '../src/core/clock';
import { endSession, sessionLeft, sessionToken, startSession, touchSession } from '../src/core/session';

const MIN = 60_000;

describe('the session clock', () => {
  beforeEach(endSession);

  it('ends 15 minutes after the last call', () => {
    const times = { enrol: false, signedInAt: 0, lastCallAt: 10 * MIN };
    expect(remaining(times, 10 * MIN)).toBe(IDLE_MS);
    expect(remaining(times, 25 * MIN - 1)).toBe(1);
    expect(remaining(times, 25 * MIN)).toBe(0);
    expect(atTotalLimit(times)).toBe(false);
  });

  it('never goes past 8 hours', () => {
    const times = { enrol: false, signedInAt: 0, lastCallAt: TOTAL_MS - MIN };
    expect(remaining(times, TOTAL_MS - MIN)).toBe(MIN);
    expect(remaining(times, TOTAL_MS)).toBe(0);
    expect(atTotalLimit(times)).toBe(true);
  });

  it('a call moves the idle limit, not the total one', () => {
    startSession('t', 0);
    expect(sessionLeft(14 * MIN)).toBe(MIN);
    touchSession(14 * MIN);
    expect(sessionLeft(14 * MIN)).toBe(IDLE_MS);
    touchSession(TOTAL_MS);
    expect(sessionLeft(TOTAL_MS)).toBe(0);
    endSession();
    expect(sessionToken()).toBeNull();
    expect(sessionLeft(0)).toBe(0);
    touchSession(1);
    expect(sessionLeft(1)).toBe(0);
  });

  it('a setup lasts 30 minutes, idle or not', () => {
    startSession('t', 0, true);
    expect(sessionLeft(29 * MIN)).toBe(MIN);
    touchSession(29 * MIN);
    expect(sessionLeft(ENROL_MS)).toBe(0);
  });

  it('writes the time left', () => {
    expect(minutesSeconds(14 * MIN + 20_000)).toBe('14:20');
    expect(minutesSeconds(-5)).toBe('00:00');
    expect(minutesSeconds(TOTAL_MS)).toBe('8:00:00');
  });
});
