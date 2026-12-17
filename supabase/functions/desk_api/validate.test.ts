import { assert, assertEquals } from "@std/assert";
import {
  clientIp,
  MAX_PUSH_TXS,
  MAX_TX_OPS,
  normalizeCode,
  parseDeskKey,
  parseDoorCodeCheckBody,
  parseDoorRotateBody,
  parseEmptyBody,
  parseLinkCodeBody,
  parsePairBody,
  parsePhotoBody,
  parsePullBody,
  parsePushBody,
  parseSnapshotPutBody,
} from "./validate.ts";

const DESK = "0194a1b2-0000-7000-8000-0000000000d1";
const H = "a".repeat(64);
const op = (over: Record<string, unknown> = {}) => ({
  seq: 1,
  prev_hash: "0".repeat(64),
  hash: H,
  table: "customers",
  action: "insert",
  row: { id: "x" },
  ...over,
});
const tx = (over: Record<string, unknown> = {}) => ({
  tx_id: "t1",
  ops: [op()],
  ...over,
});
const push = (over: Record<string, unknown> = {}) => ({
  desk_id: DESK,
  client_time: 1765300000000,
  local_restore: null,
  txs: [tx()],
  ...over,
});

Deno.test("desk key: 43 base64url characters", () => {
  const key = "A".repeat(43);
  assertEquals(parseDeskKey(key), key);
  assertEquals(parseDeskKey("a-_" + "B".repeat(40)), "a-_" + "B".repeat(40));
  assertEquals(parseDeskKey(null), null);
  assertEquals(parseDeskKey(""), null);
  assertEquals(parseDeskKey("A".repeat(42)), null);
  assertEquals(parseDeskKey("A".repeat(44)), null);
  assertEquals(parseDeskKey("A".repeat(42) + "+"), null);
  assertEquals(parseDeskKey("A".repeat(42) + "="), null);
  assertEquals(parseDeskKey("'; drop table x;--" + "A".repeat(30)), null);
});

Deno.test("pairing code normalization", () => {
  assertEquals(normalizeCode("abcd-efgh"), "ABCDEFGH");
  assertEquals(normalizeCode(" abcd efgh "), "ABCDEFGH");
  assertEquals(normalizeCode("ABCDEFG"), null);
  assertEquals(normalizeCode("ABCDEFGHJ"), null);
  assertEquals(normalizeCode("--------"), null);
  assertEquals(normalizeCode(12345678), null);
  assertEquals(normalizeCode("x".repeat(100)), null);
  assertEquals(normalizeCode(null), null);
});

Deno.test("pair body", () => {
  const ok = parsePairBody({ code: "abcd-efgh", device_name: "  Front PC " });
  assert(ok.ok);
  assertEquals(ok.value, {
    code: "ABCDEFGH",
    deviceName: "Front PC",
    keyHash: null,
  });
  const hashed = parsePairBody({
    code: "ABCDEFGH",
    device_name: "PC",
    key_hash: "0f".repeat(32),
  });
  assert(hashed.ok);
  assertEquals(hashed.value.keyHash, "0f".repeat(32));
  for (
    const key_hash of [
      "0F".repeat(32),
      "0f".repeat(31),
      "g".repeat(64),
      5,
      null,
    ]
  ) {
    assert(
      !parsePairBody({ code: "ABCDEFGH", device_name: "PC", key_hash }).ok,
    );
  }
  assert(!parsePairBody({ code: "ABCDEFGH", device_name: "   " }).ok);
  assert(!parsePairBody({ code: "ABCDEFGH", device_name: "x".repeat(81) }).ok);
  assert(parsePairBody({ code: "ABCDEFGH", device_name: "x".repeat(80) }).ok);
  assert(parsePairBody({ code: "ABCDEFGH", device_name: "😀".repeat(80) }).ok);
  assert(!parsePairBody({ code: "ABCDEFGH" }).ok);
  assert(!parsePairBody({ device_name: "PC" }).ok);
  assert(!parsePairBody({ code: "ABCDEFGH", device_name: 5 }).ok);
  assert(!parsePairBody(null).ok);
  assert(!parsePairBody([]).ok);
  assert(!parsePairBody("x").ok);
});

Deno.test("push body: the happy path", () => {
  const parsed = parsePushBody(push());
  assert(parsed.ok);
  assertEquals(parsed.value.deskId, DESK);
  assertEquals(parsed.value.localRestore, null);
  assertEquals(parsed.value.txs[0].resend, false);
  assertEquals(parsed.value.txs[0].ops.length, 1);
  const restore = parsePushBody(
    push({ local_restore: { at: 5, copy_seq: 9 }, app_version: "1.0.0" }),
  );
  assert(restore.ok);
  assertEquals(restore.value.localRestore, { at: 5, copy_seq: 9 });
  assert(parsePushBody(push({ txs: [], local_restore: undefined })).ok);
  assert(parsePushBody(push({ txs: [tx({ resend: true })] })).ok);
});

