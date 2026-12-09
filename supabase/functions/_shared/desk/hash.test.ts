import { assertEquals, assertNotEquals, assertRejects } from "@std/assert";
import { GENESIS, opHash, payloadHash, sha256Hex } from "./hash.ts";
import { jcs } from "./jcs.ts";
import vectors from "./vectors.json" with { type: "json" };

// The vectors were computed by Python (hashlib + json.dumps with sorted keys
// and compact separators), independent of this implementation. The desk's
// own tests must use the same file.

Deno.test("the genesis hash is 64 zeros", () => {
  assertEquals(GENESIS, "0".repeat(64));
  assertEquals(vectors.genesis, GENESIS);
});

Deno.test("sha256 of a known string", async () => {
  assertEquals(
    await sha256Hex("abc"),
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
  );
});

for (const vector of vectors.vectors) {
  Deno.test(`vector: ${vector.name}`, async () => {
    for (const op of vector.ops) {
      const source = vector.tx.ops[vector.ops.indexOf(op)];
      const body = {
        tx_id: vector.tx.tx_id,
        seq: op.seq,
        table: source.table,
        action: source.action,
        row: source.row,
      };
      assertEquals(jcs(body), op.jcs);
      assertEquals(await opHash(op.prev_hash, body), op.hash);
    }
    assertEquals(await payloadHash(vector.tx), vector.payload_hash);
  });
}

Deno.test("the chain links: each op's hash is the next op's prev_hash", () => {
  const ops = vectors.vectors[0].ops;
  assertEquals(ops[0].prev_hash, GENESIS);
  assertEquals(ops[1].prev_hash, ops[0].hash);
});

Deno.test("the payload hash has no seq and does not depend on key order", async () => {
  const a = await payloadHash({
    tx_id: "t",
    ops: [{ table: "customers", action: "insert", row: { a: 1, b: 2 } }],
  });
  const b = await payloadHash({
    tx_id: "t",
    ops: [{ table: "customers", action: "insert", row: { b: 2, a: 1 } }],
  });
  assertEquals(a, b);
  // extra fields on an op (seq, hashes) are ignored
  const c = await payloadHash({
    tx_id: "t",
    ops: [
      { table: "customers", action: "insert", row: { a: 1, b: 2 }, seq: 9 } as {
        table: string;
        action: string;
        row: unknown;
      },
    ],
  });
  assertEquals(a, c);
});

Deno.test("changing anything changes the hash", async () => {
  const body = {
    tx_id: "t",
    seq: 1,
    table: "customers",
    action: "insert",
    row: { id: "c", name: "x" },
  };
  const base = await opHash(GENESIS, body);
  assertNotEquals(await opHash(GENESIS, { ...body, seq: 2 }), base);
  assertNotEquals(
    await opHash(GENESIS, { ...body, row: { id: "c", name: "y" } }),
    base,
  );
  assertNotEquals(await opHash("1".repeat(64), body), base);
});

Deno.test("a bad prev_hash is refused", async () => {
  const body = { tx_id: "t", seq: 1, table: "c", action: "insert", row: {} };
  await assertRejects(() => opHash("zz", body));
  await assertRejects(() => opHash("A".repeat(64), body));
});
