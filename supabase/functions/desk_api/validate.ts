// Pure input checks for desk_api. Everything a caller sends is hostile until
// proven otherwise: types, sizes, extra fields. Nothing here echoes input.

/** `push` may carry 1 MB, every other route 4 KB (docs/designs/gym_desk.md §6.4). */
export const PUSH_MAX_BYTES = 1024 * 1024;
export const SMALL_MAX_BYTES = 4 * 1024;

export const MAX_PUSH_TXS = 500;
export const MAX_TX_OPS = 5000;
export const MAX_SNAPSHOT_BYTES = 50 * 1024 * 1024;
export const MAX_DEVICE_NAME = 80;

export { type BodyResult, readJsonBody } from "../_shared/read_json_body.ts";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const HEX64 = /^[0-9a-f]{64}$/;
const KEY = /^[A-Za-z0-9_-]{43}$/;

type Parsed<T> = { ok: true; value: T } | { ok: false };
const BAD = { ok: false } as const;

function isRecord(v: unknown): v is Record<string, unknown> {
  return v !== null && typeof v === "object" && !Array.isArray(v);
}

const isNat = (v: unknown): v is number =>
  typeof v === "number" && Number.isSafeInteger(v) && v >= 0;

/** `x-desk-key`: 43 base64url characters (32 random bytes), or null. */
export function parseDeskKey(header: string | null): string | null {
  return header !== null && KEY.test(header) ? header : null;
}

/** ` abcd-efgh ` -> `ABCDEFGH`: spaces and dashes removed, upper case,
 * exactly 8 characters. Same normalization as the SQL side. */
export function normalizeCode(raw: unknown): string | null {
  if (typeof raw !== "string" || raw.length > 64) return null;
  const code = raw.replace(/[\s-]/g, "").toUpperCase();
  return code.length === 8 ? code : null;
}

/** The caller's address for throttling (hashed in the database, never
 * logged): Cloudflare's header, else the last hop of x-forwarded-for (the
 * one our own proxy added), like review_sign_in. */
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

export type PairBody = {
  code: string;
  deviceName: string;
  /** SHA-256 hex of the key the desk made itself; null for older desks. */
  keyHash: string | null;
};

/** `{code, device_name, key_hash?}`: the code 8 characters, the name 1-80 once
 * trimmed, the hash (when sent) 64 lower-case hex characters. */
export function parsePairBody(body: unknown): Parsed<PairBody> {
  if (!isRecord(body)) return BAD;
  const code = normalizeCode(body.code);
  if (code === null) return BAD;
  if (typeof body.device_name !== "string") return BAD;
  const deviceName = body.device_name.trim();
  if (deviceName === "" || [...deviceName].length > MAX_DEVICE_NAME) return BAD;
  let keyHash: string | null = null;
  if (body.key_hash !== undefined) {
    if (
      typeof body.key_hash !== "string" || !/^[0-9a-f]{64}$/.test(body.key_hash)
    ) {
      return BAD;
    }
    keyHash = body.key_hash;
  }
  return { ok: true, value: { code, deviceName, keyHash } };
}

export type PushOp = {
  seq: number;
  prev_hash: string;
  hash: string;
  table: string;
  action: string;
  row: unknown;
};
export type PushTx = { tx_id: string; resend: boolean; ops: PushOp[] };
export type PushBody = {
  deskId: string;
  clientTime: number;
  localRestore: { at: number; copy_seq: number } | null;
  txs: PushTx[];
};

/** The push request of §6.5. Tx contents are only typed here; the rules are
 * in _shared/desk/rules.ts. */