Deno.test("push body: hostile input", () => {
  assert(!parsePushBody(null).ok);
  assert(!parsePushBody([]).ok);
  assert(!parsePushBody(push({ desk_id: "nope" })).ok);
  assert(!parsePushBody(push({ desk_id: undefined })).ok);
  assert(!parsePushBody(push({ client_time: "1" })).ok);
  assert(!parsePushBody(push({ client_time: -1 })).ok);
  assert(!parsePushBody(push({ client_time: 1.5 })).ok);
  assert(!parsePushBody(push({ app_version: 5 })).ok);
  assert(!parsePushBody(push({ app_version: "x".repeat(33) })).ok);
  assert(!parsePushBody(push({ local_restore: { at: 1 } })).ok);
  assert(!parsePushBody(push({ local_restore: "x" })).ok);
  assert(!parsePushBody(push({ txs: "x" })).ok);
  assert(!parsePushBody(push({ txs: [null] })).ok);
  assert(!parsePushBody(push({ txs: [tx({ tx_id: "" })] })).ok);
  assert(!parsePushBody(push({ txs: [tx({ tx_id: "x".repeat(65) })] })).ok);
  assert(!parsePushBody(push({ txs: [tx({ tx_id: 5 })] })).ok);
  assert(!parsePushBody(push({ txs: [tx({ resend: "yes" })] })).ok);
  assert(!parsePushBody(push({ txs: [tx({ ops: [] })] })).ok);
  assert(!parsePushBody(push({ txs: [tx({ ops: "x" })] })).ok);
  assert(!parsePushBody(push({ txs: [tx({ ops: [null] })] })).ok);
  for (
    const bad of [
      { seq: 0 },
      { seq: 1.5 },
      { seq: "1" },
      { seq: 2 ** 53 },
      { prev_hash: "x" },
      { prev_hash: "A".repeat(64) },
      { hash: "a".repeat(63) },
      { table: 5 },
      { table: "x".repeat(65) },
      { action: "x".repeat(17) },
      { action: null },
      { row: undefined },
    ]
  ) {
    assert(
      !parsePushBody(push({ txs: [tx({ ops: [op(bad)] })] })).ok,
      JSON.stringify(bad),
    );
  }
});

Deno.test("push body: size limits", () => {
  const txs = (n: number) => Array.from({ length: n }, () => tx());
  assert(parsePushBody(push({ txs: txs(MAX_PUSH_TXS) })).ok);
  assert(!parsePushBody(push({ txs: txs(MAX_PUSH_TXS + 1) })).ok);
  const ops = (n: number) => Array.from({ length: n }, () => op());
  assert(parsePushBody(push({ txs: [tx({ ops: ops(MAX_TX_OPS) })] })).ok);
  assert(!parsePushBody(push({ txs: [tx({ ops: ops(MAX_TX_OPS + 1) })] })).ok);
});

Deno.test("pull body", () => {
  const ok = parsePullBody({ after_server_seq: 0 });
  assert(ok.ok);
  assertEquals(ok.value, {
    deskId: null,
    after: 0,
    includeOwn: false,
    limit: 1000,
  });
  const full = parsePullBody({
    after_server_seq: 7,
    include_own: true,
    limit: 5,
    desk_id: DESK,
  });
  assert(full.ok);
  assertEquals(full.value, {
    deskId: DESK,
    after: 7,
    includeOwn: true,
    limit: 5,
  });
  assert(!parsePullBody({}).ok);
  assert(!parsePullBody({ after_server_seq: -1 }).ok);
  assert(!parsePullBody({ after_server_seq: 1.5 }).ok);
  assert(!parsePullBody({ after_server_seq: "1" }).ok);
  assert(!parsePullBody({ after_server_seq: 0, limit: 0 }).ok);
  assert(!parsePullBody({ after_server_seq: 0, limit: 1001 }).ok);
  assert(!parsePullBody({ after_server_seq: 0, limit: "5" }).ok);
  assert(!parsePullBody({ after_server_seq: 0, include_own: "yes" }).ok);
  assert(!parsePullBody({ after_server_seq: 0, desk_id: "nope" }).ok);
  assert(!parsePullBody(null).ok);
});

