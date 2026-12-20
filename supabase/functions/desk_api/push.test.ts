import { assert, assertEquals } from "@std/assert";
import {
  type ClaimRow,
  drainPush,
  endpointAllowed,
  PER_SUB_CAP,
  type PushDeps,
} from "./push.ts";
import { base64UrlDecode, base64UrlEncode } from "../_shared/webpush.ts";

const GYM = "0194a1b2-0000-7000-8000-0000000000a1";
const NOW = Date.parse("2026-12-15T12:00:00Z");

async function vapidJson(): Promise<string> {
  const pair = await crypto.subtle.generateKey(
    { name: "ECDSA", namedCurve: "P-256" },
    true,
    ["sign", "verify"],
  );
  return JSON.stringify(await crypto.subtle.exportKey("jwk", pair.privateKey));
}

type Phone = {
  row: Omit<ClaimRow, "alert_id" | "kind" | "amount" | "count" | "at">;
  pair: CryptoKeyPair;
  auth: Uint8Array<ArrayBuffer>;
};

async function phone(
  id: string,
  endpoint: string,
  lang = "en",
): Promise<Phone> {
  const pair = await crypto.subtle.generateKey(
    { name: "ECDH", namedCurve: "P-256" },
    true,
    ["deriveBits"],
  );
  const auth = crypto.getRandomValues(new Uint8Array(16));
  const pub = new Uint8Array(
    await crypto.subtle.exportKey("raw", pair.publicKey),
  );
  return {
    pair,
    auth,
    row: {
      gym_id: GYM,
      gym_name: "Iron Gym",
      sub_id: id,
      endpoint,
      p256dh: base64UrlEncode(pub),
      auth: base64UrlEncode(auth),
      lang,
    },
  };
}

const alert = (
  p: Phone,
  n: number,
  over: Partial<ClaimRow> = {},
): ClaimRow => ({
  ...p.row,
  alert_id: n,
  kind: "void",
  amount: 15000,
  count: null,
  at: new Date(NOW - (100 - n) * 1000).toISOString(),
  ...over,
});

/** Decrypts an aes128gcm body with the phone's key (the user agent's side of RFC 8291). */
async function decrypt(body: Uint8Array, p: Phone): Promise<string> {
  const salt = new Uint8Array(body.slice(0, 16));
  const idlen = body[20];
  const asPublic = new Uint8Array(body.slice(21, 21 + idlen));
  const record = new Uint8Array(body.slice(21 + idlen));
  const uaPublic = new Uint8Array(
    await crypto.subtle.exportKey("raw", p.pair.publicKey),
  );
  const asKey = await crypto.subtle.importKey(
    "raw",
    asPublic,
    { name: "ECDH", namedCurve: "P-256" },
    false,
    [],
  );
  const ecdh = new Uint8Array(
    await crypto.subtle.deriveBits(
      { name: "ECDH", public: asKey },
      p.pair.privateKey,
      256,
    ),
  );
  const hk = async (
    secret: BufferSource,
    s: BufferSource,
    info: BufferSource,
    len: number,
  ) =>
    new Uint8Array(
      await crypto.subtle.deriveBits(
        { name: "HKDF", hash: "SHA-256", salt: s, info },
        await crypto.subtle.importKey("raw", secret, "HKDF", false, [
          "deriveBits",
        ]),
        len * 8,
      ),
    );
  const enc = new TextEncoder();
  const ikm = await hk(
    ecdh,
    p.auth,
    new Uint8Array([
      ...enc.encode("WebPush: info\0"),
      ...uaPublic,
      ...asPublic,
    ]),
    32,
  );
  const cek = await hk(
    ikm,
    salt,
    enc.encode("Content-Encoding: aes128gcm\0"),
    16,
  );
  const nonce = await hk(
    ikm,
    salt,
    enc.encode("Content-Encoding: nonce\0"),
    12,
  );
  const key = await crypto.subtle.importKey("raw", cek, "AES-GCM", false, [
    "decrypt",
  ]);
  const plain = new Uint8Array(
    await crypto.subtle.decrypt({ name: "AES-GCM", iv: nonce }, key, record),
  );
  assertEquals(plain[plain.length - 1], 2);
  return new TextDecoder().decode(plain.slice(0, -1));
}

type Fetched = { url: string; init: RequestInit };

