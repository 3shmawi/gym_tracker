// HTTP layer of owner_api (docs/designs/owner_console.md §4), with its
// dependencies injected so it can be tested without a network or a database.
//
// It checks the origin, the shape of a request and the passkey signature.
// Everything else is decided by the database functions of migrations 0073 to 0076 and 0078.
// `Authorization` is never read: a gym account means nothing here. The only
// thing ever logged is one fixed word.
import {
  generateAuthenticationOptions,
  generateRegistrationOptions,
  verifyAuthenticationResponse,
  verifyRegistrationResponse,
} from "@simplewebauthn/server";
import { readJsonBody } from "../_shared/read_json_body.ts";
import { mailText } from "./mail.ts";
import {
  type Assertion,
  clientIp,
  fromBase64url,
  fromHex,
  hasExactKeys,
  knownTransports,
  MAX_BODY_BYTES,
  MAX_NOTE_BODY_BYTES,
  normalizeCode,
  parseAssertion,
  parseAttestation,
  parseLabel,
  SESSION_TOKEN,
  toBase64url,
  toHex,
  UUID,
} from "./validate.ts";

export const ORIGIN = "https://azm-owner.pages.dev";
export const RP_ID = "azm-owner.pages.dev";
const RP_NAME = "Azm Owner";
/** The token is at least this long, or the admin route does not exist. */
const ADMIN_TOKEN_MIN = 32;

export type Deps = {
  /** The kill switch: off, and no route exists. */
  enabled(): boolean;
  adminToken(): string | undefined;
  /** A database function with the secret key; throws on any error. */
  rpc(name: string, args: Record<string, unknown>): Promise<unknown>;
  /** Null when sent, else a word for `owner_console_mail_done`. */
  sendMail(
    mail: { to: string; subject: string; text: string },
  ): Promise<string | null>;
  mailReady(): boolean;
  /** Keeps the function alive for work that runs after the answer. */
  waitUntil?(work: Promise<unknown>): void;
  now(): number;
  randomBytes(n: number): Uint8Array<ArrayBuffer>;
};

type LogWord =
  | "ok"
  | "refused"
  | "throttled"
  | "invalid"
  | "no_session"
  | "blocked"
  | "error"
  | "mail_failed";

const HEADERS = {
  "content-type": "application/json",
  "cache-control": "no-store",
  "x-content-type-options": "nosniff",
};

function log(word: LogWord) {
  console.log(word);
}

function json(
  body: unknown,
  status: number,
  extra: Record<string, string> = {},
) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...HEADERS, ...extra },
  });
}

function success(data: Record<string, unknown> = {}) {
  log("ok");
  return json({ ok: true, ...data }, 200);
}

function failure(
  word: LogWord,
  error: string,
  status: number,
  extra: Record<string, string> = {},
) {
  log(word);
  return json({ ok: false, error }, status, extra);
}

const invalid = () => failure("invalid", "invalid", 400);
const serverError = () => failure("error", "error", 500);

export function notFound(): Response {
  return json({ ok: false, error: "not_found" }, 404);
}

/** The database's refusals: status, log word, error word when it differs. */
const REFUSALS: Record<string, [number, LogWord, string?]> = {
  throttled: [429, "throttled"],
  no_session: [401, "no_session"],
  refused: [401, "refused"],
  not_confirmed: [403, "refused"],
  blocked: [403, "blocked"],
  second_passkey: [403, "refused"],
  same_passkey: [409, "refused"],
  too_many: [409, "refused"],
  last_two: [409, "refused"],
  not_found: [404, "refused", "passkey_not_found"],
  gym_not_found: [404, "refused"],
  note_changed: [409, "refused"],
  invalid_note: [400, "invalid"],
  terms_not_ready: [409, "refused"],
  invalid_place: [400, "invalid"],
  already_coach: [409, "refused"],
  place_exists: [409, "refused"],
  no_invite: [409, "refused"],
};

function refusal(status: string): Response {
  if (!Object.hasOwn(REFUSALS, status)) return serverError();
  const [code, word, error] = REFUSALS[status];
  return failure(
    word,
    error ?? status,
    code,
    code === 429 ? { "retry-after": "3600" } : {},
  );
}

