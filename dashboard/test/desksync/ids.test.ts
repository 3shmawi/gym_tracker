import { describe, expect, it } from 'vitest';
import { uuidv7 } from '../../src/desksync/ids';

describe('uuidv7', () => {
  it('has the version and variant bits and the time in the first 48 bits', () => {
    const now = 1_765_300_000_123;
    const value = uuidv7(now, new Uint8Array(10).fill(0xff));
    expect(value).toMatch(/^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
    expect(parseInt(value.replace(/-/g, '').slice(0, 12), 16)).toBe(now);
  });
  it('is unique and sorts by time', () => {
    const a = uuidv7(1000);
    const b = uuidv7(2000);
    expect(a < b).toBe(true);
    expect(new Set(Array.from({ length: 200 }, () => uuidv7())).size).toBe(200);
  });
});