export function parsePushBody(body: unknown): Parsed<PushBody> {
  if (!isRecord(body)) return BAD;
  if (typeof body.desk_id !== "string" || !UUID.test(body.desk_id)) return BAD;
  if (!isNat(body.client_time)) return BAD;
  if (
    body.app_version !== undefined &&
    (typeof body.app_version !== "string" || body.app_version.length > 32)
  ) return BAD;

  let localRestore: PushBody["localRestore"] = null;
  if (body.local_restore !== null && body.local_restore !== undefined) {
    const r = body.local_restore;
    if (!isRecord(r) || !isNat(r.at) || !isNat(r.copy_seq)) return BAD;
    localRestore = { at: r.at, copy_seq: r.copy_seq };
  }

  if (!Array.isArray(body.txs) || body.txs.length > MAX_PUSH_TXS) return BAD;
  const txs: PushTx[] = [];
  for (const raw of body.txs as unknown[]) {
    if (!isRecord(raw)) return BAD;
    if (
      typeof raw.tx_id !== "string" || raw.tx_id.length < 1 ||
      raw.tx_id.length > 64
    ) return BAD;
    if (raw.resend !== undefined && typeof raw.resend !== "boolean") return BAD;
    if (
      !Array.isArray(raw.ops) || raw.ops.length < 1 ||
      raw.ops.length > MAX_TX_OPS
    ) return BAD;
    const ops: PushOp[] = [];
    for (const o of raw.ops as unknown[]) {
      if (!isRecord(o)) return BAD;
      if (
        typeof o.seq !== "number" || !Number.isSafeInteger(o.seq) || o.seq < 1
      ) {
        return BAD;
      }
      if (typeof o.prev_hash !== "string" || !HEX64.test(o.prev_hash)) {
        return BAD;
      }
      if (typeof o.hash !== "string" || !HEX64.test(o.hash)) return BAD;
      if (typeof o.table !== "string" || o.table.length > 64) return BAD;
      if (typeof o.action !== "string" || o.action.length > 16) return BAD;
      if (o.row === undefined) return BAD;
      ops.push({
        seq: o.seq,
        prev_hash: o.prev_hash,
        hash: o.hash,
        table: o.table,
        action: o.action,
        row: o.row,
      });
    }
    txs.push({ tx_id: raw.tx_id, resend: raw.resend === true, ops });
  }
  return {
    ok: true,
    value: {
      deskId: body.desk_id,
      clientTime: body.client_time,
      localRestore,
      txs,
    },
  };
}

export type PullBody = {
  deskId: string | null;
  after: number;
  includeOwn: boolean;
  limit: number;
};

/** `{after_server_seq, include_own?, limit?, desk_id?}`. */
export function parsePullBody(body: unknown): Parsed<PullBody> {
  if (!isRecord(body)) return BAD;
  if (!isNat(body.after_server_seq)) return BAD;
  if (body.include_own !== undefined && typeof body.include_own !== "boolean") {
    return BAD;
  }
  let limit = 1000;
  if (body.limit !== undefined) {
    if (
      typeof body.limit !== "number" || !Number.isSafeInteger(body.limit) ||
      body.limit < 1 || body.limit > 1000
    ) return BAD;
    limit = body.limit;
  }
  const deskId = parseOptionalDeskId(body.desk_id);
  if (deskId === false) return BAD;
  return {
    ok: true,
    value: {
      deskId,
      after: body.after_server_seq,
      includeOwn: body.include_own === true,
      limit,
    },
  };
}

/** A route with no input of its own (`status`, `snapshot_get_url`): `{}`,
 * optionally with the desk_id. Returns the desk_id or null. */
export function parseEmptyBody(
  body: unknown,
): Parsed<{ deskId: string | null }> {
  if (!isRecord(body)) return BAD;
  const deskId = parseOptionalDeskId(body.desk_id);
  if (deskId === false) return BAD;
  return { ok: true, value: { deskId } };
}

/** `{bytes}`: 1 byte to 50 MB. */
export function parseSnapshotPutBody(body: unknown): Parsed<{ bytes: number }> {
  if (!isRecord(body)) return BAD;
  const bytes = body.bytes;
  if (
    typeof bytes !== "number" || !Number.isSafeInteger(bytes) || bytes < 1 ||
    bytes > MAX_SNAPSHOT_BYTES
  ) return BAD;
  return { ok: true, value: { bytes } };
}

/** `{photo_id}`: a UUID (lower-cased, so the path is canonical). */
export function parsePhotoBody(body: unknown): Parsed<{ photoId: string }> {
  if (!isRecord(body)) return BAD;
  if (typeof body.photo_id !== "string" || !UUID.test(body.photo_id)) {
    return BAD;
  }
  return { ok: true, value: { photoId: body.photo_id.toLowerCase() } };
}

/** `{customer_id}`: the id of a desk customer (a UUID, as the desk wrote it). */
export function parseLinkCodeBody(
  body: unknown,
): Parsed<{ deskId: string | null; customerId: string }> {
  if (!isRecord(body)) return BAD;
  if (typeof body.customer_id !== "string" || !UUID.test(body.customer_id)) {
    return BAD;
  }
  const deskId = parseOptionalDeskId(body.desk_id);
  if (deskId === false) return BAD;
  return {
    ok: true,
    value: { deskId, customerId: body.customer_id },
  };
}

/** The alphabet of `private.generate_code` (no 0, 1, I, L, O). */
const DOOR_CODE = /^[ABCDEFGHJKMNPQRSTUVWXYZ23456789]{16}$/;

/**
 * `door_code_check`: `{code, desk_id?}`. The code is the 16 characters of the
 * gym's check-in code, trimmed and upper-cased; anything else (wrong type,
 * wrong length or alphabet, the `azm-checkin:` prefix) is a bad request.
 */
