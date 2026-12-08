import { assertEquals } from "@std/assert";
import {
  clientIp,
  normalizeCode,
  normalizeEmail,
  parseReviewBody,
  readJsonBody,
} from "./validate.ts";

Deno.test("normalizeEmail trims, lower-cases and caps at 254", () => {
  assertEquals(normalizeEmail("  A@B.Test "), "a@b.test");
  assertEquals(normalizeEmail("a".repeat(254)), "a".repeat(254));
  assertEquals(normalizeEmail("a".repeat(255)), null);
  for (const bad of [undefined, null, 1, {}, [], true]) {
    assertEquals(normalizeEmail(bad), null);
  }
});

Deno.test("normalizeCode removes spaces and dashes, upper-cases, caps at 64", () => {
  assertEquals(normalizeCode(" qxz7-rt2k 9mnp "), "QXZ7RT2K9MNP");
  assertEquals(normalizeCode("A".repeat(64)), "A".repeat(64));
  assertEquals(normalizeCode("A".repeat(65)), null);
  assertEquals(normalizeCode(""), null);
  assertEquals(normalizeCode(" - - "), null);
  for (const bad of [undefined, null, 1, {}, ["A"], true]) {
    assertEquals(normalizeCode(bad), null);
  }
});

Deno.test("parseReviewBody accepts exactly the two shapes", () => {
  assertEquals(parseReviewBody({ action: "start", email: "A@b.test" }), {
    ok: true,
    value: { action: "start", email: "a@b.test" },
  });
  assertEquals(
    parseReviewBody({ action: "verify", email: "a@b.test", code: "ab-cd" }),
    { ok: true, value: { action: "verify", email: "a@b.test", code: "ABCD" } },
  );
  for (
    const bad of [
      null,
      [],
      "x",
      {},
      { action: "start" },
      { action: "start", email: "a@b.test", code: "x" },
      { action: "verify", email: "a@b.test" },
      { action: "verify", email: "a@b.test", code: "x", extra: 1 },
      { action: "nope", email: "a@b.test" },
    ]
  ) {
    assertEquals(parseReviewBody(bad), { ok: false });
  }
});

Deno.test("readJsonBody refuses oversized and malformed bodies", async () => {
  const make = (body: string) =>
    new Request("https://example.test/", { method: "POST", body });
  assertEquals((await readJsonBody(make('{"a":1}'))).ok, true);
  assertEquals(await readJsonBody(make("x".repeat(2000))), {
    ok: false,
    reason: "too_large",
  });
  assertEquals(await readJsonBody(make("{nope")), {
    ok: false,
    reason: "invalid_json",
  });
});

Deno.test("clientIp prefers the edge's header and the last forwarded hop", () => {
  assertEquals(
    clientIp(new Headers({ "cf-connecting-ip": " 1.2.3.4 " })),
    "1.2.3.4",
  );
  assertEquals(
    clientIp(new Headers({ "x-forwarded-for": "9.9.9.9, 5.6.7.8" })),
    "5.6.7.8",
  );
  assertEquals(clientIp(new Headers()), "unknown");
});