/** A function that answers `{status, ...}`. */
async function call(
  deps: Deps,
  name: string,
  args: Record<string, unknown>,
): Promise<Record<string, unknown> & { status: string }> {
  const data = await deps.rpc(name, args);
  if (
    data === null || typeof data !== "object" ||
    typeof (data as { status?: unknown }).status !== "string"
  ) throw new Error("unexpected answer");
  return data as Record<string, unknown> & { status: string };
}

/** How a `bytea` argument is written for PostgREST. */
const bytea = (bytes: Uint8Array) => `\\x${toHex(bytes)}`;

async function sha256(data: Uint8Array<ArrayBuffer> | string) {
  const bytes = typeof data === "string"
    ? new TextEncoder().encode(data)
    : data;
  return bytea(
    new Uint8Array(await crypto.subtle.digest("SHA-256", bytes)),
  );
}

// ---------------------------------------------------------------------------
// Passkeys

/** Checks the signature. Null when the passkey is unknown or anything about
 * the answer is wrong: the caller records it and can't tell which. */
async function verifyAssertion(deps: Deps, assertion: Assertion) {
  const credentialId = bytea(fromBase64url(assertion.id)!);
  const found = await deps.rpc("owner_console_passkey", {
    p_credential_id: credentialId,
  }) as { public_key?: unknown } | null;
  if (typeof found?.public_key !== "string" || assertion.crossOrigin) {
    return null;
  }
  try {
    const result = await verifyAuthenticationResponse({
      response: assertion.json,
      // The exact string that was signed. That it is one of ours, unused and
      // fresh, the database checks next.
      expectedChallenge: assertion.challenge,
      expectedOrigin: ORIGIN,
      expectedRPID: RP_ID,
      expectedType: "webauthn.get",
      requireUserVerification: true,
      credential: {
        id: assertion.id,
        publicKey: fromHex(found.public_key),
        // The database decides on the counter, under a lock.
        counter: 0,
      },
    });
    if (!result.verified) return null;
    return {
      credentialId,
      count: result.authenticationInfo.newCounter,
      backedUp: result.authenticationInfo.credentialBackedUp,
    };
  } catch {
    return null;
  }
}

/** The passkey asked for again, for one action inside a session. */
async function confirmation(
  deps: Deps,
  assertion: Assertion,
  ip: string,
  token: string,
) {
  const challengeHash = await sha256(assertion.challengeBytes);
  const verified = await verifyAssertion(deps, assertion);
  if (verified === null) {
    await deps.rpc("owner_console_failure", {
      p_kind: "session",
      p_ip: ip,
      p_challenge_hash: challengeHash,
      p_token_hash: token,
    });
    return null;
  }
  return {
    p_confirm_hash: challengeHash,
    p_credential_id: verified.credentialId,
    p_sign_count: verified.count,
  };
}

const notConfirmed = () => refusal("not_confirmed");

function requestOptions(
  challenge: Uint8Array<ArrayBuffer>,
  allow?: { id: string; transports: ReturnType<typeof knownTransports> }[],
) {
  return generateAuthenticationOptions({
    rpID: RP_ID,
    challenge,
    userVerification: "required",
    timeout: 120_000,
    allowCredentials: allow,
  });
}

function creationOptions(
  deps: Deps,
  challenge: Uint8Array<ArrayBuffer>,
  exclude: unknown,
) {
  if (!Array.isArray(exclude)) throw new Error("unexpected answer");
  // The date tells old and new passkeys apart in the device's list.
  const userName = `Azm owner ${
    new Date(deps.now()).toISOString().slice(0, 10)
  }`;
  return generateRegistrationOptions({
    rpName: RP_NAME,
    rpID: RP_ID,
    userName,
    userDisplayName: userName,
    // New every time: the same user id would make a device overwrite its old
    // passkey, and an unfinished recovery must leave the old ones working.
    userID: deps.randomBytes(32),
    challenge,
    timeout: 300_000,
    attestationType: "none",
    authenticatorSelection: {
      residentKey: "required",
      userVerification: "required",
    },
    excludeCredentials: exclude.map((hex) => ({
      id: toBase64url(fromHex(String(hex))),
    })),
  });
}

