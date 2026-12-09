import { describe, expect, it } from 'vitest';
import { writeTestCustomer } from '../../src/desksync/debug';
import { DeskStore } from '../../src/desksync/store';
import { verifyChain } from './fixtures';
import { nodeSqliteDb } from './nodeDb';

describe('writeTestCustomer', () => {
  it('uses A + 8 digits from the meta counter and keeps the chain valid', async () => {
    const db = nodeSqliteDb();
    const store = new DeskStore(db);
    expect(await writeTestCustomer(store)).toBe('A00000001');
    expect(await writeTestCustomer(store)).toBe('A00000002');
    expect(await store.getMeta('next_barcode')).toBe('3');
    expect(await verifyChain(db)).toBe(2);
  });
});
