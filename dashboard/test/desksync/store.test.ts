import { GENESIS, opHash } from '@desk-shared/hash';
import { describe, expect, it } from 'vitest';
import { DeskRuleError, DeskStore } from '../../src/desksync/store';
import { uuidv7 } from '../../src/desksync/ids';
import vectors from '../../../supabase/functions/_shared/desk/vectors.json';
import { customer, id, product, saleOps, STAFF, verifyChain } from './fixtures';
import { nodeSqliteDb, slowDb } from './nodeDb';

const setup = () => {
  const db = nodeSqliteDb();
  let ticks = 1_765_300_000_000;
  const store = new DeskStore(db, () => (ticks += 1), uuidv7);
  return { db, store };
};
const count = async (db: ReturnType<typeof nodeSqliteDb>, table: string) =>
  (await db.query<{ n: number }>(`SELECT count(*) AS n FROM "${table}"`))[0]?.n;

describe('DeskStore.write', () => {
  it('writes rows, outbox and the chain tip in one go', async () => {
    const { db, store } = setup();
    const { tx_id, seqs } = await store.write([customer(1)]);
    expect(seqs).toEqual([1]);
    expect(await count(db, 'customers')).toBe(1);
    const row = (await db.query<{ tx_id: string; created_at: number }>('SELECT tx_id, created_at FROM customers'))[0];
    expect(row?.tx_id).toBe(tx_id);
    expect(row?.created_at).toBeGreaterThan(0);
    expect(await verifyChain(db)).toBe(1);
    expect(await store.tip()).toMatchObject({ seq: 1 });
    expect((await store.tip()).hash).not.toBe(GENESIS);
  });

  it('keeps one valid chain across txs, including a sale of four ops', async () => {
    const { db, store } = setup();
    await store.write([customer(1), product(2)]);
    const second = await store.write(saleOps(10, id(1), id(2)));
    expect(second.seqs).toEqual([3, 4, 5, 6]);
    await store.write([customer(3)]);
    expect(await verifyChain(db)).toBe(7);
    expect((await store.tip()).seq).toBe(7);
    expect(await count(db, 'payments')).toBe(1);
  });

  it('updates a mutable table by id and refuses an update of a missing row', async () => {
    const { db, store } = setup();
    await store.write([customer(1)]);
    await store.write([customer(1, { name: 'Renamed', updated_at: 5 })].map((op) => ({ ...op, action: 'update' as const })));
    expect((await db.query<{ name: string }>('SELECT name FROM customers'))[0]?.name).toBe('Renamed');
    expect(await verifyChain(db)).toBe(2);
    const missing = { ...customer(9), action: 'update' as const };
    await expect(store.write([missing])).rejects.toMatchObject({ code: 'unknown_row' });
    expect(await verifyChain(db)).toBe(2);
  });

  it('writes nothing for an invalid tx', async () => {
    const { db, store } = setup();
    const cases: [string, ReturnType<typeof customer>[]][] = [
      ['bad_type', [customer(1, { name: '' })]],
      ['bad_shape', [customer(1, { surprise: 1 })]],
      ['text_too_long', [customer(1, { name: 'x'.repeat(81) })]],
    ];
    for (const [code, ops] of cases) {
      await expect(store.write(ops)).rejects.toBeInstanceOf(DeskRuleError);
      await expect(store.write(ops)).rejects.toMatchObject({ code });
    }
    await expect(store.write([{ table: 'payments', action: 'update', row: {} }])).rejects.toMatchObject({ code: 'action_not_allowed' });
    // A sale without its stock move breaks a tx rule.
    const broken = saleOps(10, id(1), id(2)).filter((op) => op.table !== 'stock_moves');
    await expect(store.write(broken)).rejects.toMatchObject({ code: 'rule_failed:sale_stock' });
    expect(await count(db, 'customers')).toBe(0);
    expect(await count(db, 'outbox')).toBe(0);
    expect(await store.getMeta('chain_seq')).toBeNull();
  });

  it('rolls everything back when the database refuses (duplicate barcode)', async () => {
    const { db, store } = setup();
    await store.write([customer(1)]);
    await expect(store.write([customer(2, { barcode: 'A00000001' })])).rejects.toThrow();
    expect(await count(db, 'customers')).toBe(1);
    expect(await verifyChain(db)).toBe(1);
    expect((await store.tip()).seq).toBe(1);
  });

  it('serializes concurrent writes into one chain', async () => {
    const db = slowDb(nodeSqliteDb());
    const store = new DeskStore(db);
    await Promise.all([1, 2, 3, 4, 5, 6].map((n) => store.write([customer(n)])));
    expect(await verifyChain(db)).toBe(6);
    expect(await count(db, 'customers')).toBe(6);
  });

  it('stores hostile text verbatim and never builds SQL from it', async () => {
    const { db, store } = setup();
    const evil = `x'); DROP TABLE customers; --`;
    await store.write([customer(1, { name: evil, notes: '"; select 1 --' })]);
    expect((await db.query<{ name: string }>('SELECT name FROM customers'))[0]?.name).toBe(evil);
    await expect(store.write([customer(2, { 'name" = 1; --': 'x' })])).rejects.toMatchObject({ code: 'bad_shape' });
    await expect(store.write([{ table: 'customers"; DROP TABLE x; --', action: 'insert', row: {} }])).rejects.toMatchObject({ code: 'bad_shape' });
    expect(await count(db, 'customers')).toBe(1);
  });
});

