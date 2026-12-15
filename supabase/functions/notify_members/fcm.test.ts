import { assert, assertEquals, assertRejects } from "@std/assert";
import {
  createTokenSource,
  FCM_SCOPE,
  parseServiceAccount,
  signAssertion,
  TOKEN_CACHE_MS,
  TOKEN_URL,
} from "./fcm.ts";
import { EMAIL, makeKey, PROJECT, recordingFetch } from "./testkit.ts";

const NOW = Date.parse("2026-12-15T12:00:00Z");

function decode(part: string): Uint8Array<ArrayBuffer> {
  const b64 = part.replace(/-/g, "+").replace(/_/g, "/") +
    "=".repeat((4 - part.length % 4) % 4);
  const binary = atob(b64);
  const out = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) out[i] = binary.charCodeAt(i);
  return out;
}

Deno.test("parseServiceAccount: a key file, and nothing else", async () => {
  const key = await makeKey();
  assertEquals(parseServiceAccount(key.secret), key.account);
  for (
    const bad of [
      undefined,
      "",
      "   ",
      "not json",
      "null",
      "[]",
      JSON.stringify({ client_email: EMAIL, project_id: PROJECT }),
      JSON.stringify({
        client_email: "nope",
        private_key: key.pem,
        project_id: PROJECT,
      }),
      JSON.stringify({
        client_email: EMAIL,
        private_key: "just text",
        project_id: PROJECT,
      }),
      JSON.stringify({
        client_email: EMAIL,
        private_key: key.pem,
        project_id: "../evil/path",
      }),
      JSON.stringify({
        client_email: EMAIL,
        private_key: key.pem,
        project_id: 42,
      }),
    ]
  ) {
    assertEquals(parseServiceAccount(bad), null);
  }
});

Deno.test("signAssertion: RS256, the claims of scripts/gcp_token.sh, verifies with the public key", async () => {
  const key = await makeKey();
  const jwt = await signAssertion(key.account, 1_800_000_000);
  const [h, c, s] = jwt.split(".");
  assertEquals(JSON.parse(new TextDecoder().decode(decode(h))), {
    alg: "RS256",
    typ: "JWT",
  });
  assertEquals(JSON.parse(new TextDecoder().decode(decode(c))), {
    iss: EMAIL,
    scope: FCM_SCOPE,
    aud: "https://oauth2.googleapis.com/token",
    iat: 1_800_000_000,
    exp: 1_800_003_600,
  });
  assertEquals(FCM_SCOPE, "https://www.googleapis.com/auth/firebase.messaging");
  assert(
    await crypto.subtle.verify(
      "RSASSA-PKCS1-v1_5",
      key.pair.publicKey,
      decode(s),
      new TextEncoder().encode(`${h}.${c}`),
    ),
  );
  // A different key does not verify it.
  const other = await makeKey();
  assert(
    !await crypto.subtle.verify(
      "RSASSA-PKCS1-v1_5",
      other.pair.publicKey,
      decode(s),
      new TextEncoder().encode(`${h}.${c}`),
    ),
  );
  assert(!jwt.includes("PRIVATE"));
});

Deno.test("signAssertion: a broken key throws", async () => {
  const key = await makeKey();
  await assertRejects(() =>
    signAssertion({
      ...key.account,
      privateKeyPem: "-----BEGIN " + "PRIVATE KEY-----\nAAAA\n-----END " +
        "PRIVATE KEY-----",
    }, 1)
  );
});

Deno.test("token source: posts the assertion once, caches it for at most 55 minutes", async () => {
  const key = await makeKey();
  let now = NOW;
  const net = recordingFetch(() =>
    Response.json({ access_token: "ya29.secret-access", expires_in: 3599 })
  );
  const source = createTokenSource(key.account, net.fn, () => now);
  assertEquals(await source.get(), "ya29.secret-access");
  assertEquals(net.calls.length, 1);
  const call = net.calls[0];
  assertEquals(call.url, TOKEN_URL);
  assertEquals(call.init.method, "POST");
  assertEquals(call.init.redirect, "manual");
  assert(call.init.signal instanceof AbortSignal);
  const form = new URLSearchParams(call.init.body as string);
  assertEquals(
    form.get("grant_type"),
    "urn:ietf:params:oauth:grant-type:jwt-bearer",
  );
  assertEquals(form.get("assertion")!.split(".").length, 3);

  now += TOKEN_CACHE_MS - 1000;
  await source.get();
  assertEquals(net.calls.length, 1, "still cached");
  now += 2000;
  await source.get();
  assertEquals(net.calls.length, 2, "asked again after 55 minutes");
  source.reset();
  await source.get();
  assertEquals(net.calls.length, 3, "reset forgets the token");
});

Deno.test("token source: a short expires_in shortens the cache", async () => {
  const key = await makeKey();
  let now = NOW;
  const net = recordingFetch(() =>
    Response.json({ access_token: "t-short", expires_in: 300 })
  );
  const source = createTokenSource(key.account, net.fn, () => now);
  await source.get();
  now += 250_000;
  await source.get();
  assertEquals(net.calls.length, 2);
});

Deno.test("token source: failures throw a fixed text with no key and no token in it", async () => {
  const key = await makeKey();
  for (
    const answer of [
      () => new Response("denied " + key.pem, { status: 400 }),
      () => new Response("not json", { status: 200 }),
      () => Response.json({ nothing: true }),
      () => Response.json({ access_token: "" }),
    ]
  ) {
    const net = recordingFetch(answer);
    const source = createTokenSource(key.account, net.fn, () => NOW);
    const error = await assertRejects(() => source.get());
    const text = String((error as Error).message);
    assert(!text.includes("denied"));
    assert(!text.includes("PRIVATE"));
  }
  const throwing = createTokenSource(
    key.account,
    () => Promise.reject(new Error("net")),
    () => NOW,
  );
  await assertRejects(() => throwing.get());
});