async function setup(
  rows: ClaimRow[],
  answer: (url: string, n: number) => number | Error | "redirect",
  configured = true,
) {
  const calls = {
    claim: 0,
    fetched: [] as Fetched[],
    ok: [] as string[],
    gone: [] as string[],
    result: 0,
  };
  const key = await vapidJson();
  const deps: PushDeps = {
    vapidPrivateKey: () => (configured ? key : undefined),
    vapidSubject: () => (configured ? "https://azmm.pages.dev" : undefined),
    claim: () => {
      calls.claim++;
      return Promise.resolve(rows);
    },
    result: (ok, gone) => {
      calls.result++;
      calls.ok.push(...ok);
      calls.gone.push(...gone);
      return Promise.resolve();
    },
    now: () => NOW,
    fetch: (url, init) => {
      calls.fetched.push({ url, init });
      const a = answer(url, calls.fetched.length);
      if (a instanceof Error) return Promise.reject(a);
      if (a === "redirect") {
        return Promise.resolve(
          new Response(null, {
            status: 302,
            headers: { location: "https://evil.example/" },
          }),
        );
      }
      return Promise.resolve(new Response(null, { status: a }));
    },
  };
  return { deps, calls };
}

const FCM = "https://fcm.googleapis.com/fcm/send/";

Deno.test("not configured: skipped, and nothing is claimed", async () => {
  const p = await phone("s1", `${FCM}a`);
  const { deps, calls } = await setup([alert(p, 1)], () => 201, false);
  assertEquals(await drainPush(deps), { skipped: "not_configured" });
  assertEquals(calls.claim, 0);
  assertEquals(calls.fetched.length, 0);
});

Deno.test("a private key that is not a P-256 JWK counts as not configured", async () => {
  const { deps, calls } = await setup([], () => 201);
  for (const bad of ["not json", "{}", '{"kty":"RSA"}', ""]) {
    assertEquals(await drainPush({ ...deps, vapidPrivateKey: () => bad }), {
      skipped: "not_configured",
    });
  }
  assertEquals(await drainPush({ ...deps, vapidSubject: () => "ftp://x" }), {
    skipped: "not_configured",
  });
  assertEquals(calls.claim, 0);
});

Deno.test("2xx is sent and marked ok; the payload decrypts to the kind and amount only", async () => {
  const p = await phone("s1", `${FCM}a`);
  const { deps, calls } = await setup([
    alert(p, 1, { kind: "refund", amount: 5000 }),
  ], () => 201);
  assertEquals(await drainPush(deps), {
    sent: 1,
    gone: 0,
    failed: 0,
    skipped: 0,
  });
  assertEquals(calls.ok, ["s1"]);
  assertEquals(calls.gone, []);
  const { url, init } = calls.fetched[0];
  assertEquals(url, `${FCM}a`);
  assertEquals(init.redirect, "manual");
  assert(init.signal instanceof AbortSignal);
  const headers = init.headers as Record<string, string>;
  assertEquals(headers["ttl"], "86400");
  const text = await decrypt(init.body as Uint8Array, p);
  assertEquals(JSON.parse(text), {
    t: "Iron Gym",
    b: "Refund — 50 EGP",
    u: `/g/${GYM}/alerts`,
    tag: "1",
  });
});

Deno.test("the payload has no staff name or reason, even if the claim carried one", async () => {
  const p = await phone("s1", `${FCM}a`, "ar");
  const leaky = {
    ...alert(p, 1),
    staff_name: "Secret Sara",
    reason: "secret reason",
    refs: { customer: "Secret" },
  } as ClaimRow;
  const { deps, calls } = await setup([leaky], () => 201);
  await drainPush(deps);
  const text = await decrypt(calls.fetched[0].init.body as Uint8Array, p);
  assert(!/ecret/.test(text), text);
  assertEquals(JSON.parse(text).b, "اتلغت عملية — 150 ج.م");
});

Deno.test("404 and 410 delete the subscription; other answers are failed and not retried", async () => {
  const a = await phone("a", `${FCM}a`);
  const b = await phone("b", `${FCM}b`);
  const c = await phone("c", `${FCM}c`);
  const d = await phone("d", `${FCM}d`);
  const rows = [alert(a, 1), alert(b, 2), alert(c, 3), alert(d, 4)];
  const { deps, calls } = await setup(
    rows,
    (url) =>
      url.endsWith("a")
        ? 410
        : url.endsWith("b")
        ? 404
        : url.endsWith("c")
        ? 500
        : 201,
  );
  assertEquals(await drainPush(deps), {
    sent: 1,
    gone: 2,
    failed: 1,
    skipped: 0,
  });
  assertEquals(calls.gone.sort(), ["a", "b"]);
  assertEquals(calls.ok, ["d"]);
  assertEquals(calls.fetched.length, 4);
});