describe('the chain equals the server\'s check', () => {
  it('recomputes from GENESIS with the shared hash module, and rejects any edit', async () => {
    const { db, store } = setup();
    await store.write([customer(1)]);
    await store.write([customer(2)]);
    expect(await verifyChain(db)).toBe(2);
    db.raw.prepare('UPDATE outbox SET "row" = replace("row", \'Customer 2\', \'Customer 3\') WHERE seq = 2').run();
    await expect(verifyChain(db)).rejects.toThrow(/bad hash at 2/);
  });

  it('uses the same bytes as the shared test vectors', async () => {
    for (const vector of vectors.vectors) {
      for (const [index, want] of vector.ops.entries()) {
        const op = vector.tx.ops[index];
        if (op === undefined) throw new Error('vector');
        const hash = await opHash(want.prev_hash, { tx_id: vector.tx.tx_id, seq: want.seq, table: op.table, action: op.action, row: op.row });
        expect(hash).toBe(want.hash);
      }
    }
  });
});

describe('pending, results and pulled rows', () => {
  it('lists unsent ops as whole txs and marks answers', async () => {
    const { db, store } = setup();
    const a = await store.write([customer(1), product(2)]);
    const b = await store.write([customer(3)]);
    const txs = await store.pendingTxs(2);
    expect(txs.map((t) => [t.tx_id, t.ops.length])).toEqual([[a.tx_id, 2]]);
    expect((await store.pendingTxs(1)).map((t) => t.ops.length)).toEqual([2]); // the cut inside a tx is completed
    expect(await store.pendingCount()).toBe(3);
    await store.markResults([{ tx_id: a.tx_id, status: 'applied' }, { tx_id: b.tx_id, status: 'rejected', code: 'bad_type' }]);
    expect(await store.pendingCount()).toBe(0);
    const rows = await db.query<{ status: string; code: string | null; sent_at: number }>('SELECT status, code, sent_at FROM outbox ORDER BY seq');
    expect(rows.map((r) => [r.status, r.code])).toEqual([['applied', null], ['applied', null], ['rejected', 'bad_type']]);
    expect(rows.every((r) => r.sent_at > 0)).toBe(true);
    // A blocked tx can be released later; an applied one cannot change.
    await store.markResults([{ tx_id: a.tx_id, status: 'conflict' }]);
    expect((await db.query<{ status: string }>('SELECT status FROM outbox WHERE seq = 1'))[0]?.status).toBe('applied');
  });

  it('applyPulled upserts known tables and columns only, with no outbox', async () => {
    const { db, store } = setup();
    const pulled = { ...customer(7).row, created_at: 1, tx_id: id(99) };
    const written = await store.applyPulled([
      { table: 'customers', row: { ...pulled, gym_id: 'g', desk_id: 'd', server_seq: 4, received_at: 'x', nope: 1 } },
      { table: 'unknown_table', row: { id: 'z' } },
      { table: 'customers"; DROP TABLE customers; --', row: { id: 'z' } },
      { table: 'customers', row: { name: 'no id' } },
    ]);
    expect(written).toBe(1);
    expect(await count(db, 'customers')).toBe(1);
    expect(await count(db, 'outbox')).toBe(0);
    expect(await store.getMeta('chain_seq')).toBeNull();
    // Upsert by id: a second pull of the same id updates it.
    await store.applyPulled([{ table: 'customers', row: { ...pulled, name: 'Changed' } }]);
    expect((await db.query<{ name: string }>('SELECT name FROM customers'))[0]?.name).toBe('Changed');
    expect(await count(db, 'customers')).toBe(1);
  });

  it('turns pulled jsonb values into TEXT', async () => {
    const { db, store } = setup();
    await store.applyPulled([
      { table: 'desk_staff', row: { id: id(1), created_at: 1, staff_id: STAFF, tx_id: id(2), name: 'Owner', role: 'owner', permissions: ['sell'], active: 1, updated_at: 1 } },
    ]);
    expect((await db.query<{ permissions: string }>('SELECT permissions FROM desk_staff'))[0]?.permissions).toBe('["sell"]');
  });

  it('keeps meta values', async () => {
    const { store } = setup();
    expect(await store.getMeta('k')).toBeNull();
    await store.setMeta('k', 'v');
    await store.setMeta('k', 'w');
    expect(await store.getMeta('k')).toBe('w');
  });
});

