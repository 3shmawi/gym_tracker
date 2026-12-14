// Reads an Access file (.accdb / .mdb) into plain tables. Runs inside the
// worker (worker.ts) and directly in tests. Nothing here touches the network or
// the disk: the bytes come from the file the owner picked, and stay on this PC.
import MDBReader from 'mdb-reader';
import { MAX_FILE_BYTES, type Cell, type ReadErrorCode, type SourceRow, type SourceTable } from './source';
import { tidy } from './values';

export type ReadResult = { ok: true; tables: SourceTable[] } | { ok: false; code: ReadErrorCode };

const CELL_MAX = 500;
const NAME_MAX = 100;

const ascii = (bytes: Uint8Array, from: number, to: number): string => String.fromCharCode(...bytes.subarray(from, to));

/** The Jet / ACE signature: 00 01 00 00, then "Standard Jet DB" or "Standard ACE DB" (or "MSISAM Database"). */
export function isAccessFile(bytes: Uint8Array): boolean {
  if (bytes.length < 0x20 || bytes[0] !== 0 || bytes[1] !== 1 || bytes[2] !== 0 || bytes[3] !== 0) return false;
  const tag = ascii(bytes, 4, 19);
  return tag === 'Standard Jet DB' || tag === 'Standard ACE DB' || tag === 'MSISAM Database';
}

const HEADER_START = 0x18;
const HEADER_SIZE = 128;
const HEADER_KEY = [0xc7, 0xda, 0x39, 0x6b];
const KEY_AT = 0x3e;

/** RC4 over [data] (the same call encrypts and decrypts). */
function rc4(key: readonly number[], data: Uint8Array): Uint8Array {
  const s = Array.from({ length: 256 }, (_, i) => i);
  for (let i = 0, j = 0; i < 256; i += 1) {
    j = (j + (s[i] ?? 0) + (key[i % key.length] ?? 0)) & 0xff;
    [s[i], s[j]] = [s[j] ?? 0, s[i] ?? 0];
  }
  const out = new Uint8Array(data.length);
  for (let k = 0, i = 0, j = 0; k < data.length; k += 1) {
    i = (i + 1) & 0xff;
    j = (j + (s[i] ?? 0)) & 0xff;
    [s[i], s[j]] = [s[j] ?? 0, s[i] ?? 0];
    out[k] = (data[k] ?? 0) ^ (s[((s[i] ?? 0) + (s[j] ?? 0)) & 0xff] ?? 0);
  }
  return out;
}

/** An Access 2007+ file saved with a password: its header carries a non-zero encoding key. Needs the password, which we do not ask for. */
export function isEncrypted(bytes: Uint8Array): boolean {
  if (bytes.length < HEADER_START + HEADER_SIZE || (bytes[0x14] ?? 0) < 2) return false;
  const header = rc4(HEADER_KEY, bytes.subarray(HEADER_START, HEADER_START + HEADER_SIZE));
  const at = KEY_AT - HEADER_START;
  return header.subarray(at, at + 4).some((b) => b !== 0);
}

function toCell(value: unknown): Cell {
  if (value === null || value === undefined) return null;
  if (typeof value === 'string') return tidy(value, CELL_MAX);
  if (typeof value === 'number') return Number.isFinite(value) ? value : null;
  if (typeof value === 'boolean') return value;
  if (typeof value === 'bigint') return Number.isSafeInteger(Number(value)) ? Number(value) : value.toString();
  if (value instanceof Date) return Number.isNaN(value.getTime()) ? null : value.toISOString().slice(0, 10);
  // Binary data, attachments, anything else: not used by the importer.
  return null;
}

/** Cleaned names that stay unique (`name`, `name (2)`). */
function uniqueNames(raw: readonly string[], fallback: string): string[] {
  const seen = new Set<string>();
  return raw.map((name, i) => {
    const base = tidy(name, NAME_MAX) ?? `${fallback} ${i + 1}`;
    let candidate = base;
    for (let n = 2; seen.has(candidate); n += 1) candidate = `${base} (${n})`;
    seen.add(candidate);
    return candidate;
  });
}

function failureOf(error: unknown): ReadErrorCode {
  const text = error instanceof Error ? `${error.name} ${error.message}` : '';
  // mdb-reader without a password on an encrypted file fails inside the codec; with a wrong one it says so.
  return /password|substring/i.test(text) ? 'password' : 'corrupt';
}

/** The whole file as tables of plain values. Typed error codes, never a stack. */
export function readAccess(bytes: Uint8Array): ReadResult {
  if (bytes.length === 0) return { ok: false, code: 'empty' };
  if (bytes.length > MAX_FILE_BYTES) return { ok: false, code: 'too_big' };
  if (!isAccessFile(bytes)) return { ok: false, code: 'not_access' };
  if (isEncrypted(bytes)) return { ok: false, code: 'password' };
  try {
    const reader = new MDBReader(Buffer.from(bytes.buffer, bytes.byteOffset, bytes.byteLength));
    const names = reader.getTableNames();
    if (names.length === 0) return { ok: false, code: 'empty' };
    const tableNames = uniqueNames(names, 'Table');
    const tables = names.map((name, t): SourceTable => {
      const table = reader.getTable(name);
      const raw = table.getColumnNames();
      const columns = uniqueNames(raw, 'Column');
      const rows = table.getData().map((row): SourceRow => {
        const out: Record<string, Cell> = {};
        raw.forEach((column, c) => {
          out[columns[c] ?? column] = toCell(row[column]);
        });
        return out;
      });
      return { name: tableNames[t] ?? name, columns, rows };
    });
    return { ok: true, tables };
  } catch (error: unknown) {
    return { ok: false, code: failureOf(error) };
  }
}
