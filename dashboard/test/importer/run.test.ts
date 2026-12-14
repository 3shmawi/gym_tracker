import { describe, expect, it } from 'vitest';
import { guessMapping } from '../../src/importer/generic';
import { buildPlan, type Plan } from '../../src/importer/plan';
import { goLive, ImportError, importState, loadExisting, runImport } from '../../src/importer/run';
import { fakeSource } from '../../src/importer/source';
import { readAccess } from '../../src/importer/read';
import { createCustomer } from '../../src/desksync/customers';
import { staffWith, actorOf, expectValidChain, makeDesk, TODAY, type Desk } from '../desksync/deskHelpers';
import { fixture } from './fixtures';

const members = { table: 'M', key: 'id', name: 'name', phone: 'phone', barcode: 'card', gender: null, notes: null };
const subs = { table: 'S', key: null, member: 'mid', package: 'plan', start: 'start', end: 'end', days: null, price: 'price', paid: 'paid', remaining: null, sessionsLeft: null };
const mapping = { members, subscriptions: subs };

interface Data {
  M: Record<string, unknown>[];
  S: Record<string, unknown>[];
}
const data = (): Data => ({
  M: [
    { id: 1, name: 'Sam Fake', phone: '01000000001', card: 'C1' },
    { id: 2, name: 'Dee Fake', phone: '01000000002', card: '' },
  ],
  S: [
    { mid: 1, plan: 'Gold', start: '2026-12-01', end: '2026-12-30', price: 500, paid: 500 },
    { mid: 2, plan: 'Gold', start: '2026-12-05', end: '2027-01-03', price: 600, paid: 200 },
  ],
});

async function planOf(desk: Desk, d: Data): Promise<Plan> {
  return buildPlan(fakeSource({ M: d.M, S: d.S }), mapping, await loadExisting(desk.ctx), TODAY);
}
const count = async (desk: Desk, sql: string): Promise<number> => (await desk.store.read<{ n: number }>(sql))[0]?.n ?? 0;

