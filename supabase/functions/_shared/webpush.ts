// Web Push on Web Crypto only (no dependency): message encryption (RFC 8291,
// content coding aes128gcm of RFC 8188, one record) and VAPID (RFC 8292, an
// ES256 JWT). `_shared` is not deployed as a function of its own.
//
// Nothing here logs. The private key, the subscription keys and the payload
// never leave the functions that are given them.

const enc = new TextEncoder();

/** The record size written in the header (RFC 8291 §4 uses 4096). */
export const RECORD_SIZE = 4096;
/** The plaintext may not be longer than this (record size minus delimiter minus tag). */
export const MAX_PAYLOAD_BYTES = RECORD_SIZE - 1 - 16;
/** RFC 8292: a token must not be valid for more than 24 h; we use at most 12 h. */
export const MAX_VAPID_SECONDS = 12 * 3600;
/** How long a push service keeps an undelivered message (seconds). */
export const TTL_SECONDS = 86_400;

export function base64UrlEncode(bytes: Uint8Array): string {
  let binary = "";
  for (const b of bytes) binary += String.fromCharCode(b);
  return btoa(binary).replaceAll("+", "-").replaceAll("/", "_").replaceAll(
    "=",
    "",
  );
}

export function base64UrlDecode(text: string): Uint8Array<ArrayBuffer> {
  if (!/^[A-Za-z0-9_-]*$/.test(text) || text.length % 4 === 1) {
    throw new Error("bad base64url");
  }
  const padded = text.replaceAll("-", "+").replaceAll("_", "/") +
    "=".repeat((4 - (text.length % 4)) % 4);
  const binary = atob(padded);
  const out = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) out[i] = binary.charCodeAt(i);
  return out;
}

function concat(...parts: Uint8Array[]): Uint8Array {
  const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let at = 0;
  for (const p of parts) {
    out.set(p, at);
    at += p.length;
  }
  return out;
}

/** A buffer the Web Crypto API accepts (a plain ArrayBuffer view). */
const buf = (bytes: Uint8Array): Uint8Array<ArrayBuffer> =>
  new Uint8Array(bytes) as Uint8Array<ArrayBuffer>;

async function hkdf(
  secret: Uint8Array,
  salt: Uint8Array,
  info: Uint8Array,
  length: number,
): Promise<Uint8Array> {
  const key = await crypto.subtle.importKey(
    "raw",
    buf(secret),
    "HKDF",
    false,
    ["deriveBits"],
  );
  const bits = await crypto.subtle.deriveBits(
    { name: "HKDF", hash: "SHA-256", salt: buf(salt), info: buf(info) },
    key,
    length * 8,
  );
  return new Uint8Array(bits);
}

/** The private key of the application server for ONE message (injectable for tests). */
export type Ephemeral = { privateJwk: JsonWebKey };

export type EncryptOptions = {
  /** 16 random bytes; random when not given. */
  salt?: Uint8Array;
  /** A fixed key pair for the RFC 8291 test vector; a fresh one when not given. */
  ephemeral?: Ephemeral;
};

/** The 65-byte uncompressed point of a JWK with x and y. */
function rawPublic(jwk: JsonWebKey): Uint8Array {
  if (typeof jwk.x !== "string" || typeof jwk.y !== "string") {
    throw new Error("no public part");
  }
  return concat(
    Uint8Array.of(4),
    base64UrlDecode(jwk.x),
    base64UrlDecode(jwk.y),
  );
}

/**
 * Encrypts [payload] for one subscription. Returns the whole request body:
 * the 86-byte header (salt, record size, key id = our public key) and the one
 * record (RFC 8291 §3.4, §4).
 */
