import { invoke } from '@tauri-apps/api/core';

export type Param = string | number | null;
export interface Stmt {
  sql: string;
  params: Param[];
}

/** The desk's database. In the app it is Rust (`src-tauri/src/db.rs`); tests use node:sqlite. */
export interface DeskDb {
  /** One read-only statement (SELECT / WITH). */
  query<T>(sql: string, params?: Param[]): Promise<T[]>;
  /** All statements in ONE transaction; any error rolls everything back. Rows affected per statement. */
  tx(stmts: Stmt[]): Promise<number[]>;
}

export function tauriDb(): DeskDb {
  return {
    query: <T>(sql: string, params: Param[] = []) => invoke<T[]>('db_query', { sql, params }),
    tx: (stmts) => invoke<number[]>('db_tx', { stmts }),
  };
}