// ---------------------------------------------------------------------------
// Routes

type Context = {
  deps: Deps;
  body: Record<string, unknown>;
  ip: string;
  /** SHA-256 of the session token; empty on the routes without one. */
  token: string;
};

type Route = {
  keys: readonly string[];
  session?: true;
  /** Checks a signature: the session is looked up first, so that a made-up
   * token always gets the same answer and costs no signature check. */
  signed?: true;
  /** May have queued an email. */
  mails?: true;
  /** A larger body than the others may send. */
  maxBytes?: number;
  run(context: Context): Promise<Response>;
};

async function newSessionToken(deps: Deps) {
  const token = toBase64url(deps.randomBytes(32));
  return { token, hash: await sha256(token) };
}

const signInOptions: Route = {
  keys: [],
  async run({ deps, ip }) {
    const challenge = deps.randomBytes(32);
    const result = await call(deps, "owner_console_sign_in_challenge", {
      p_challenge_hash: await sha256(challenge),
      p_ip: ip,
    });
    if (result.status !== "ok") return refusal(result.status);
    return success({ options: await requestOptions(challenge) });
  },
};

const signIn: Route = {
  keys: ["response"],
  mails: true,
  async run({ deps, body, ip }) {
    const assertion = parseAssertion(body.response);
    if (assertion === null) return invalid();
    const challengeHash = await sha256(assertion.challengeBytes);
    const verified = await verifyAssertion(deps, assertion);
    if (verified === null) {
      await deps.rpc("owner_console_failure", {
        p_kind: "sign_in",
        p_ip: ip,
        p_challenge_hash: challengeHash,
      });
      return refusal("refused");
    }
    const session = await newSessionToken(deps);
    const result = await call(deps, "owner_console_sign_in", {
      p_challenge_hash: challengeHash,
      p_credential_id: verified.credentialId,
      p_sign_count: verified.count,
      p_backed_up: verified.backedUp,
      p_token_hash: session.hash,
      p_ip: ip,
    });
    if (result.status !== "ok") return refusal(result.status);
    return success({ token: session.token });
  },
};

const redeem: Route = {
  keys: ["code"],
  mails: true,
  async run({ deps, body, ip }) {
    if (typeof body.code !== "string") return invalid();
    const code = normalizeCode(body.code);
    if (code === null) {
      await deps.rpc("owner_console_failure", { p_kind: "code", p_ip: ip });
      return refusal("refused");
    }
    const session = await newSessionToken(deps);
    const result = await call(deps, "owner_console_redeem", {
      p_code_hash: await sha256(code),
      p_token_hash: session.hash,
      p_ip: ip,
    });
    if (result.status !== "ok") return refusal(result.status);
    return success({
      token: session.token,
      recovery: result.recovery === true,
    });
  },
};

const registerOptions: Route = {
  keys: [],
  session: true,
  async run({ deps, ip, token }) {
    const challenge = deps.randomBytes(32);
    const result = await call(deps, "owner_console_enrol_challenge", {
      p_token_hash: token,
      p_challenge_hash: await sha256(challenge),
      p_ip: ip,
    });
    if (result.status !== "ok") return refusal(result.status);
    return success({
      options: await creationOptions(deps, challenge, result.exclude),
    });
  },
};

const addPasskeyOptions: Route = {
  keys: ["confirm"],
  session: true,
  signed: true,
  async run({ deps, body, ip, token }) {
    const assertion = parseAssertion(body.confirm);
    if (assertion === null) return invalid();
    const confirmed = await confirmation(deps, assertion, ip, token);
    if (confirmed === null) return notConfirmed();
    const challenge = deps.randomBytes(32);
    const result = await call(deps, "owner_console_add_passkey", {
      p_token_hash: token,
      ...confirmed,
      p_challenge_hash: await sha256(challenge),
      p_ip: ip,
    });
    if (result.status !== "ok") return refusal(result.status);
    return success({
      options: await creationOptions(deps, challenge, result.exclude),
    });
  },
};

