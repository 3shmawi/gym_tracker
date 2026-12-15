import { assert, assertEquals, assertRejects } from "@std/assert";
import {
  base64UrlDecode,
  base64UrlEncode,
  buildPushRequest,
  encryptPayload,
  MAX_PAYLOAD_BYTES,
  signVapidJwt,
  vapidPublicKey,
} from "../_shared/webpush.ts";

// RFC 8291 Appendix A (read 2026-12-15).
const AS_PRIVATE = "yfWPiYE-n46HLnH0KqZOF1fJJU3MYrct3AELtAQ-oRw";
const AS_PUBLIC =
  "BP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A8";
const UA_PUBLIC =
  "BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4";
// The user agent's 16-byte auth secret from the RFC example (public test data).
const UA_SHARED = "BTBZMqHH6r4Tts7J_aSIgg";
const SALT = "DGv6ra1nlYgDCS1FRnbzlw";
const PLAINTEXT = "V2hlbiBJIGdyb3cgdXAsIEkgd2FudCB0byBiZSBhIHdhdGVybWVsb24";
const HEADER =
  "DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A8";
const CIPHERTEXT =
  "8pfeW0KbunFT06SuDKoJH9Ql87S1QUrdirN6GcG7sFz1y1sqLgVi1VhjVkHsUoEsbI_0LpXMuGvnzQ";

function jwkOf(publicKey: string, d: string): JsonWebKey {
  const raw = base64UrlDecode(publicKey);
  return {
    kty: "EC",
    crv: "P-256",
    x: base64UrlEncode(raw.slice(1, 33)),
    y: base64UrlEncode(raw.slice(33, 65)),
    d,
  };
}

Deno.test("RFC 8291 Appendix A: the example body, byte for byte", async () => {
  const body = await encryptPayload(
    base64UrlDecode(PLAINTEXT),
    base64UrlDecode(UA_PUBLIC),
    base64UrlDecode(UA_SHARED),
    {
      salt: base64UrlDecode(SALT),
      ephemeral: { privateJwk: jwkOf(AS_PUBLIC, AS_PRIVATE) },
    },
  );
  const expected = new Uint8Array([
    ...base64UrlDecode(HEADER),
    ...base64UrlDecode(CIPHERTEXT),
  ]);
  assertEquals(body.length, 86 + 41 + 1 + 16);
  assertEquals(base64UrlEncode(body), base64UrlEncode(expected));
});

Deno.test("encrypt: a random key and salt differ every time, the header is 86 bytes", async () => {
  const args = [
    new TextEncoder().encode("hi"),
    base64UrlDecode(UA_PUBLIC),
    base64UrlDecode(UA_SHARED),
  ] as const;
  const a = await encryptPayload(...args);
  const b = await encryptPayload(...args);
  assertEquals(a.length, 86 + 2 + 1 + 16);
  assert(base64UrlEncode(a) !== base64UrlEncode(b));
  // record size 4096, key id length 65, an uncompressed point
  assertEquals([...a.slice(16, 21)], [0, 0, 16, 0, 65]);
  assertEquals(a[21], 4);
});

Deno.test("encrypt: refuses bad keys and a payload that does not fit one record", async () => {
  const ok = base64UrlDecode(UA_PUBLIC);
  const auth = base64UrlDecode(UA_SHARED);
  await assertRejects(() =>
    encryptPayload(new Uint8Array(1), ok.slice(1), auth)
  );
  await assertRejects(() =>
    encryptPayload(new Uint8Array(1), ok, auth.slice(1))
  );
  await assertRejects(() =>
    encryptPayload(new Uint8Array(MAX_PAYLOAD_BYTES + 1), ok, auth)
  );
  await encryptPayload(new Uint8Array(MAX_PAYLOAD_BYTES), ok, auth);
});

Deno.test("base64url: strict", () => {
  assertEquals(base64UrlEncode(base64UrlDecode(SALT)), SALT);
  for (const bad of ["a b", "ab=", "a", "+/"]) {
    let threw = false;
    try {
      base64UrlDecode(bad);
    } catch {
      threw = true;
    }
    assert(threw, bad);
  }
});

async function newVapid() {
  const pair = await crypto.subtle.generateKey(
    { name: "ECDSA", namedCurve: "P-256" },
    true,
    ["sign", "verify"],
  );
  const jwk = await crypto.subtle.exportKey("jwk", pair.privateKey);
  return { jwk, pair };
}

Deno.test("VAPID: the JWT verifies with the public key and has the RFC 8292 claims", async () => {
  const { jwk, pair } = await newVapid();
  const claims = {
    aud: "https://fcm.googleapis.com",
    sub: "https://azmm.pages.dev",
    exp: 1_800_000_000,
  };
  const jwt = await signVapidJwt(jwk, claims);
  const [h, c, s] = jwt.split(".");
  const dec = new TextDecoder();
  assertEquals(JSON.parse(dec.decode(base64UrlDecode(h))), {
    typ: "JWT",
    alg: "ES256",
  });
  assertEquals(JSON.parse(dec.decode(base64UrlDecode(c))), claims);
  const sig = base64UrlDecode(s);
  assertEquals(sig.length, 64);
  assert(
    await crypto.subtle.verify(
      { name: "ECDSA", hash: "SHA-256" },
      pair.publicKey,
      sig,
      new TextEncoder().encode(`${h}.${c}`),
    ),
  );
  // the key of the header is the 65-byte point
  assertEquals(base64UrlDecode(vapidPublicKey(jwk)).length, 65);
});

Deno.test("VAPID: a public-only or wrong-curve key is refused", async () => {
  const { jwk } = await newVapid();
  const claims = { aud: "https://x.example", sub: "mailto:a@b.co", exp: 1 };
  await assertRejects(() => signVapidJwt({ ...jwk, d: undefined }, claims));
  await assertRejects(() => signVapidJwt({ ...jwk, crv: "P-384" }, claims));
});

Deno.test("buildPushRequest: headers, audience and expiry within 12 h", async () => {
  const { jwk, pair } = await newVapid();
  const now = 1_800_000_000;
  const req = await buildPushRequest({
    target: {
      endpoint: "https://fcm.googleapis.com/fcm/send/abc",
      p256dh: UA_PUBLIC,
      auth: UA_SHARED,
    },
    payload: new TextEncoder().encode("{}"),
    vapidJwk: jwk,
    subject: "https://azmm.pages.dev",
    nowSeconds: now,
  });
  assertEquals(req.url, "https://fcm.googleapis.com/fcm/send/abc");
  const h = req.init.headers as Record<string, string>;
  assertEquals(h["ttl"], "86400");
  assertEquals(h["content-encoding"], "aes128gcm");
  assertEquals(h["urgency"], "normal");
  assertEquals(req.init.method, "POST");
  const m = /^vapid t=([\w-]+\.[\w-]+\.[\w-]+), k=([\w-]+)$/.exec(
    h["authorization"],
  );
  assert(m !== null);
  const claims = JSON.parse(
    new TextDecoder().decode(base64UrlDecode(m[1].split(".")[1])),
  );
  assertEquals(claims.aud, "https://fcm.googleapis.com");
  assertEquals(claims.sub, "https://azmm.pages.dev");
  assert(claims.exp > now && claims.exp <= now + 12 * 3600);
  assertEquals(m[2], vapidPublicKey(jwk));
  assert(pair.publicKey !== undefined);
});
