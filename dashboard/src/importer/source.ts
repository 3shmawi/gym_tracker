// The importer reads the old program through one small interface, so the plan
// and the writer never know which file format (or which test fake) is behind it.
// Values are plain: strings, numbers, booleans, null (the worker converts
// everything else, see read.ts). Nothing here is ever rendered as HTML.

/** The largest file the importer opens. */
export const MAX_FILE_BYTES = 200 * 1024 * 1024;

/** Why a file could not be read: shown to the owner as a plain sentence. */
export type ReadErrorCode = 'too_big' | 'empty' | 'password' | 'corrupt' | 'not_access';

export type Cell = string | number | boolean | null;
export type SourceRow = Readonly<Record<string, Cell>>;

export interface SourceTable {
  name: string;
  columns: string[];
  rows: SourceRow[];
}

export interface SourceDb {
  tables(): { name: string; rows: number }[];
  columns(table: string): string[];
  rows(table: string, limit?: number): SourceRow[];
}

/** A source over tables that are already in memory (the worker's answer, and the test fake). */
export function tableSource(tables: readonly SourceTable[]): SourceDb {
  const find = (name: string): SourceTable | undefined => tables.find((t) => t.name === name);
  return {
    tables: () => tables.map((t) => ({ name: t.name, rows: t.rows.length })),
    columns: (table) => [...(find(table)?.columns ?? [])],
    rows: (table, limit) => {
      const rows = find(table)?.rows ?? [];
      return limit === undefined ? [...rows] : rows.slice(0, Math.max(0, limit));
    },
  };
}

/** For tests: `{ Members: [{ name: 'Sam' }] }`. Columns are the union of the rows' keys, in first-seen order. */
export function fakeSource(tables: Readonly<Record<string, readonly Record<string, unknown>[]>>): SourceDb {
  return tableSource(
    Object.entries(tables).map(([name, rows]) => {
      const columns: string[] = [];
      for (const row of rows) for (const key of Object.keys(row)) if (!columns.includes(key)) columns.push(key);
      return { name, columns, rows: rows.map((row) => row as SourceRow) };
    }),
  );
}