const register: Route = {
  keys: ["label", "response"],
  session: true,
  signed: true,
  mails: true,
  async run({ deps, body, ip, token }) {
    const label = parseLabel(body.label);
    const attestation = parseAttestation(body.response);
    if (label === null || attestation === null || attestation.crossOrigin) {
      return invalid();
    }
    let info;
    try {
      const result = await verifyRegistrationResponse({
        response: attestation.json,
        expectedChallenge: attestation.challenge,
        expectedOrigin: ORIGIN,
        expectedRPID: RP_ID,
        expectedType: "webauthn.create",
        requireUserVerification: true,
      });
      if (!result.verified) return invalid();
      info = result.registrationInfo;
    } catch {
      return invalid();
    }
    const credentialId = fromBase64url(info.credential.id)!;
    const publicKey = info.credential.publicKey;
    // The table's limits.
    if (
      credentialId.length < 16 || credentialId.length > 1023 ||
      publicKey.length < 32 || publicKey.length > 2048
    ) return invalid();
    const result = await call(deps, "owner_console_register", {
      p_token_hash: token,
      p_challenge_hash: await sha256(attestation.challengeBytes),
      p_credential_id: bytea(credentialId),
      p_public_key: bytea(publicKey),
      p_sign_count: info.credential.counter,
      p_transports: attestation.transports,
      p_backed_up: info.credentialBackedUp,
      p_label: label,
      p_ip: ip,
    });
    if (result.status !== "ok") return refusal(result.status);
    return success({ done: result.done === true });
  },
};

// ---------------------------------------------------------------------------
// A new gym or coach, and its invite

/** Text the database can hold at all; the rest it decides. */
const textField = (v: unknown): v is string =>
  typeof v === "string" && v.isWellFormed() && !v.includes("\0");

type Place = { kind: string; name: string; email: string; days: number };

/** The fields as both sides hash and store them: name trimmed, email trimmed
 * and lower-cased. Null when the types are wrong. */
function parsePlace(p: Record<string, unknown>): Place | null {
  const { kind, name, email, trial_days: days } = p;
  if (
    (kind !== "gym" && kind !== "coach") || !textField(name) ||
    !textField(email) || !Number.isInteger(days) || Number(days) < 0 ||
    Number(days) > 2147483647
  ) return null;
  return {
    kind,
    name: name.trim(),
    email: email.trim().toLowerCase(),
    days: Number(days),
  };
}

function parseResend(p: Record<string, unknown>) {
  const { gym_id: id, email } = p;
  if (
    typeof id !== "string" || !UUID.test(id) ||
    (email !== null && !textField(email))
  ) return null;
  return { id, email: email === null ? null : email.trim().toLowerCase() };
}

/** Hex SHA-256 of the fields joined by newlines. The database computes the same
 * from its own arguments, so the audit log never holds an email. */
async function form(...fields: string[]) {
  const bytes = new TextEncoder().encode(fields.join("\n"));
  return toHex(new Uint8Array(await crypto.subtle.digest("SHA-256", bytes)));
}

/** The actions that ask for the passkey again. Each reads its exact parameters
 * and answers with what the database stores; null when they are wrong. */
const ACTIONS: Record<
  string,
  (params: unknown) => Promise<Record<string, unknown> | null>
> = {
  add_passkey: (p) => Promise.resolve(hasExactKeys(p, []) ? p : null),
  revoke_passkey: (p) =>
    Promise.resolve(
      hasExactKeys(p, ["passkey_id"]) && typeof p.passkey_id === "string" &&
        UUID.test(p.passkey_id)
        ? p
        : null,
    ),
  sign_out_everywhere: (p) => Promise.resolve(hasExactKeys(p, []) ? p : null),
  add_place: async (p) => {
    const place = hasExactKeys(p, ["kind", "name", "email", "trial_days"])
      ? parsePlace(p)
      : null;
    if (place === null) return null;
    const { kind, name, email, days } = place;
    return { kind, form: await form(kind, name, email, String(days)) };
  },
  resend_invite: async (p) => {
    const resend = hasExactKeys(p, ["gym_id", "email"]) ? parseResend(p) : null;
    if (resend === null) return null;
    return {
      gym_id: resend.id,
      form: await form(resend.id, resend.email ?? ""),
    };
  },
};