export async function encryptPayload(
  payload: Uint8Array,
  uaPublic: Uint8Array,
  authSecret: Uint8Array,
  options: EncryptOptions = {},
): Promise<Uint8Array> {
  if (payload.length > MAX_PAYLOAD_BYTES) throw new Error("payload too large");
  if (uaPublic.length !== 65 || uaPublic[0] !== 4) {
    throw new Error("bad p256dh");
  }
  if (authSecret.length !== 16) throw new Error("bad auth");
  const salt = options.salt ?? crypto.getRandomValues(new Uint8Array(16));
  if (salt.length !== 16) throw new Error("bad salt");

  let asPrivate: CryptoKey;
  let asPublic: Uint8Array;
  if (options.ephemeral) {
    asPrivate = await crypto.subtle.importKey(
      "jwk",
      options.ephemeral.privateJwk,
      { name: "ECDH", namedCurve: "P-256" },
      false,
      ["deriveBits"],
    );
    asPublic = rawPublic(options.ephemeral.privateJwk);
  } else {
    const pair = await crypto.subtle.generateKey(
      { name: "ECDH", namedCurve: "P-256" },
      true,
      ["deriveBits"],
    );
    asPrivate = pair.privateKey;
    asPublic = new Uint8Array(
      await crypto.subtle.exportKey("raw", pair.publicKey),
    );
  }
  const uaKey = await crypto.subtle.importKey(
    "raw",
    buf(uaPublic),
    { name: "ECDH", namedCurve: "P-256" },
    false,
    [],
  );
  const ecdh = new Uint8Array(
    await crypto.subtle.deriveBits(
      { name: "ECDH", public: uaKey },
      asPrivate,
      256,
    ),
  );

  const keyInfo = concat(enc.encode("WebPush: info\0"), uaPublic, asPublic);
  const ikm = await hkdf(ecdh, authSecret, keyInfo, 32);
  const cek = await hkdf(
    ikm,
    salt,
    enc.encode("Content-Encoding: aes128gcm\0"),
    16,
  );
  const nonce = await hkdf(
    ikm,
    salt,
    enc.encode("Content-Encoding: nonce\0"),
    12,
  );

  const key = await crypto.subtle.importKey("raw", buf(cek), "AES-GCM", false, [
    "encrypt",
  ]);
  const record = new Uint8Array(
    await crypto.subtle.encrypt(
      { name: "AES-GCM", iv: buf(nonce) },
      key,
      buf(concat(payload, Uint8Array.of(2))),
    ),
  );
  const header = concat(
    salt,
    new Uint8Array([
      (RECORD_SIZE >>> 24) & 255,
      (RECORD_SIZE >>> 16) & 255,
      (RECORD_SIZE >>> 8) & 255,
      RECORD_SIZE & 255,
    ]),
    Uint8Array.of(asPublic.length),
    asPublic,
  );
  return concat(header, record);
}

export type VapidClaims = {
  /** The origin of the push endpoint. */
  aud: string;
  /** A `mailto:` or `https:` contact of the application server. */
  sub: string;
  /** Expiry in seconds since 1970. */
  exp: number;
};

async function importVapidKey(jwk: JsonWebKey): Promise<CryptoKey> {
  if (jwk.kty !== "EC" || jwk.crv !== "P-256" || typeof jwk.d !== "string") {
    throw new Error("bad vapid key");
  }
  return await crypto.subtle.importKey(
    "jwk",
    { kty: "EC", crv: "P-256", x: jwk.x, y: jwk.y, d: jwk.d },
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
}

/** The application server key as the browser knows it (base64url of the 65-byte point). */
export function vapidPublicKey(jwk: JsonWebKey): string {
  return base64UrlEncode(rawPublic(jwk));
}

/** The ES256 JWT of RFC 8292 §2. */
export async function signVapidJwt(
  jwk: JsonWebKey,
  claims: VapidClaims,
): Promise<string> {
  const key = await importVapidKey(jwk);
  const part = (value: unknown) =>
    base64UrlEncode(enc.encode(JSON.stringify(value)));
  const input = `${part({ typ: "JWT", alg: "ES256" })}.${part(claims)}`;
  // Web Crypto answers ECDSA as r || s (64 bytes), which is what JWS wants.
  const signature = new Uint8Array(
    await crypto.subtle.sign(
      { name: "ECDSA", hash: "SHA-256" },
      key,
      enc.encode(input),
    ),
  );
  return `${input}.${base64UrlEncode(signature)}`;
}

export type PushTarget = {
  endpoint: string;
  /** base64url, 65 bytes */
  p256dh: string;
  /** base64url, 16 bytes */
  auth: string;
};

export type BuiltRequest = { url: string; init: RequestInit };

/**
 * The HTTP request for one notification. [nowSeconds] is injected so tests are
 * stable; the token is valid for 12 hours at most (RFC 8292 allows 24).
 */
export async function buildPushRequest(input: {
  target: PushTarget;
  payload: Uint8Array;
  vapidJwk: JsonWebKey;
  subject: string;
  nowSeconds: number;
  encrypt?: EncryptOptions;
  urgency?: "very-low" | "low" | "normal" | "high";
}): Promise<BuiltRequest> {
  const { target } = input;
  const aud = new URL(target.endpoint).origin;
  const jwt = await signVapidJwt(input.vapidJwk, {
    aud,
    sub: input.subject,
    exp: input.nowSeconds + MAX_VAPID_SECONDS,
  });
  const body = await encryptPayload(
    input.payload,
    base64UrlDecode(target.p256dh),
    base64UrlDecode(target.auth),
    input.encrypt,
  );
  return {
    url: target.endpoint,
    init: {
      method: "POST",
      headers: {
        authorization: `vapid t=${jwt}, k=${vapidPublicKey(input.vapidJwk)}`,
        "content-encoding": "aes128gcm",
        "content-type": "application/octet-stream",
        ttl: String(TTL_SECONDS),
        urgency: input.urgency ?? "normal",
      },
      body: buf(body),
    },
  };
}
