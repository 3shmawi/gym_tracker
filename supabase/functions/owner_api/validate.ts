// Pure input checks for owner_api. Everything a caller sends is hostile until
// proven otherwise.

export const MAX_BODY_BYTES = 16 * 1024;
/** `save_note` only: 4,000 characters, each of up to 6 bytes when a client
 * escapes it (`\u0646`). */
export const MAX_NOTE_BODY_BYTES = 32 * 1024;

/** 32 random bytes as base64url. */
export const SESSION_TOKEN = /^[A-Za-z0-9_-]{43}$/;
export const UUID =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

const BASE64URL = /^[A-Za-z0-9_-]+$/;
const TRANSPORTS = [
  "ble",
  "cable",
  "hybrid",
  "internal",
  "nfc",
  "smart-card",
  "usb",
] as const;
export type Transport = (typeof TRANSPORTS)[number];

export function toBase64url(bytes: Uint8Array): string {
  return btoa(String.fromCharCode(...bytes))
    .replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
}

export function fromBase64url(text: string): Uint8Array<ArrayBuffer> | null {
  if (!BASE64URL.test(text) || text.length % 4 === 1) return null;
  const binary = atob(text.replaceAll("-", "+").replaceAll("_", "/"));
  return Uint8Array.from(binary, (c) => c.charCodeAt(0));
}

export function toHex(bytes: Uint8Array): string {
  return Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
}

export function fromHex(hex: string): Uint8Array<ArrayBuffer> {
  return Uint8Array.from(hex.match(/../g) ?? [], (h) => parseInt(h, 16));
}

/** A plain object with exactly these keys. */
export function hasExactKeys(
  value: unknown,
  keys: readonly string[],
): value is Record<string, unknown> {
  if (value === null || typeof value !== "object" || Array.isArray(value)) {
    return false;
  }
  const own = Object.keys(value);
  return own.length === keys.length &&
    keys.every((key) => Object.hasOwn(value, key));
}

function record(value: unknown): Record<string, unknown> | null {
  return value !== null && typeof value === "object" && !Array.isArray(value)
    ? value as Record<string, unknown>
    : null;
}

function base64urlString(value: unknown): value is string {
  return typeof value === "string" && fromBase64url(value) !== null;
}

/** The parts of a passkey answer that both ceremonies share. */
export type Ceremony = {
  id: string;
  rawId: string;
  type: "public-key";
  clientDataJSON: string;
  /** Exactly as signed: the database checks that it is one of ours. */
  challenge: string;
  challengeBytes: Uint8Array<ArrayBuffer>;
  crossOrigin: boolean;
  response: Record<string, unknown>;
};

/** Null when it is not shaped like a passkey answer at all. */
function parseCeremony(value: unknown): Ceremony | null {
  const outer = record(value);
  const response = record(outer?.response);
  if (outer === null || response === null) return null;
  const { id, rawId, type } = outer;
  const { clientDataJSON } = response;
  if (
    !base64urlString(id) || id.length > 1364 || typeof rawId !== "string" ||
    type !== "public-key" || !base64urlString(clientDataJSON)
  ) return null;
  let clientData: Record<string, unknown> | null;
  try {
    clientData = record(JSON.parse(
      new TextDecoder("utf-8", { fatal: true }).decode(
        fromBase64url(clientDataJSON)!,
      ),
    ));
  } catch {
    return null;
  }
  const challenge = clientData?.challenge;
  if (!base64urlString(challenge) || challenge.length > 200) return null;
  return {
    id,
    rawId,
    type,
    clientDataJSON,
    challenge,
    challengeBytes: fromBase64url(challenge)!,
    crossOrigin: clientData!.crossOrigin !== undefined &&
      clientData!.crossOrigin !== false,
    response,
  };
}

export function parseAssertion(value: unknown) {
  const base = parseCeremony(value);
  if (base === null) return null;
  const { authenticatorData, signature, userHandle } = base.response;
  if (!base64urlString(authenticatorData) || !base64urlString(signature)) {
    return null;
  }
  return {
    ...base,
    json: {
      id: base.id,
      rawId: base.rawId,
      type: base.type,
      clientExtensionResults: {},
      response: {
        clientDataJSON: base.clientDataJSON,
        authenticatorData,
        signature,
        userHandle: typeof userHandle === "string" ? userHandle : undefined,
      },
    },
  };
}

export type Assertion = NonNullable<ReturnType<typeof parseAssertion>>;

export function parseAttestation(value: unknown) {
  const base = parseCeremony(value);
  if (base === null) return null;
  const { attestationObject, transports } = base.response;
  if (!base64urlString(attestationObject)) return null;
  return {
    ...base,
    transports: knownTransports(transports),
    json: {
      id: base.id,
      rawId: base.rawId,
      type: base.type,
      clientExtensionResults: {},
      response: {
        clientDataJSON: base.clientDataJSON,
        attestationObject,
      },
    },
  };
}

/** What the browser may name; anything else is dropped. */
export function knownTransports(value: unknown): Transport[] {
  if (!Array.isArray(value)) return [];
  return TRANSPORTS.filter((t) => value.includes(t));
}

/** A passkey's name: 1 to 60 characters, nothing invisible. */
export function parseLabel(value: unknown): string | null {
  if (typeof value !== "string" || value.length > 240) return null;
  const label = value.trim();
  const length = [...label].length;
  // Control, format (bidi, zero width), surrogate and line separators.
  if (
    length < 1 || length > 60 || /[\p{Cc}\p{Cf}\p{Cs}\p{Zl}\p{Zp}]/u.test(label)
  ) {
    return null;
  }
  return label;
}

/** Spaces and dashes removed, lower case: the text `owner_new_code` hashed. */
export function normalizeCode(value: string): string | null {
  if (value.length > 100) return null;
  const code = value.replace(/[\s-]/g, "").toLowerCase();
  return /^[0-9a-f]{32}$/.test(code) ? code : null;
}

/** The caller's address for throttling (hashed in the database, never logged).
 * Cloudflare's header is set by the edge and cannot be forged by the client;
 * failing that, the last hop of x-forwarded-for (the one our own proxy
 * added). Capped in length. */
export function clientIp(headers: Headers): string {
  const cf = headers.get("cf-connecting-ip");
  if (cf && cf.trim() !== "") return cf.trim().slice(0, 64);
  const forwarded = headers.get("x-forwarded-for");
  if (forwarded) {
    const last = forwarded.split(",").at(-1)?.trim();
    if (last) return last.slice(0, 64);
  }
  return "unknown";
}