const confirmOptions: Route = {
  keys: ["action", "params"],
  session: true,
  async run({ deps, body, ip, token }) {
    const { action } = body;
    if (typeof action !== "string" || !Object.hasOwn(ACTIONS, action)) {
      return invalid();
    }
    const params = await ACTIONS[action](body.params);
    if (params === null) return invalid();
    const challenge = deps.randomBytes(32);
    const result = await call(deps, "owner_console_confirm_challenge", {
      p_token_hash: token,
      p_challenge_hash: await sha256(challenge),
      p_action: action,
      p_params: params,
      p_ip: ip,
    });
    if (result.status !== "ok") return refusal(result.status);
    if (!Array.isArray(result.allow)) return serverError();
    const allow = result.allow.map((k) => ({
      id: toBase64url(fromHex(String(k.id))),
      transports: knownTransports(k.transports),
    }));
    return success({ options: await requestOptions(challenge, allow) });
  },
};

const revokePasskey: Route = {
  keys: ["passkey_id", "confirm"],
  session: true,
  signed: true,
  mails: true,
  async run({ deps, body, ip, token }) {
    const id = body.passkey_id;
    const assertion = parseAssertion(body.confirm);
    if (typeof id !== "string" || !UUID.test(id) || assertion === null) {
      return invalid();
    }
    const confirmed = await confirmation(deps, assertion, ip, token);
    if (confirmed === null) return notConfirmed();
    const result = await call(deps, "owner_console_revoke_passkey", {
      p_token_hash: token,
      p_passkey_id: id,
      ...confirmed,
      p_ip: ip,
    });
    return result.status === "ok" ? success() : refusal(result.status);
  },
};

const signOutEverywhere: Route = {
  keys: ["confirm"],
  session: true,
  signed: true,
  mails: true,
  async run({ deps, body, ip, token }) {
    const assertion = parseAssertion(body.confirm);
    if (assertion === null) return invalid();
    const confirmed = await confirmation(deps, assertion, ip, token);
    if (confirmed === null) return notConfirmed();
    const result = await call(deps, "owner_console_sign_out_everywhere", {
      p_token_hash: token,
      ...confirmed,
      p_ip: ip,
    });
    return result.status === "ok" ? success() : refusal(result.status);
  },
};

const signOut: Route = {
  keys: [],
  session: true,
  async run({ deps, ip, token }) {
    const result = await call(deps, "owner_console_sign_out", {
      p_token_hash: token,
      p_ip: ip,
    });
    return result.status === "ok" ? success() : refusal(result.status);
  },
};

const security: Route = {
  keys: [],
  session: true,
  async run({ deps, ip, token }) {
    const { status, ...data } = await call(deps, "owner_console_security", {
      p_token_hash: token,
      p_ip: ip,
    });
    return status === "ok" ? success(data) : refusal(status);
  },
};

const audit: Route = {
  keys: ["before", "problems"],
  session: true,
  async run({ deps, body, ip, token }) {
    const { before, problems } = body;
    if (
      before !== null && !(Number.isSafeInteger(before) && Number(before) > 0)
    ) return invalid();
    if (typeof problems !== "boolean") return invalid();
    const { status, ...data } = await call(deps, "owner_console_audit", {
      p_token_hash: token,
      p_before: before,
      p_problems: problems,
      p_ip: ip,
    });
    return status === "ok" ? success(data) : refusal(status);
  },
};

const gyms: Route = {
  keys: [],
  session: true,
  async run({ deps, ip, token }) {
    const { status, ...data } = await call(deps, "owner_console_gyms", {
      p_token_hash: token,
      p_ip: ip,
    });
    return status === "ok" ? success(data) : refusal(status);
  },
};

