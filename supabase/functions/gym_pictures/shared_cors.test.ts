// Tests of ../_shared/cors.ts (also covered through notify_members' tests).
import { assertEquals } from "@std/assert";
import { ALLOWED_ORIGINS, preflight, withCors } from "../_shared/cors.ts";

const DASH = "https://azmm-dash.pages.dev";

Deno.test("cors: only the owner web's origin is allowed", () => {
  assertEquals(ALLOWED_ORIGINS, [DASH]);
});

Deno.test("cors: preflight 204 for the dashboard with the supabase-js headers", () => {
  const res = preflight(DASH);
  assertEquals(res.status, 204);
  assertEquals(res.headers.get("access-control-allow-origin"), DASH);
  assertEquals(res.headers.get("vary"), "origin");
  assertEquals(
    res.headers.get("access-control-allow-methods"),
    "POST, OPTIONS",
  );
  const allowed = res.headers.get("access-control-allow-headers")!;
  for (
    const h of ["authorization", "apikey", "x-client-info", "content-type"]
  ) {
    assertEquals(allowed.includes(h), true, h);
  }
});

Deno.test("cors: preflight is 403 for any other origin or none", async () => {
  for (
    const origin of [
      null,
      "",
      "https://evil.example",
      DASH + ".evil.example",
      "http://azmm-dash.pages.dev",
    ]
  ) {
    const res = preflight(origin);
    assertEquals(res.status, 403);
    assertEquals(res.headers.get("access-control-allow-origin"), null);
    assertEquals(await res.json(), { ok: false, error: "forbidden_origin" });
  }
});

Deno.test("cors: withCors adds the headers for the dashboard only and keeps status and body", async () => {
  const base = () =>
    new Response('{"a":1}', {
      status: 409,
      headers: { "content-type": "application/json" },
    });
  const ok = withCors(base(), DASH);
  assertEquals(ok.status, 409);
  assertEquals(ok.headers.get("access-control-allow-origin"), DASH);
  assertEquals(ok.headers.get("content-type"), "application/json");
  assertEquals(await ok.json(), { a: 1 });
  for (const origin of [null, "https://evil.example"]) {
    const other = withCors(base(), origin);
    assertEquals(other.headers.get("access-control-allow-origin"), null);
  }
});
