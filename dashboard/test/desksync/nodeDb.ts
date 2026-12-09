import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import type { DatabaseSync as Database } from 'node:sqlite';
import type { DeskDb, Param, Stmt } from '../../src/desksync/db';

// Vite's client environment cannot bundle node:sqlite; the runtime loads it.
const { DatabaseSync } = process.getBuiltinModule('node:sqlite');

// vitest runs from dashboard/.
const MIGRATIONS = join(process.cwd(), 'src-tauri', 'migrations');

/** An in-memory SQLite with the same migration files as the Rust side, in order. */
export function nodeSqliteDb(): DeskDb & { raw: Database } {
  const raw = new DatabaseSync(':memory:');
  raw.exec('PRAGMA foreign_keys = ON');
  for (const file of readdirSync(MIGRATIONS).filter((f) => f.endsWith('.sql')).sort()) {
    raw.exec(readFileSync(join(MIGRATIONS, file), 'utf8'));
  }
  return {
    raw,
    query<T>(sql: string, params: Param[] = []): Promise<T[]> {
      if (!/^\s*(select|with)\b/i.test(sql)) return Promise.reject(new Error('read_only'));
      return Promise.resolve(raw.prepare(sql).all(...params) as T[]);
    },
    tx(stmts: Stmt[]): Promise<number[]> {
      try {
        raw.exec('BEGIN');
        const affected = stmts.map((s) => Number(raw.prepare(s.sql).run(...s.params).changes));
        raw.exec('COMMIT');
        return Promise.resolve(affected);
      } catch (error: unknown) {
        if (raw.isTransaction) raw.exec('ROLLBACK');
        return Promise.reject(error instanceof Error ? error : new Error('db_error'));
      }
    },
  };
}

/** Wraps a db so every call yields to the event loop (to prove writes are serialized). */
export function slowDb<T extends ReturnType<typeof nodeSqliteDb>>(db: T): T {
  const tick = () => new Promise<void>((resolve) => setTimeout(resolve, 1));
  return {
    ...db,
    query: async (sql: string, params?: Param[]) => {
      await tick();
      return db.query(sql, params);
    },
    tx: async (stmts: Stmt[]) => {
      await tick();
      return db.tx(stmts);
    },
  };
}
