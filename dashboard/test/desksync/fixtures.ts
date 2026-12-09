import { GENESIS, opHash } from '@desk-shared/hash';
import type { DeskDb } from '../../src/desksync/db';
import type { Row, WriteOp } from '../../src/desksync/store';

export const STAFF = '0194a1b2-0000-7000-8000-0000000000a1';
export const id = (n: number): string => `0194a1b2-0000-7000-8000-${n.toString(16).padStart(12, '0')}`;

export function customer(n: number, extra: Row = {}): WriteOp {
  return {
    table: 'customers',
    action: 'insert',
    row: {
      id: id(n),
      staff_id: STAFF,
      name: `Customer ${n}`,
      phone: null,
      barcode: `A${String(n).padStart(8, '0')}`,
      source: 'desk',
      updated_at: 1_765_300_000_000,
      ...extra,
    },
  };
}

/** The sale tx of §6.3: sale, line, stock move, payment (customer + product must exist). */
export function saleOps(n: number, customerId: string, productId: string): WriteOp[] {
  const base = { staff_id: STAFF };
  return [
    { table: 'sales', action: 'insert', row: { ...base, id: id(n), customer_id: customerId, kind: 'sale', void_of: null, on_credit: 0, cash_session_id: null, business_date: '2026-12-09' } },
    { table: 'sale_lines', action: 'insert', row: { ...base, id: id(n + 1), sale_id: id(n), product_id: productId, qty: 2, unit_price: 5000, discount: 0, agreed_price: 10000 } },
    { table: 'stock_moves', action: 'insert', row: { ...base, id: id(n + 2), product_id: productId, qty: -2, kind: 'sale', unit_cost: null, sale_id: id(n) } },
    { table: 'payments', action: 'insert', row: { ...base, id: id(n + 3), customer_id: customerId, kind: 'payment', amount: 10000, method: 'cash', subscription_id: null, sale_id: id(n), refund_of: null, cash_session_id: null, business_date: '2026-12-09', source: 'desk' } },
  ];
}

export function product(n: number): WriteOp {
  return { table: 'products', action: 'insert', row: { id: id(n), staff_id: STAFF, name: 'Water', barcode: null, price: 5000, cost: null, low_stock_level: null, active: 1, updated_at: 1 } };
}

interface OutboxRow {
  seq: number;
  tx_id: string;
  tbl: string;
  action: string;
  body: string;
  prev_hash: string;
  hash: string;
}

/** What the server checks: every hash recomputed from GENESIS, links and seqs contiguous. */
export async function verifyChain(db: DeskDb): Promise<number> {
  const rows = await db.query<OutboxRow>('SELECT seq, tx_id, "table" AS tbl, action, "row" AS body, prev_hash, hash FROM outbox ORDER BY seq');
  let prev = GENESIS;
  let expectedSeq = 1;
  for (const r of rows) {
    if (r.seq !== expectedSeq || r.prev_hash !== prev) throw new Error(`broken link at ${r.seq}`);
    const hash = await opHash(prev, { tx_id: r.tx_id, seq: r.seq, table: r.tbl, action: r.action, row: JSON.parse(r.body) });
    if (hash !== r.hash) throw new Error(`bad hash at ${r.seq}`);
    prev = hash;
    expectedSeq += 1;
  }
  return rows.length;
}