Deno.test("a network error or timeout is failed", async () => {
  const p = await phone("a", `${FCM}a`);
  const { deps, calls } = await setup([alert(p, 1)], () => new Error("boom"));
  assertEquals(await drainPush(deps), {
    sent: 0,
    gone: 0,
    failed: 1,
    skipped: 0,
  });
  assertEquals(calls.result, 0);
});

Deno.test("a redirect is not followed and counts as failed", async () => {
  const p = await phone("a", `${FCM}a`);
  const { deps, calls } = await setup([alert(p, 1)], () => "redirect");
  assertEquals(await drainPush(deps), {
    sent: 0,
    gone: 0,
    failed: 1,
    skipped: 0,
  });
  assertEquals(calls.fetched.length, 1);
  assertEquals(calls.fetched[0].init.redirect, "manual");
});

Deno.test("an endpoint outside the allowlist is refused without a request", async () => {
  const bad = [
    "http://fcm.googleapis.com/x",
    "https://evil.example/x",
    "https://fcm.googleapis.com@evil.example/x",
    "https://fcm.googleapis.com:444/x",
    "https://evilpush.apple.com/x",
    "https://fcm.googleapis.com/x y",
    "https://169.254.169.254/x",
  ];
  const rows: ClaimRow[] = [];
  for (const [i, endpoint] of bad.entries()) {
    rows.push(alert(await phone(`b${i}`, endpoint), i + 1));
  }
  const { deps, calls } = await setup(rows, () => 201);
  assertEquals(await drainPush(deps), {
    sent: 0,
    gone: 0,
    failed: 0,
    skipped: bad.length,
  });
  assertEquals(calls.fetched.length, 0);
  assert(!endpointAllowed(undefined));
  for (
    const good of [
      `${FCM}x`,
      "https://web.push.apple.com/x",
      "https://eu.push.apple.com/x",
      "https://updates.push.services.mozilla.com/wpush/v2/x",
      "https://par02p.notify.windows.com/?t=1",
    ]
  ) {
    assert(endpointAllowed(good), good);
  }
});

Deno.test("at most 5 notifications per subscription (newest first) plus one summary", async () => {
  const p = await phone("a", `${FCM}a`);
  const rows = Array.from({ length: 9 }, (_, i) => alert(p, i + 1));
  const { deps, calls } = await setup(rows, () => 201);
  assertEquals(await drainPush(deps), {
    sent: PER_SUB_CAP + 1,
    gone: 0,
    failed: 0,
    skipped: 0,
  });
  const payloads: { b: string; tag: string }[] = [];
  for (const f of calls.fetched) {
    payloads.push(JSON.parse(await decrypt(f.init.body as Uint8Array, p)));
  }
  assertEquals(
    payloads.map((x) => x.tag).sort(),
    ["5", "6", "7", "8", "9", `summary-${GYM}`].sort(),
  );
  assertEquals(
    payloads.find((x) => x.tag.startsWith("summary"))?.b,
    "4 more alerts",
  );
  assertEquals(calls.ok, ["a"]);
});

Deno.test("a gone subscription gets no more messages in the same run", async () => {
  const p = await phone("a", `${FCM}a`);
  const rows = Array.from({ length: 4 }, (_, i) => alert(p, i + 1));
  const { deps, calls } = await setup(rows, () => 410);
  const result = await drainPush(deps);
  assert("gone" in result && result.gone === 1);
  assertEquals(calls.gone, ["a"]);
  assert(calls.fetched.length >= 1 && calls.fetched.length <= 4);
});

Deno.test("at most 8 requests run at once", async () => {
  const rows: ClaimRow[] = [];
  for (let i = 0; i < 20; i++) {
    rows.push(alert(await phone(`p${i}`, `${FCM}${i}`), i + 1));
  }
  const { deps } = await setup(rows, () => 201);
  let running = 0;
  let peak = 0;
  deps.fetch = async () => {
    running++;
    peak = Math.max(peak, running);
    await new Promise((r) => setTimeout(r, 5));
    running--;
    return new Response(null, { status: 201 });
  };
  const result = await drainPush(deps);
  assert("sent" in result && result.sent === 20);
  assertEquals(peak, 8);
});

