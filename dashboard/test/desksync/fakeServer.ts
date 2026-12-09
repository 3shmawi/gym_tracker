// A tiny in-memory Supabase stand-in for restore tests: it applies pushed ops
// to a mirror (inserts, partial updates), numbers every change with a
// server_seq, answers repeated tx ids with `duplicate`, and serves pulls
// (rows changed after a seq, optionally including the caller's own).
import type { PullRequest, PullResult, PushRequest, PushResult, StatusResult } from '../../src/desksync/api';

interface Mirrored {
  table: string;
  row: Record<string, unknown>;
  seq: number;
  desk: string;
}

export class FakeServer {
  seq = 0;
  readonly mirror = new Map<string, Mirrored>();
  readonly applied = new Set<string>();
  keys: { key_id: string; key: string }[] = [];
  pullRequests: PullRequest[] = [];

  push = (req: PushRequest): Promise<PushResult> => {
    const results = req.txs.map((tx) => {
      if (this.applied.has(tx.tx_id)) return { tx_id: tx.tx_id, status: 'duplicate' };
      this.applied.add(tx.tx_id);
      for (const op of tx.ops) {
        const row = op.row as Record<string, unknown>;
        const key = `${op.table}/${String(row.id)}`;
        const previous = this.mirror.get(key);
        this.seq += 1;
        this.mirror.set(key, { table: op.table, row: { ...previous?.row, ...row, server_seq: this.seq, gym_id: 'gym' }, seq: this.seq, desk: req.desk_id });
      }
      return { tx_id: tx.tx_id, status: 'applied' };
    });
    return Promise.resolve({ server_time: 1, chain_seq: 0, results });
  };

  pull = (req: PullRequest): Promise<PullResult> => {
    this.pullRequests.push(req);
    const all = [...this.mirror.values()].filter((m) => m.seq > req.after_server_seq).sort((a, b) => a.seq - b.seq);
    const visible = all.filter((m) => req.include_own || m.desk !== req.desk_id);
    const page = visible.slice(0, req.limit);
    const through = page.length < req.limit ? Math.max(req.after_server_seq, this.seq) : (page.at(-1)?.seq ?? req.after_server_seq);
    return Promise.resolve({ rows: page.map((m) => ({ table: m.table, row: m.row })), through });
  };

  status = (): Promise<StatusResult> =>
    Promise.resolve({ desk_state: 'active', license: 'trial', cloud_until: null, needs_full_upload: false, keys: this.keys, server_time: 1, unseen_alerts: 0 });
}
