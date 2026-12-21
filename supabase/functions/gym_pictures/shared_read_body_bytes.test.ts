// Tests of ../_shared/read_body_bytes.ts and read_json_body.ts (`_shared` has
// no test config of its own, so they run with this function's).
import { assertEquals } from "@std/assert";
import { readBodyBytes } from "../_shared/read_body_bytes.ts";
import { readJsonBody } from "../_shared/read_json_body.ts";

type StreamInit = RequestInit & { duplex: "half" };

function post(body: BodyInit | null, headers: Record<string, string> = {}) {
  return new Request("https://x.test/", { method: "POST", body, headers });
}

Deno.test("readBodyBytes: returns the bytes of a body within the limit", async () => {
  const r = await readBodyBytes(post(new Uint8Array([1, 2, 3])), 3);
  assertEquals(r, { ok: true, bytes: new Uint8Array([1, 2, 3]) });
  const empty = await readBodyBytes(post(new Uint8Array(0)), 3);
  assertEquals(empty.ok, true);
});

Deno.test("readBodyBytes: one byte over the limit is too_large", async () => {
  const r = await readBodyBytes(post(new Uint8Array(4)), 3);
  assertEquals(r, { ok: false, reason: "too_large" });
});

Deno.test("readBodyBytes: a declared length over the limit is refused without reading", async () => {
  const stream = new ReadableStream<Uint8Array>({
    pull(controller) {
      controller.enqueue(new Uint8Array(1));
    },
  });
  const req = new Request("https://x.test/", {
    method: "POST",
    headers: { "content-length": "100" },
    body: stream,
    duplex: "half",
  } as StreamInit);
  assertEquals(await readBodyBytes(req, 10), {
    ok: false,
    reason: "too_large",
  });
  assertEquals(req.bodyUsed, false); // never locked or read
});

Deno.test("readBodyBytes: a stream that lies about its size is cut and cancelled", async () => {
  let cancelled = false;
  let sent = 0;
  const stream = new ReadableStream<Uint8Array>({
    pull(controller) {
      sent++;
      controller.enqueue(new Uint8Array(4));
    },
    cancel() {
      cancelled = true;
    },
  });
  const req = new Request("https://x.test/", {
    method: "POST",
    body: stream,
    duplex: "half",
  } as StreamInit);
  assertEquals(await readBodyBytes(req, 10), {
    ok: false,
    reason: "too_large",
  });
  assertEquals(cancelled, true);
  assertEquals(sent < 10, true);
});

Deno.test("readBodyBytes: no body and a failing stream", async () => {
  assertEquals(await readBodyBytes(post(null), 10), {
    ok: false,
    reason: "no_body",
  });
  const stream = new ReadableStream<Uint8Array>({
    pull(controller) {
      controller.error(new Error("boom"));
    },
  });
  const req = new Request("https://x.test/", {
    method: "POST",
    body: stream,
    duplex: "half",
  } as StreamInit);
  assertEquals(await readBodyBytes(req, 10), {
    ok: false,
    reason: "read_failed",
  });
});

Deno.test("readJsonBody keeps its behaviour on top of readBodyBytes", async () => {
  assertEquals(await readJsonBody(post('{"a":1}')), {
    ok: true,
    value: { a: 1 },
  });
  assertEquals(await readJsonBody(post("{"), 1024), {
    ok: false,
    reason: "invalid_json",
  });
  assertEquals(await readJsonBody(post("x".repeat(2000))), {
    ok: false,
    reason: "too_large",
  });
  assertEquals(await readJsonBody(post("x".repeat(20), {}), 10), {
    ok: false,
    reason: "too_large",
  });
  assertEquals(await readJsonBody(post(null)), {
    ok: false,
    reason: "invalid_json",
  });
  assertEquals(await readJsonBody(post(new Uint8Array([0xff, 0xfe]))), {
    ok: false,
    reason: "invalid_json",
  });
});