Deno.test("nothing claimed: no result call", async () => {
  const { deps, calls } = await setup([], () => 201);
  assertEquals(await drainPush(deps), {
    sent: 0,
    gone: 0,
    failed: 0,
    skipped: 0,
  });
  assertEquals(calls.result, 0);
});

Deno.test("the log has counts only", async () => {
  const p = await phone("secret-sub-id", `${FCM}secret-endpoint`);
  const { deps } = await setup([alert(p, 1)], () => 201);
  const lines: string[] = [];
  const original = console.log;
  console.log = (...args: unknown[]) => lines.push(args.join(" "));
  try {
    await drainPush(deps);
  } finally {
    console.log = original;
  }
  assertEquals(lines, ["push sent=1 gone=0 failed=0 skipped=0"]);
  assert(base64UrlDecode("AAAA").length === 3);
});

Deno.test("a weekly summary opens the owner's Today and carries the numbers; other kinds still open the alerts", async () => {
  const p = await phone("s1", `${FCM}a`);
  const { deps, calls } = await setup([
    alert(p, 1, {
      kind: "weekly_summary",
      amount: 4000000,
      summary: {
        week_start: "2026-11-07",
        change_pct: -5,
        new: 0,
        inactive: 3,
      },
    }),
    alert(p, 2, { kind: "refund", amount: 5000, summary: null }),
  ], () => 201);
  await drainPush(deps);
  const bodies = await Promise.all(
    calls.fetched.map(async (f) =>
      JSON.parse(await decrypt(f.init.body as Uint8Array, p))
    ),
  );
  const weekly = bodies.find((b) => b.tag === "1");
  const refund = bodies.find((b) => b.tag === "2");
  assertEquals(weekly, {
    t: "Last week at Iron Gym",
    b: "40,000 EGP in (-5%) · 0 new · 3 stopped coming",
    u: `/g/${GYM}`,
    tag: "1",
  });
  assertEquals(refund?.u, `/g/${GYM}/alerts`);
});

Deno.test("a member request opens the requests page; the text has the kind and the price and nothing else", async () => {
  const p = await phone("m1", `${FCM}a`);
  const { deps, calls } = await setup([
    alert(p, 1, {
      kind: "member_request",
      amount: 50000,
      summary: { kind: "renew", stuck: false },
    }),
    alert(p, 2, {
      kind: "member_request",
      amount: null,
      summary: { kind: "freeze", stuck: true },
    }),
  ], () => 201);
  await drainPush(deps);
  const bodies = await Promise.all(
    calls.fetched.map(async (f) =>
      JSON.parse(await decrypt(f.init.body as Uint8Array, p))
    ),
  );
  assertEquals(bodies.find((b) => b.tag === "1"), {
    t: "Iron Gym",
    b: "A member asked to renew — 500 EGP",
    u: `/g/${GYM}/requests`,
    tag: "1",
  });
  assertEquals(bodies.find((b) => b.tag === "2"), {
    t: "Iron Gym",
    b: "A member request is still waiting",
    u: `/g/${GYM}/requests`,
    tag: "2",
  });
});

Deno.test("a client message opens the coach's Clients list, with no name and no text", async () => {
  const p = await phone("m1", `${FCM}a`);
  const { deps, calls } = await setup([
    alert(p, 1, { kind: "coach_message", amount: null }),
  ], () => 201);
  await drainPush(deps);
  const body = JSON.parse(
    await decrypt(calls.fetched[0].init.body as Uint8Array, p),
  );
  assertEquals(body, {
    t: "Iron Gym",
    b: "New message from a client",
    u: `/g/${GYM}/members`,
    tag: "1",
  });
});

Deno.test("waiting check-ins open the coach's This week page, with the count and nothing else", async () => {
  const p = await phone("m1", `${FCM}a`);
  const { deps, calls } = await setup([
    alert(p, 1, { kind: "checkins_waiting", amount: null, count: 2 }),
  ], () => 201);
  await drainPush(deps);
  const body = JSON.parse(
    await decrypt(calls.fetched[0].init.body as Uint8Array, p),
  );
  assertEquals(body, {
    t: "Iron Gym",
    b: "Check-ins are waiting for your reply — 2 waiting",
    u: `/g/${GYM}/week`,
    tag: "1",
  });
});
