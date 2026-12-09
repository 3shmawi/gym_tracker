// Hashes of the Azm Desk op chain and of a tx's payload
// (docs/designs/gym_desk.md §6.5). Web Crypto only: the same module runs in
// the desk (Tauri webview) and in the Edge Function.
import { jcs } from "./jcs.ts";

/** The `prev_hash` of every desk's seq 1. */
export const GENESIS = "0".repeat(64);

export type OpBody = {
  tx_id: string;
  seq: number;
  table: string;
  action: string;
  row: unknown;
};

export type PayloadBody = {
  tx_id: string;
  ops: { table: string; action: string; row: unknown }[];
};

const HEX64 = /^[0-9a-f]{64}$/;

function toHex(bytes: ArrayBuffer): string {
  return Array.from(
    new Uint8Array(bytes),
    (b) => b.toString(16).padStart(2, "0"),
  )
    .join("");
}

function fromHex(hex: string): Uint8Array {
  const out = new Uint8Array(hex.length / 2);
  for (let i = 0; i < out.length; i++) {
    out[i] = parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  }
  return out;
}

async function sha256(bytes: Uint8Array): Promise<string> {
  return toHex(await crypto.subtle.digest("SHA-256", bytes as BufferSource));
}

/** Hex SHA-256 of the UTF-8 bytes of [text]. */
export function sha256Hex(text: string): Promise<string> {
  return sha256(new TextEncoder().encode(text));
}

/** `op_hash = SHA-256(prev_hash_bytes || JCS({tx_id, seq, table, action, row}))`, hex. */
export function opHash(prevHash: string, op: OpBody): Promise<string> {
  if (!HEX64.test(prevHash)) {
    return Promise.reject(new Error("prev_hash must be 64 hex chars"));
  }
  const prev = fromHex(prevHash);
  const body = new TextEncoder().encode(jcs({
    tx_id: op.tx_id,
    seq: op.seq,
    table: op.table,
    action: op.action,
    row: op.row,
  }));
  const bytes = new Uint8Array(prev.length + body.length);
  bytes.set(prev, 0);
  bytes.set(body, prev.length);
  return sha256(bytes);
}

/** `payload_hash = SHA-256(JCS({tx_id, ops: [{table, action, row}]}))`, hex.
 * No seq: the same tx sent by two desks has the same payload hash. */
export function payloadHash(tx: PayloadBody): Promise<string> {
  return sha256Hex(jcs({
    tx_id: tx.tx_id,
    ops: tx.ops.map((op) => ({
      table: op.table,
      action: op.action,
      row: op.row,
    })),
  }));
}
