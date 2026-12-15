// An in-memory stand-in for the Rust backup commands (`src-tauri/src/backup.rs`):
// the same meta rules, on a node:sqlite desk database. "Sealed" bytes are plain
// JSON here; the real format and crypto are tested in Rust.
import type { BackupCommands, LocalCopy, LocalMade, RestoreInfo, SnapshotMade } from '../../src/desksync/backup';
import type { nodeSqliteDb } from './nodeDb';

type Db = ReturnType<typeof nodeSqliteDb>;
type Tables = Record<string, Record<string, unknown>[]>;

const IDENTITY = ['desk_id', 'gym_id', 'gym_name', 'paired_at', 'device_name'];

export interface FakeBackup extends BackupCommands {
  copies: Map<string, Uint8Array>;
  restoredSnapshots: number;
  failNextRestoreWith: string | null;
}

export function fakeBackup(db: Db, clock: () => number = Date.now, keyId = 'k1'): FakeBackup {
  const held = new Map<string, Uint8Array>();
  const encode = (value: unknown) => new TextEncoder().encode(JSON.stringify(value));
  const decode = (bytes: Uint8Array) => JSON.parse(new TextDecoder().decode(bytes)) as { tables: Tables };

  const tableNames = (): string[] =>
    db.raw.prepare("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' AND name != '_migrations' ORDER BY name").all().map((r) => String(r.name));

  function dump(): Tables {
    const out: Tables = {};
    for (const name of tableNames()) out[name] = db.raw.prepare(`SELECT * FROM "${name}"`).all();
    return out;
  }

  const metaOf = (tables: Tables): Map<string, string> => new Map((tables.desk_meta ?? []).map((r) => [r.key as string, r.value as string]));

  function sealedCopy(): { bytes: Uint8Array; seq: number; pulled: number; at: number } {
    const tables = dump();
    const meta = metaOf(tables);
    const seq = Number(meta.get('chain_seq') ?? '0');
    const pulled = Number(meta.get('pulled_through') ?? '0');
    const at = clock();
    meta.set('snapshot_seq', String(seq));
    meta.set('snapshot_pulled_through', String(pulled));
    meta.set('snapshot_at', String(at));
    meta.delete('local_restore');
    meta.delete('restore_step');
    tables.desk_meta = [...meta].map(([key, value]) => ({ key, value }));
    return { bytes: encode({ key_id: keyId, tables }), seq, pulled, at };
  }

  function install(bytes: Uint8Array, mode: 'snapshot' | 'local'): RestoreInfo {
    const { tables } = decode(bytes);
    const meta = metaOf(tables);
    const keep = new Map(
      (db.raw.prepare('SELECT key, value FROM desk_meta').all() as { key: string; value: string }[]).filter((r) => IDENTITY.includes(r.key)).map((r) => [r.key, r.value]),
    );
    const pulled = meta.get('snapshot_pulled_through') ?? '0';
    meta.set('pulled_through', pulled);
    meta.set('pull_include_own', '1');
    if (mode === 'snapshot') {
      for (const [key, value] of keep) meta.set(key, value);
      for (const key of ['chain_seq', 'chain_hash', 'local_restore']) meta.delete(key);
      meta.set('restore_step', 'renumber');
    } else {
      meta.set('local_restore', JSON.stringify({ at: clock(), copy_seq: Number(meta.get('snapshot_seq') ?? '0') }));
    }
    tables.desk_meta = [...meta].map(([key, value]) => ({ key, value }));
    db.raw.exec('PRAGMA foreign_keys = OFF');
    db.raw.exec('BEGIN');
    for (const name of tableNames()) db.raw.exec(`DELETE FROM "${name}"`);
    for (const [name, rows] of Object.entries(tables)) {
      for (const row of rows) {
        const cols = Object.keys(row);
        db.raw.prepare(`INSERT INTO "${name}" (${cols.map((c) => `"${c}"`).join(', ')}) VALUES (${cols.map(() => '?').join(', ')})`).run(...(Object.values(row) as (string | number | null)[]));
      }
    }
    db.raw.exec('COMMIT');
    db.raw.exec('PRAGMA foreign_keys = ON');
    return { snapshot_seq: Number(meta.get('snapshot_seq') ?? '0'), snapshot_pulled_through: Number(pulled), snapshot_at: Number(meta.get('snapshot_at') ?? '0') };
  }

  const fake: FakeBackup = {
    copies: new Map(),
    restoredSnapshots: 0,
    failNextRestoreWith: null,
    snapshotMake(): Promise<SnapshotMade> {
      const copy = sealedCopy();
      const token = `t${held.size + 1}`;
      held.set(token, copy.bytes);
      return Promise.resolve({ key_id: keyId, snapshot_seq: copy.seq, snapshot_pulled_through: copy.pulled, at: copy.at, bytes: copy.bytes.length, token });
    },
    take(token) {
      const bytes = held.get(token);
      held.delete(token);
      return bytes === undefined ? Promise.reject(new Error('not_found')) : Promise.resolve(bytes);
    },
    restoreSnapshot(bytes) {
      if (fake.failNextRestoreWith !== null) {
        const code = fake.failNextRestoreWith;
        fake.failNextRestoreWith = null;
        // Tauri rejects with the Rust error code, a plain string.
        // eslint-disable-next-line @typescript-eslint/prefer-promise-reject-errors
        return Promise.reject(code);
      }
      fake.restoredSnapshots += 1;
      return Promise.resolve(install(bytes, 'snapshot'));
    },
    localMake(): Promise<LocalMade> {
      const copy = sealedCopy();
      const name = `${String(copy.at).padStart(13, '0')}.azmbak`;
      fake.copies.set(name, copy.bytes);
      return Promise.resolve({ key_id: keyId, snapshot_seq: copy.seq, snapshot_pulled_through: copy.pulled, at: copy.at, bytes: copy.bytes.length, name, extra_failed: false });
    },
    localList(kind): Promise<LocalCopy[]> {
      if (kind === 'pre_update') return Promise.resolve([]);
      return Promise.resolve([...fake.copies].map(([name, bytes]) => ({ name, at: Number(name.slice(0, 13)), bytes: bytes.length })).sort((a, b) => b.at - a.at));
    },
    localRestore(name) {
      const bytes = fake.copies.get(name);
      // eslint-disable-next-line @typescript-eslint/prefer-promise-reject-errors
      return bytes === undefined ? Promise.reject('not_found') : Promise.resolve(install(bytes, 'local'));
    },
  };
  return fake;
}
