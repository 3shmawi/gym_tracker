import { describe, expect, it } from 'vitest';
import { DeskError } from '../../src/desksync/errors';
import { getPackage, listPackages, savePackage } from '../../src/desksync/packages';
import { DeskRuleError } from '../../src/desksync/store';
import { actorOf, expectValidChain, makeDesk, outboxCount, setReadOnly, staffWith } from './deskHelpers';

const codeOf = async (p: Promise<unknown>): Promise<string> => {
  try {
    await p;
  } catch (error: unknown) {
    if (error instanceof DeskError || error instanceof DeskRuleError) return `${error.code}${error instanceof DeskError && error.field !== undefined ? `:${error.field}` : ''}`;
    throw error;
  }
  return 'none';
};

const base = { name: 'Monthly', days: 30, list_price: 50_000 };

describe('packages', () => {
  it('creates with defaults', async () => {
    const desk = await makeDesk();
    const id = await savePackage(desk.ctx, desk.owner, base);
    expect(await getPackage(desk.store, id)).toMatchObject({ name: 'Monthly', days: 30, sessions: null, list_price: 50_000, max_freeze_days: 30, private: false, active: true });
    expect(await expectValidChain(desk)).toBeGreaterThan(0);
  });

  it('updates the whole row, keeping omitted flags', async () => {
    const desk = await makeDesk();
    const id = await savePackage(desk.ctx, desk.owner, { ...base, sessions: 12, private: true });
    await savePackage(desk.ctx, desk.owner, { id, name: 'Monthly 12', days: 30, list_price: 60_000, sessions: 12 });
    expect(await getPackage(desk.store, id)).toMatchObject({ name: 'Monthly 12', list_price: 60_000, sessions: 12, private: true, active: true });
    await savePackage(desk.ctx, desk.owner, { id, ...base, active: false });
    expect((await getPackage(desk.store, id))?.active).toBe(false);
    expect((await desk.store.read<{ n: number }>('SELECT count(*) AS n FROM packages'))[0]?.n).toBe(1);
    await expectValidChain(desk);
  });

  it('lists active first, then by name', async () => {
    const desk = await makeDesk();
    await savePackage(desk.ctx, desk.owner, { ...base, name: 'B' });
    await savePackage(desk.ctx, desk.owner, { ...base, name: 'A', active: false });
    await savePackage(desk.ctx, desk.owner, { ...base, name: 'C' });
    expect((await listPackages(desk.store, { includeInactive: true })).map((p) => p.name)).toEqual(['B', 'C', 'A']);
    expect((await listPackages(desk.store)).map((p) => p.name)).toEqual(['B', 'C']);
  });

  it('is owner only', async () => {
    const desk = await makeDesk();
    expect(await codeOf(savePackage(desk.ctx, actorOf(staffWith('subscribe')), base))).toBe('owner_needed');
    await savePackage(desk.ctx, actorOf(staffWith(), true), base);
  });

  it('refuses an unknown id', async () => {
    const desk = await makeDesk();
    expect(await codeOf(savePackage(desk.ctx, desk.owner, { ...base, id: '0194a1b2-0000-7000-8000-00000000ffff' }))).toBe('not_found');
  });

  it('refuses hostile input and writes nothing', async () => {
    const desk = await makeDesk();
    const before = await outboxCount(desk);
    const cases: [Record<string, unknown>, string][] = [
      [{ ...base, name: '' }, 'required:name'],
      [{ ...base, name: '   ' }, 'required:name'],
      [{ ...base, name: 'x'.repeat(81) }, 'too_long:name'],
      [{ ...base, name: 'x'.repeat(10_000) }, 'too_long:name'],
      [{ ...base, name: { a: 1 } }, 'invalid:name'],
      [{ ...base, name: ['a'] }, 'invalid:name'],
      [{ ...base, days: '30' }, 'invalid:days'],
      [{ ...base, days: Number.NaN }, 'invalid:days'],
      [{ ...base, days: 1.5 }, 'invalid:days'],
      [{ ...base, days: 0 }, 'out_of_range:days'],
      [{ ...base, days: 3651 }, 'out_of_range:days'],
      [{ ...base, sessions: 0 }, 'out_of_range:sessions'],
      [{ ...base, sessions: '5' }, 'invalid:sessions'],
      [{ ...base, list_price: -1 }, 'out_of_range:list_price'],
      [{ ...base, list_price: 50_000_001 }, 'out_of_range:list_price'],
      [{ ...base, list_price: '500' }, 'invalid:list_price'],
      [{ ...base, max_freeze_days: -1 }, 'out_of_range:max_freeze_days'],
      [{ ...base, private: 1 }, 'invalid:private'],
      [{ ...base, active: 'yes' }, 'invalid:active'],
    ];
    for (const [input, want] of cases) expect(await codeOf(savePackage(desk.ctx, desk.owner, input))).toBe(want);
    expect(await outboxCount(desk)).toBe(before);
  });

  it('stores an injection-like name verbatim and the table survives', async () => {
    const desk = await makeDesk();
    const id = await savePackage(desk.ctx, desk.owner, { ...base, name: "x'); DROP TABLE packages; --" });
    expect((await getPackage(desk.store, id))?.name).toBe("x'); DROP TABLE packages; --");
  });

  it('a read-only desk refuses the write', async () => {
    const desk = await makeDesk();
    await setReadOnly(desk);
    const before = await outboxCount(desk);
    expect(await codeOf(savePackage(desk.ctx, desk.owner, base))).toBe('read_only');
    expect(await outboxCount(desk)).toBe(before);
  });
});