export function parseDoorCodeCheckBody(
  body: unknown,
): Parsed<{ deskId: string | null; code: string }> {
  if (!isRecord(body)) return BAD;
  if (typeof body.code !== "string" || body.code.length > 64) return BAD;
  const code = body.code.trim().toUpperCase();
  if (!DOOR_CODE.test(code)) return BAD;
  const deskId = parseOptionalDeskId(body.desk_id);
  if (deskId === false) return BAD;
  return { ok: true, value: { deskId, code } };
}

/** `door_code_rotate`: `{desk_id?}` and nothing else. */
export function parseDoorRotateBody(
  body: unknown,
): Parsed<{ deskId: string | null }> {
  return parseEmptyBody(body);
}

export const REQUEST_DECISIONS = ["accept", "decline", "checking"] as const;
export type RequestDecision = (typeof REQUEST_DECISIONS)[number];
export const REQUEST_FAIL_CODES = [
  "price_changed",
  "package_unavailable",
  "renewed_meanwhile",
  "not_active",
  "freeze_limit",
  "customer_gone",
] as const;
export type RequestFailCode = (typeof REQUEST_FAIL_CODES)[number];
/** The note or reason is cleaned and cut to 200 characters by the database; this only bounds what is sent. */
export const MAX_REQUEST_TEXT = 1000;

export type RequestDecideBody = {
  deskId: string | null;
  requestId: string;
  staffId: string;
  decision: RequestDecision;
  text: string | null;
};

/**
 * `request_decide`: `{request_id, staff_id, decision, text?, desk_id?}` and
 * nothing else. The ids are UUIDs, the decision one of accept / decline /
 * checking, the text a string (or null / left out; the database says whether
 * the decision needs one).
 */
export function parseRequestDecideBody(
  body: unknown,
): Parsed<RequestDecideBody> {
  if (!isRecord(body)) return BAD;
  const allowed = ["request_id", "staff_id", "decision", "text", "desk_id"];
  if (Object.keys(body).some((k) => !allowed.includes(k))) return BAD;
  if (typeof body.request_id !== "string" || !UUID.test(body.request_id)) {
    return BAD;
  }
  if (typeof body.staff_id !== "string" || !UUID.test(body.staff_id)) {
    return BAD;
  }
  if (
    typeof body.decision !== "string" ||
    !(REQUEST_DECISIONS as readonly string[]).includes(body.decision)
  ) return BAD;
  let text: string | null = null;
  if (body.text !== undefined && body.text !== null) {
    if (typeof body.text !== "string" || body.text.length > MAX_REQUEST_TEXT) {
      return BAD;
    }
    text = body.text;
  }
  const deskId = parseOptionalDeskId(body.desk_id);
  if (deskId === false) return BAD;
  return {
    ok: true,
    value: {
      deskId,
      requestId: body.request_id.toLowerCase(),
      staffId: body.staff_id.toLowerCase(),
      decision: body.decision as RequestDecision,
      text,
    },
  };
}

export type RequestFailedBody = {
  deskId: string | null;
  requestId: string;
  code: RequestFailCode;
};

/** `request_failed`: `{request_id, code, desk_id?}` and nothing else; the code is one of the six. */
export function parseRequestFailedBody(
  body: unknown,
): Parsed<RequestFailedBody> {
  if (!isRecord(body)) return BAD;
  if (
    Object.keys(body).some((k) =>
      !["request_id", "code", "desk_id"].includes(k)
    )
  ) {
    return BAD;
  }
  if (typeof body.request_id !== "string" || !UUID.test(body.request_id)) {
    return BAD;
  }
  if (
    typeof body.code !== "string" ||
    !(REQUEST_FAIL_CODES as readonly string[]).includes(body.code)
  ) return BAD;
  const deskId = parseOptionalDeskId(body.desk_id);
  if (deskId === false) return BAD;
  return {
    ok: true,
    value: {
      deskId,
      requestId: body.request_id.toLowerCase(),
      code: body.code as RequestFailCode,
    },
  };
}

function parseOptionalDeskId(v: unknown): string | null | false {
  if (v === undefined || v === null) return null;
  return typeof v === "string" && UUID.test(v) ? v : false;
}

export type UpdateBody = { current: string };

/**
 * `update`: `{current, target, arch}`. `current` is `X.Y.Z` (digits only, at
 * most 32 characters), `target` is `windows`, `arch` is `x86_64`. Anything
 * else is refused. Only `current` is used.
 */
export function parseUpdateBody(body: unknown): Parsed<UpdateBody> {
  if (!isRecord(body)) return BAD;
  const { current, target, arch } = body;
  if (
    typeof current !== "string" || current.length > 32 ||
    !/^\d+\.\d+\.\d+$/.test(current)
  ) return BAD;
  if (target !== "windows" || arch !== "x86_64") return BAD;
  return { ok: true, value: { current } };
}
