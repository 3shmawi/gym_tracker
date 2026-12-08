// Pure input checks for review_sign_in. Everything a caller sends is hostile
// until proven otherwise: types, sizes, extra fields.

/** Longest email (RFC 5321) and longest code we even look at. */
export const MAX_EMAIL = 254;
export const MAX_CODE = 64;

export type ReviewBody =
  | { action: "start"; email: string }
  | { action: "verify"; email: string; code: string };

export type ParseResult =
  | { ok: true; value: ReviewBody }
  | { ok: false };

/** Trimmed, lower-cased, length-capped; anything else -> null. The text is
 * not checked for being an email: a malformed one just is not the review one. */
export function normalizeEmail(raw: unknown): string | null {
  if (typeof raw !== "string" || raw.length > MAX_EMAIL) return null;
  return raw.trim().toLowerCase();
}

/** ` abcd-efgh ijkl ` -> `ABCDEFGHIJKL`. Same normalization as the SQL side
 * (spaces and dashes removed, upper case). Empty after cleaning -> null. */
export function normalizeCode(raw: unknown): string | null {
  if (typeof raw !== "string" || raw.length > MAX_CODE) return null;
  const code = raw.replace(/[\s-]/g, "").toUpperCase();
  return code === "" ? null : code;
}

/** `{action:"start", email}` or `{action:"verify", email, code}`, nothing else. */
export function parseReviewBody(body: unknown): ParseResult {
  if (body === null || typeof body !== "object" || Array.isArray(body)) {
    return { ok: false };
  }
  const record = body as Record<string, unknown>;
  const keys = Object.keys(record);
  const email = normalizeEmail(record.email);
  if (email === null) return { ok: false };

  if (record.action === "start") {
    if (keys.length !== 2) return { ok: false };
    return { ok: true, value: { action: "start", email } };
  }
  if (record.action === "verify") {
    if (keys.length !== 3) return { ok: false };
    const code = normalizeCode(record.code);
    if (code === null) return { ok: false };
    return { ok: true, value: { action: "verify", email, code } };
  }
  return { ok: false };
}

export {
  type BodyResult,
  MAX_BODY_BYTES,
  readJsonBody,
} from "../_shared/read_json_body.ts";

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