describe('DeskStore.renumberUnsent', () => {
  async function withSentAndUnsent() {
    const { db, store } = setup();
    const sent = [(await store.write([customer(1)])).tx_id, (await store.write([product(4)])).tx_id];
    const unsent = [(await store.write([customer(3)])).tx_id, (await store.write(saleOps(10, id(1), id(4)))).tx_id];
    await store.markResults(sent.map((tx_id) => ({ tx_id, status: 'applied' })));
    return { db, store, sent, unsent };
  }

  it('drops sent ops and renumbers the unsent ones from 1 on a chain that verifies', async () => {
    const { db, store, unsent } = await withSentAndUnsent();
    expect(await count(db, 'outbox')).toBe(2 + 1 + 4);
    const before = await db.query<{ tx_id: string; row: string; created_at: number }>('SELECT tx_id, "row", created_at FROM outbox WHERE sent_at IS NULL ORDER BY seq');
    expect(await store.renumberUnsent()).toEqual({ kept: 5 });
    const after = await db.query<{ seq: number; tx_id: string; table: string; row: string; created_at: number }>('SELECT seq, tx_id, "table", "row", created_at FROM outbox ORDER BY seq');
    expect(after.map((r) => r.seq)).toEqual([1, 2, 3, 4, 5]);
    // Same tx ids, rows and times, in the same order.
    expect(after.map(({ tx_id, row, created_at }) => ({ tx_id, row, created_at }))).toEqual(before);
    expect(new Set(after.map((r) => r.tx_id))).toEqual(new Set(unsent));
    expect(await verifyChain(db)).toBe(5);
    const tip = await store.tip();
    expect(tip.seq).toBe(5);
    expect(tip.hash).not.toBe(GENESIS);
    expect(await store.getMeta('restore_step')).toBe('pull');
    // Nothing is marked sent any more: all five are pending.
    expect(await store.pendingCount()).toBe(5);
    // The business rows are untouched.
    expect(await count(db, 'customers')).toBe(2);
  });

  it('is idempotent', async () => {
    const { db, store } = await withSentAndUnsent();
    await store.renumberUnsent();
    const once = await db.query('SELECT * FROM outbox ORDER BY seq');
    const tipOnce = await store.tip();
    await store.renumberUnsent();
    expect(await db.query('SELECT * FROM outbox ORDER BY seq')).toEqual(once);
    expect(await store.tip()).toEqual(tipOnce);
  });

  it('with nothing unsent leaves an empty outbox and the genesis tip', async () => {
    const { db, store } = setup();
    const { tx_id } = await store.write([customer(1)]);
    await store.markResults([{ tx_id, status: 'applied' }]);
    expect(await store.renumberUnsent()).toEqual({ kept: 0 });
    expect(await count(db, 'outbox')).toBe(0);
    expect(await store.tip()).toEqual({ seq: 0, hash: GENESIS });
    // New writes continue the new chain from seq 1.
    const next = await store.write([customer(2)]);
    expect(next.seqs).toEqual([1]);
    expect(await verifyChain(db)).toBe(1);
  });

  it('a later write continues after the renumbered chain', async () => {
    const { db, store } = await withSentAndUnsent();
    await store.renumberUnsent();
    const next = await store.write([customer(4)]);
    expect(next.seqs).toEqual([6]);
    expect(await verifyChain(db)).toBe(6);
  });
});

describe('DeskStore.onWrite', () => {
  it('calls listeners after the commit, not for failures, meta or pulls; a throwing listener is harmless', async () => {
    const { db, store } = setup();
    const seen: number[] = [];
    store.onWrite(() => {
      throw new Error('listener');
    });
    const off = store.onWrite(() => {
      void db.query<{ n: number }>('SELECT count(*) AS n FROM customers').then((r) => seen.push(r[0]?.n ?? -1));
    });
    await store.write([customer(1)]);
    await Promise.resolve();
    await new Promise((r) => setTimeout(r, 0));
    expect(seen).toEqual([1]); // the row was committed when the listener ran
    await expect(store.write([{ table: 'customers', action: 'update', row: { id: id(99) } }])).rejects.toBeInstanceOf(DeskRuleError);
    await store.setMeta('k', 'v');
    await store.applyPulled([]);
    await new Promise((r) => setTimeout(r, 0));
    expect(seen).toEqual([1]);
    off();
    await store.write([customer(2)]);
    await new Promise((r) => setTimeout(r, 0));
    expect(seen).toEqual([1]);
  });
});