describe('runImport', () => {
  it('writes customers, packages, subscriptions and payments that pass the shared rules', async () => {
    const desk = await makeDesk();
    const seen: number[] = [];
    const report = await runImport(desk.ctx, desk.owner, await planOf(desk, data()), { onProgress: (p) => seen.push(p.done) });
    expect(report).toMatchObject({ imported: 2, updated: 0, replaced: 0, unchanged: 0, packages: 1, members: 2, subscriptions: 2 });
    expect(seen).toEqual([1, 2]);
    expect(await count(desk, "SELECT count(*) AS n FROM customers WHERE source = 'import'")).toBe(2);
    expect(await count(desk, "SELECT count(*) AS n FROM payments WHERE source = 'import'")).toBe(2);
    const dee = await desk.store.read<{ barcode: string }>("SELECT barcode FROM customers WHERE source_id = 'm:2'");
    expect(dee[0]?.barcode).toMatch(/^A\d{8}$/);
    expect(await count(desk, 'SELECT count(*) AS n FROM packages WHERE active = 0')).toBe(1);
    await expectValidChain(desk);
    const state = await importState(desk.ctx);
    expect(state.goLiveAt).toBeNull();
    expect(JSON.stringify(state.last)).not.toContain('Sam');
  });

  it('a second import of the same file writes nothing', async () => {
    const desk = await makeDesk();
    await runImport(desk.ctx, desk.owner, await planOf(desk, data()));
    const before = await count(desk, 'SELECT count(*) AS n FROM outbox');
    const report = await runImport(desk.ctx, desk.owner, await planOf(desk, data()));
    expect(report).toMatchObject({ imported: 0, updated: 0, replaced: 0, unchanged: 2, packages: 0 });
    expect(await count(desk, 'SELECT count(*) AS n FROM outbox')).toBe(before);
  });

  it('a changed subscription voids the old one with the import_replaced reason and writes the new one', async () => {
    const desk = await makeDesk();
    await runImport(desk.ctx, desk.owner, await planOf(desk, data()));
    const d = data();
    const first = d.S[0];
    if (first) first.end = '2027-02-01';
    const report = await runImport(desk.ctx, desk.owner, await planOf(desk, d));
    expect(report).toMatchObject({ replaced: 1, unchanged: 1, imported: 0 });
    const voids = await desk.store.read<{ reason: string }>("SELECT reason FROM subscription_events WHERE kind = 'voided'");
    expect(voids.map((v) => v.reason)).toEqual(['import_replaced']);
    expect(await count(desk, "SELECT count(*) AS n FROM subscriptions WHERE source = 'import'")).toBe(3);
    await expectValidChain(desk);
  });

  it('a changed name updates the customer', async () => {
    const desk = await makeDesk();
    await runImport(desk.ctx, desk.owner, await planOf(desk, data()));
    const d = data();
    const first = d.M[0];
    if (first) first.name = 'Sam Renamed';
    const report = await runImport(desk.ctx, desk.owner, await planOf(desk, d));
    expect(report.updated + report.replaced).toBe(1);
    expect((await desk.store.read<{ name: string }>("SELECT name FROM customers WHERE source_id = 'm:1'"))[0]?.name).toBe('Sam Renamed');
    await expectValidChain(desk);
  });

  it('archives a member that left the file, unless the desk has rows for them; never touches desk-made customers', async () => {
    const desk = await makeDesk();
    await runImport(desk.ctx, desk.owner, await planOf(desk, data()));
    const made = await createCustomer(desk.ctx, desk.owner, { name: 'Desk Made' });
    const only = data();
    only.M = [only.M[0] ?? {}];
    only.S = [only.S[0] ?? {}];
    const report = await runImport(desk.ctx, desk.owner, await planOf(desk, only));
    expect(report.archived).toBe(1);
    expect((await desk.store.read<{ archived_at: number | null }>("SELECT archived_at FROM customers WHERE source_id = 'm:2'"))[0]?.archived_at).not.toBeNull();
    expect((await desk.store.read<{ archived_at: number | null }>('SELECT archived_at FROM customers WHERE id = ?', [made.id]))[0]?.archived_at).toBeNull();

    // A member with a desk-made payment is kept, not archived.
    const desk2 = await makeDesk();
    await runImport(desk2.ctx, desk2.owner, await planOf(desk2, data()));
    const dee = (await desk2.store.read<{ id: string }>("SELECT id FROM customers WHERE source_id = 'm:2'"))[0];
    await desk2.store.write([
      { table: 'payments', action: 'insert', row: { id: desk2.ctx.newId(), staff_id: desk2.owner.staff.id, customer_id: dee?.id ?? '', kind: 'payment', amount: 100, method: 'cash', subscription_id: null, sale_id: null, refund_of: null, cash_session_id: null, business_date: TODAY, source: 'desk' } },
    ]);
    const r2 = await runImport(desk2.ctx, desk2.owner, await planOf(desk2, only));
    expect(r2).toMatchObject({ archived: 0, kept: 1 });
  });

  it('only the owner can import; staff are refused', async () => {
    const desk = await makeDesk();
    await expect(runImport(desk.ctx, actorOf(staffWith()), await planOf(desk, data()))).rejects.toThrow();
  });

  it('after Go live an import is refused and nothing is written', async () => {
    const desk = await makeDesk();
    const plan = await planOf(desk, data());
    await goLive(desk.ctx, desk.owner);
    expect((await importState(desk.ctx)).goLiveAt).not.toBeNull();
    await expect(runImport(desk.ctx, desk.owner, plan)).rejects.toMatchObject({ code: 'live' });
    expect(await count(desk, 'SELECT count(*) AS n FROM customers')).toBe(0);
    await expect(goLive(desk.ctx, actorOf(staffWith()))).rejects.toThrow();
  });

  it('a plan with a blocker or no rows is refused', async () => {
    const desk = await makeDesk();
    const empty = buildPlan(fakeSource({ M: [], S: [] }), mapping, await loadExisting(desk.ctx), TODAY);
    await expect(runImport(desk.ctx, desk.owner, empty)).rejects.toBeInstanceOf(ImportError);
  });

  it('a failure reports how far it got and keeps the finished customers', async () => {
    const desk = await makeDesk();
    const plan = await planOf(desk, data());
    let calls = 0;
    const realWrite = desk.store.write.bind(desk.store);
    desk.store.write = ((ops: Parameters<typeof realWrite>[0], opts?: Parameters<typeof realWrite>[1]) => {
      calls += 1;
      if (calls === 3) throw new Error('disk full');
      return realWrite(ops, opts);
    });
    const error = await runImport(desk.ctx, desk.owner, plan).catch((e: unknown) => e);
    expect(error).toMatchObject({ code: 'failed', done: 1, total: 2 });
    desk.store.write = realWrite;
    // The next run picks up where it stopped: the first customer is not written twice.
    const report = await runImport(desk.ctx, desk.owner, await planOf(desk, data()));
    expect(report.imported).toBe(1);
    expect(await count(desk, "SELECT count(*) AS n FROM customers WHERE source = 'import'")).toBe(2);
    await expectValidChain(desk);
  });

  it('imports the real Access fixture end to end', async () => {
    const desk = await makeDesk();
    const read = readAccess(fixture('gym_small.accdb'));
    if (!read.ok) throw new Error(read.code);
    const db = fakeSource(Object.fromEntries(read.tables.map((t) => [t.name, t.rows])));
    const plan = buildPlan(db, guessMapping(db), await loadExisting(desk.ctx), TODAY);
    const report = await runImport(desk.ctx, desk.owner, plan);
    expect(report.imported).toBe(30);
    expect(await expectValidChain(desk)).toBeGreaterThan(30);
  });
});