Deno.test("empty, snapshot and photo bodies", () => {
  assert(parseEmptyBody({}).ok);
  assert(parseEmptyBody({ desk_id: DESK }).ok);
  assert(!parseEmptyBody({ desk_id: "x" }).ok);
  assert(!parseEmptyBody([]).ok);
  assert(!parseEmptyBody(null).ok);

  assert(parseSnapshotPutBody({ bytes: 1 }).ok);
  assert(parseSnapshotPutBody({ bytes: 50 * 1024 * 1024 }).ok);
  assert(!parseSnapshotPutBody({ bytes: 50 * 1024 * 1024 + 1 }).ok);
  assert(!parseSnapshotPutBody({ bytes: 0 }).ok);
  assert(!parseSnapshotPutBody({ bytes: -5 }).ok);
  assert(!parseSnapshotPutBody({ bytes: "5" }).ok);
  assert(!parseSnapshotPutBody({}).ok);

  const photo = parsePhotoBody({ photo_id: DESK.toUpperCase() });
  assert(photo.ok);
  assertEquals(photo.value.photoId, DESK);
  assert(!parsePhotoBody({ photo_id: "../etc/passwd" }).ok);
  assert(!parsePhotoBody({ photo_id: `${DESK}/../x` }).ok);
  assert(!parsePhotoBody({}).ok);
});

Deno.test("link code body", () => {
  const ok = parseLinkCodeBody({ customer_id: DESK });
  assert(ok.ok);
  assertEquals(ok.value, { deskId: null, customerId: DESK });
  const withDesk = parseLinkCodeBody({ customer_id: DESK, desk_id: DESK });
  assert(withDesk.ok);
  assertEquals(withDesk.value.deskId, DESK);
  for (
    const bad of [
      null,
      [],
      "x",
      {},
      { customer_id: 1 },
      { customer_id: "x" },
      { customer_id: `${DESK}/../x` },
      { customer_id: `${DESK}\u200B` },
      { customer_id: DESK, desk_id: 1 },
    ]
  ) {
    assert(!parseLinkCodeBody(bad).ok, JSON.stringify(bad));
  }
});

Deno.test("door code check body", () => {
  const ok = parseDoorCodeCheckBody({ code: "ABCDEFGHJKMNPQRS" });
  assert(ok.ok);
  assertEquals(ok.value, { deskId: null, code: "ABCDEFGHJKMNPQRS" });
  const loose = parseDoorCodeCheckBody({
    code: "  abcdefghjkmnpqrs ",
    desk_id: DESK,
  });
  assert(loose.ok);
  assertEquals(loose.value, { deskId: DESK, code: "ABCDEFGHJKMNPQRS" });
  for (
    const bad of [
      null,
      [],
      "x",
      {},
      { code: "" },
      { code: 5 },
      { code: null },
      { code: ["ABCDEFGHJKMNPQRS"] },
      { code: "ABCDEFGHJKMNPQR" },
      { code: "ABCDEFGHJKMNPQRST" },
      { code: "ABCDEFGHJKMNPQR0" },
      { code: "ABCDEFGHJKMNPQRL" },
      { code: "azm-checkin:ABCDEFGHJKMNPQRS" },
      { code: "ABCDEFGHJKMNPQRS".repeat(10) },
      { code: "' or 1=1 --" },
      { code: "ABCDEFGHJKMNPQR\u202E" },
      { code: "ABCDEFGH\nJKMNPQRS" },
      { code: "ABCDEFGHJKMNPQRS", desk_id: 1 },
      { code: "ABCDEFGHJKMNPQRS", desk_id: "nope" },
    ]
  ) {
    assert(!parseDoorCodeCheckBody(bad).ok, JSON.stringify(bad));
  }
});

Deno.test("door rotate body", () => {
  const ok = parseDoorRotateBody({});
  assert(ok.ok);
  assertEquals(ok.value, { deskId: null });
  const withDesk = parseDoorRotateBody({ desk_id: DESK });
  assert(withDesk.ok);
  assertEquals(withDesk.value.deskId, DESK);
  for (const bad of [null, [], "x", 5, { desk_id: 1 }, { desk_id: "x" }]) {
    assert(!parseDoorRotateBody(bad).ok, JSON.stringify(bad));
  }
});

Deno.test("client ip", () => {
  assertEquals(
    clientIp(new Headers({ "cf-connecting-ip": " 1.2.3.4 " })),
    "1.2.3.4",
  );
  assertEquals(
    clientIp(new Headers({ "x-forwarded-for": "9.9.9.9, 5.6.7.8" })),
    "5.6.7.8",
  );
  assertEquals(clientIp(new Headers()), "unknown");
  assertEquals(
    clientIp(new Headers({ "cf-connecting-ip": "x".repeat(200) })).length,
    64,
  );
});