const gym: Route = {
  keys: ["gym_id"],
  session: true,
  async run({ deps, body, ip, token }) {
    const id = body.gym_id;
    if (typeof id !== "string" || !UUID.test(id)) return invalid();
    const { status, ...data } = await call(deps, "owner_console_gym", {
      p_token_hash: token,
      p_gym: id,
      p_ip: ip,
    });
    return status === "ok" ? success(data) : refusal(status);
  },
};

const saveNote: Route = {
  keys: ["gym_id", "body", "version"],
  session: true,
  maxBytes: MAX_NOTE_BODY_BYTES,
  async run({ deps, body, ip, token }) {
    const { gym_id: id, body: note, version } = body;
    if (
      typeof id !== "string" || !UUID.test(id) ||
      // Text the database can't hold at all; the rest it decides.
      typeof note !== "string" || !note.isWellFormed() || note.includes("\0") ||
      !Number.isInteger(version) || Number(version) < 0 ||
      Number(version) > 2147483647
    ) return invalid();
    const { status, ...data } = await call(deps, "owner_console_save_note", {
      p_token_hash: token,
      p_gym: id,
      p_body: note,
      p_version: version,
      p_ip: ip,
    });
    return status === "ok" ? success(data) : refusal(status);
  },
};

const addPlace: Route = {
  keys: ["kind", "name", "email", "trial_days", "confirm"],
  session: true,
  signed: true,
  async run({ deps, body, ip, token }) {
    const place = parsePlace(body);
    const assertion = parseAssertion(body.confirm);
    if (place === null || assertion === null) return invalid();
    const confirmed = await confirmation(deps, assertion, ip, token);
    if (confirmed === null) return notConfirmed();
    const { status, ...data } = await call(deps, "owner_console_add_place", {
      p_token_hash: token,
      p_kind: place.kind,
      p_name: place.name,
      p_email: place.email,
      p_trial_days: place.days,
      ...confirmed,
      p_ip: ip,
    });
    return status === "ok" ? success(data) : refusal(status);
  },
};

const resendInvite: Route = {
  keys: ["gym_id", "email", "confirm"],
  session: true,
  signed: true,
  async run({ deps, body, ip, token }) {
    const resend = parseResend(body);
    const assertion = parseAssertion(body.confirm);
    if (resend === null || assertion === null) return invalid();
    const confirmed = await confirmation(deps, assertion, ip, token);
    if (confirmed === null) return notConfirmed();
    const { status, ...data } = await call(
      deps,
      "owner_console_resend_invite",
      {
        p_token_hash: token,
        p_gym: resend.id,
        p_email: resend.email,
        ...confirmed,
        p_ip: ip,
      },
    );
    return status === "ok" ? success(data) : refusal(status);
  },
};

const ROUTES: Record<string, Route> = {
  sign_in_options: signInOptions,
  sign_in: signIn,
  redeem,
  register_options: registerOptions,
  add_passkey_options: addPasskeyOptions,
  register,
  confirm_options: confirmOptions,
  revoke_passkey: revokePasskey,
  sign_out_everywhere: signOutEverywhere,
  sign_out: signOut,
  security,
  audit,
  gyms,
  gym,
  save_note: saveNote,
  add_place: addPlace,
  resend_invite: resendInvite,
};

export const ROUTE_NAMES = Object.keys(ROUTES);

// ---------------------------------------------------------------------------
// Emails

/** Sends what is due. Throws only when nothing could be claimed. */
async function drainMail(deps: Deps) {
  const rows = await deps.rpc("owner_console_mail_claim", {});
  if (!Array.isArray(rows)) throw new Error("unexpected answer");
  let sent = 0;
  let failed = 0;
  for (const row of rows) {
    let error: string | null;
    try {
      const mail = mailText(row.kind, row.data ?? {}, row.created_at);
      error = await deps.sendMail({ to: row.email, ...mail });
    } catch {
      error = "network";
    }
    if (error === null) sent++;
    else {
      failed++;
      log("mail_failed");
    }
    try {
      await deps.rpc("owner_console_mail_done", {
        p_id: row.id,
        p_error: error,
      });
    } catch {
      // It is tried again later.
      log("error");
    }
  }
  return { sent, failed };
}

/** After the answer is decided; a mail failure never changes it. */
function drainLater(deps: Deps) {
  if (!deps.mailReady()) return;
  const work = drainMail(deps).catch(() => log("mail_failed"));
  deps.waitUntil?.(work);
}

/** Compares two secrets without leaking where they differ: both are hashed to
 * equal length first. */
async function sameSecret(given: string, expected: string): Promise<boolean> {
  const enc = new TextEncoder();
  const [a, b] = await Promise.all([
    crypto.subtle.digest("SHA-256", enc.encode(given)),
    crypto.subtle.digest("SHA-256", enc.encode(expected)),
  ]);
  const x = new Uint8Array(a);
  const y = new Uint8Array(b);
  let diff = 0;
  for (let i = 0; i < x.length; i++) diff |= x[i] ^ y[i];
  return diff === 0;
}

/** The hourly workflow (owner-mail.yml): the daily email and the retries. */
async function adminMail(req: Request, deps: Deps): Promise<Response> {
  const token = deps.adminToken();
  if (
    req.method !== "POST" || token === undefined ||
    token.length < ADMIN_TOKEN_MIN ||
    !(await sameSecret(req.headers.get("x-desk-admin") ?? "", token))
  ) return notFound();
  try {
    // The alerts still go out when the daily email can't be made.
    let prepared = true;
    try {
      await deps.rpc("owner_console_mail_prepare", {});
    } catch {
      prepared = false;
    }
    if (!deps.mailReady()) {
      return success({ sent: 0, failed: 0, mail: "not_configured" });
    }
    const counts = await drainMail(deps);
    return prepared ? success({ ...counts, mail: "ready" }) : serverError();
  } catch {
    return serverError();
  }
}

// ---------------------------------------------------------------------------

async function browserRoute(
  req: Request,
  name: string,
  deps: Deps,
): Promise<Response> {
  if (!Object.hasOwn(ROUTES, name)) return notFound();
  const route = ROUTES[name];
  if (req.method !== "POST") {
    return json({ ok: false, error: "method_not_allowed" }, 405, {
      allow: "POST",
    });
  }
  const type = (req.headers.get("content-type") ?? "").toLowerCase();
  if (type.split(";")[0].trim() !== "application/json") {
    return json({ ok: false, error: "unsupported_media_type" }, 415);
  }
  // Size cap first, before any database work.
  const body = await readJsonBody(req, route.maxBytes ?? MAX_BODY_BYTES);
  if (!body.ok || !hasExactKeys(body.value, route.keys)) return invalid();

  let token = "";
  if (route.session) {
    const given = req.headers.get("x-owner-session") ?? "";
    if (!SESSION_TOKEN.test(given)) return refusal("no_session");
    token = await sha256(given);
  }

  let response: Response;
  try {
    const ip = clientIp(req.headers);
    if (route.signed) {
      const session = await call(deps, "owner_console_session", {
        p_token_hash: token,
        p_ip: ip,
      });
      if (session.status !== "ok") return refusal(session.status);
    }
    response = await route.run({ deps, body: body.value, ip, token });
  } catch {
    response = serverError();
  }
  if (route.mails) drainLater(deps);
  return response;
}

export async function handleOwner(req: Request, deps: Deps): Promise<Response> {
  if (!deps.enabled()) return notFound();
  const name = new URL(req.url).pathname.split("/").at(-1) ?? "";
  if (name === "admin_mail") return adminMail(req, deps);

  // Only the console's own page: not the gym dashboard, not a preview.
  if (req.headers.get("origin") !== ORIGIN) {
    return failure("refused", "forbidden_origin", 403);
  }
  const cors = { "access-control-allow-origin": ORIGIN, vary: "origin" };
  if (req.method === "OPTIONS") {
    return new Response(null, {
      status: 204,
      headers: {
        ...cors,
        "access-control-allow-methods": "POST, OPTIONS",
        "access-control-allow-headers": "content-type, x-owner-session, apikey",
        "access-control-max-age": "600",
      },
    });
  }
  const response = await browserRoute(req, name, deps);
  for (const [key, value] of Object.entries(cors)) {
    response.headers.set(key, value);
  }
  return response;
}
