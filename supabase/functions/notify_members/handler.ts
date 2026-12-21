// HTTP layer of notify_members: the gym owner's dashboard calls it right after
// sending an announcement, and it sends the push notifications to the members'
// phones (drain.ts). Dependencies are injected so it can be tested without a
// network or a database.
//
// The caller proves who they are with their own JWT (verify_jwt = true, checked
// again here); the body is exactly `{ "announcement_id": "<uuid>" }` (sent right
// after the owner sends news), exactly `{ "request_id": "<uuid>" }` (sent right
// after the owner decides a member request) or exactly
// `{ "coach_request_id": "<uuid>" }` (sent right after a coach accepts a client) or exactly
// `{ "coach_message_id": "<uuid>" }` (sent right after a coach sends a message to a client),
// and only the OWNER of that gym or coaching space (a permanent session) is accepted: anyone else, and an unknown id, get the same
// 403. Either way the drain sends everything that is waiting.
//
// `{ "message_id": "<uuid>" }` is sent by the phone app right after a coaching message is sent.
// It is accepted from the message's own sender only (anonymous guest sessions included, for
// this kind only): the client of its thread, or the active owner of its coaching space for a
// coach-sent one; the message must be undeleted and recent. A client's message drains the
// coach's Web Push (`drainWebPush`), a coach's message drains the phone push (`drain`). The answer is 202 at once; the
// sending runs after it (`waitUntil`). Without the secret FCM_SERVICE_ACCOUNT
// the answer is 200 `{ok:true, push:"off"}` and nothing is claimed.
//
// It never logs an id, a token, a text or a key: only a fixed word.
import { MAX_BODY_BYTES, readJsonBody } from "../_shared/read_json_body.ts";
import { isTestBody, testRequestOf } from "./test_send.ts";

/** A test send carries a title and a message, so its body may be bigger (3 bytes a letter, escapes up to 6). */
export const MAX_TEST_BODY_BYTES = 4096;

export type Caller = {
  userId: string;
  /** The session is a guest (anonymous) one: it can never own a gym. */
  anonymous: boolean;
};

export type Deps = {
  /** Verifies the JWT; null when the caller is not a signed-in user. */
  authenticate(req: Request): Promise<Caller | null>;
  /** Whether [userId] is the active owner of the gym of this announcement. */
  ownsAnnouncement(userId: string, announcementId: string): Promise<boolean>;
  /** Whether [userId] is the active owner of the gym of this member request. */
  ownsRequest?(userId: string, requestId: string): Promise<boolean>;
  /** Whether [userId] is the active owner of the coaching space of this join request. */
  ownsCoachRequest?(userId: string, requestId: string): Promise<boolean>;
  /** Whether [userId] is the active owner of the coaching space of this coach message (sender coach, not deleted). */
  ownsCoachMessage?(userId: string, messageId: string): Promise<boolean>;
  /** Who sent this message, when the caller ([userId]) is its sender: "client" when the
   * caller is the client of its thread, "coach" when the caller is the active owner of its
   * coaching space and the coach sent it; null otherwise (unknown, deleted, older than
   * 10 minutes, or someone else's). */
  sentMessage?(
    userId: string,
    messageId: string,
  ): Promise<"client" | "coach" | null>;
  /** Whether VAPID_PRIVATE_KEY and VAPID_SUBJECT are set (Web Push to the coach). */
  webPushConfigured?(): boolean;
  /** Sends the waiting gym alerts with Web Push (desk_api/push.ts drainPush). Counts only, may throw. */
  drainWebPush?(): Promise<unknown>;
  /** Whether the secret FCM_SERVICE_ACCOUNT is set. */
  configured(): boolean;
  /** Sends what is waiting (drain.ts); answers counts only, may throw. */
  drain(): Promise<unknown>;
  /** `EdgeRuntime.waitUntil` when the runtime has it. */
  waitUntil?(work: Promise<unknown>): void;
  /** public.announce_test_tokens: the owner check, the throttle and the owner's own tokens. */
  testTokens?(userId: string, gymId: string): Promise<TestTokens>;
  /** Sends the test to the owner's own phones; counts only, may throw. */
  sendTest?(
    gym: { id: string; name: string },
    title: string,
    body: string,
    tokens: unknown,
  ): Promise<{ devices: number; sent: number }>;
};

export type TestTokens =
  | { result: "ok"; tokens: unknown; gymName: string }
  | { result: "forbidden" }
  | { result: "throttled"; retryAt: string }
  | { result: "no_devices" };

const HEADERS = {
  "content-type": "application/json",
  "cache-control": "no-store",
  "x-content-type-options": "nosniff",
};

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

function fail(
  error: string,
  status: number,
  extra: Record<string, string> = {},
) {
  return json({ ok: false, error }, status, extra);
}

/**
 * The owner web calls this function from the browser (supabase-js
 * `functions.invoke`), so it needs CORS: without it the browser blocks the
 * call and the news waits for the slow `admin_push` sweep. Only the owner
 * web's own origin is allowed.
 */
export const ALLOWED_ORIGINS: readonly string[] = [
  "https://azmm-dash.pages.dev",
];

/** The headers supabase-js sends with `functions.invoke`. */
const ALLOWED_HEADERS =
  "authorization, apikey, x-client-info, content-type, x-region";

function corsFor(origin: string | null): Record<string, string> {
  if (origin === null || !ALLOWED_ORIGINS.includes(origin)) return {};
  return { "access-control-allow-origin": origin, vary: "origin" };
}

/** The answer to a CORS preflight: 204 for the owner web, 403 otherwise. */
export function preflight(origin: string | null): Response {
  const cors = corsFor(origin);
  if (cors["access-control-allow-origin"] === undefined) {
    return fail("forbidden_origin", 403);
  }
  return new Response(null, {
    status: 204,
    headers: {
      ...cors,
      "access-control-allow-methods": "POST, OPTIONS",
      "access-control-allow-headers": ALLOWED_HEADERS,
      "access-control-max-age": "600",
    },
  });
}

/** [res] with the CORS headers for [origin] (none for another origin). */
export function withCors(res: Response, origin: string | null): Response {
  const cors = corsFor(origin);
  if (cors["access-control-allow-origin"] === undefined) return res;
  const headers = new Headers(res.headers);
  for (const [key, value] of Object.entries(cors)) headers.set(key, value);
  return new Response(res.body, { status: res.status, headers });
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

/** The body must be exactly `{ announcement_id: <uuid> }`; returns the id. */
export function announcementIdOf(body: unknown): string | null {
  if (body === null || typeof body !== "object" || Array.isArray(body)) {
    return null;
  }
  const keys = Object.keys(body);
  if (keys.length !== 1 || keys[0] !== "announcement_id") return null;
  const id = (body as Record<string, unknown>).announcement_id;
  return typeof id === "string" && UUID.test(id) ? id : null;
}

/** The body must be exactly `{ request_id: <uuid> }`; returns the id. */
export function requestIdOf(body: unknown): string | null {
  if (body === null || typeof body !== "object" || Array.isArray(body)) {
    return null;
  }
  const keys = Object.keys(body);
  if (keys.length !== 1 || keys[0] !== "request_id") return null;
  const id = (body as Record<string, unknown>).request_id;
  return typeof id === "string" && UUID.test(id) ? id : null;
}

/** The body must be exactly `{ coach_request_id: <uuid> }`; returns the id. */
export function coachRequestIdOf(body: unknown): string | null {
  if (body === null || typeof body !== "object" || Array.isArray(body)) {
    return null;
  }
  const keys = Object.keys(body);
  if (keys.length !== 1 || keys[0] !== "coach_request_id") return null;
  const id = (body as Record<string, unknown>).coach_request_id;
  return typeof id === "string" && UUID.test(id) ? id : null;
}

/** The body must be exactly `{ coach_message_id: <uuid> }`; returns the id. */
export function coachMessageIdOf(body: unknown): string | null {
  if (body === null || typeof body !== "object" || Array.isArray(body)) {
    return null;
  }
  const keys = Object.keys(body);
  if (keys.length !== 1 || keys[0] !== "coach_message_id") return null;
  const id = (body as Record<string, unknown>).coach_message_id;
  return typeof id === "string" && UUID.test(id) ? id : null;
}

/** The body must be exactly `{ message_id: <uuid> }`; returns the id. */
export function messageIdOf(body: unknown): string | null {
  if (body === null || typeof body !== "object" || Array.isArray(body)) {
    return null;
  }
  const keys = Object.keys(body);
  if (keys.length !== 1 || keys[0] !== "message_id") return null;
  const id = (body as Record<string, unknown>).message_id;
  return typeof id === "string" && UUID.test(id) ? id : null;
}

/** Runs [work] after the answer (`waitUntil`), or awaits it; a throw logs only [failWord]. */
async function runAfter(
  work: () => Promise<unknown>,
  failWord: string,
  deps: Deps,
): Promise<void> {
  const running = (async () => {
    try {
      await work();
    } catch {
      console.error(failWord);
    }
  })();
  if (deps.waitUntil !== undefined) {
    try {
      deps.waitUntil(running);
    } catch {
      // The runtime refused: the work still runs, just not tracked.
    }
  } else {
    await running;
  }
}

export async function handleNotify(
  req: Request,
  deps: Deps,
): Promise<Response> {
  if (req.method !== "POST") {
    return fail("method_not_allowed", 405, { allow: "POST, OPTIONS" });
  }
  if (
    !(req.headers.get("content-type") ?? "").toLowerCase().startsWith(
      "application/json",
    )
  ) {
    return fail("unsupported_media_type", 415);
  }

  const caller = await deps.authenticate(req);
  if (caller === null) return fail("unauthorized", 401);

  const body = await readJsonBody(req, MAX_TEST_BODY_BYTES);
  if (!body.ok) {
    return body.reason === "too_large"
      ? fail("payload_too_large", 413)
      : fail("invalid_request", 400);
  }
  if (isTestBody(body.value)) return await handleTest(body.value, caller, deps);
  // Every other shape is tiny: its limit stays the old one.
  if (
    new TextEncoder().encode(JSON.stringify(body.value)).length > MAX_BODY_BYTES
  ) {
    return fail("payload_too_large", 413);
  }
  const announcementId = announcementIdOf(body.value);
  const requestId = announcementId === null ? requestIdOf(body.value) : null;
  const coachRequestId = announcementId === null && requestId === null
    ? coachRequestIdOf(body.value)
    : null;
  const coachMessageId =
    announcementId === null && requestId === null && coachRequestId === null
      ? coachMessageIdOf(body.value)
      : null;
  const messageId = announcementId === null && requestId === null &&
      coachRequestId === null && coachMessageId === null
    ? messageIdOf(body.value)
    : null;
  if (
    announcementId === null && requestId === null && coachRequestId === null &&
    coachMessageId === null && messageId === null
  ) {
    return fail("invalid_request", 400);
  }
  if (messageId !== null) {
    return await handleSentMessage(messageId, caller, deps);
  }
  if (requestId !== null && deps.ownsRequest === undefined) {
    return fail("invalid_request", 400);
  }
  if (coachRequestId !== null && deps.ownsCoachRequest === undefined) {
    return fail("invalid_request", 400);
  }
  if (coachMessageId !== null && deps.ownsCoachMessage === undefined) {
    return fail("invalid_request", 400);
  }

  let owns = false;
  if (!caller.anonymous) {
    try {
      owns = announcementId !== null
        ? await deps.ownsAnnouncement(caller.userId, announcementId)
        : requestId !== null
        ? await deps.ownsRequest!(caller.userId, requestId)
        : coachRequestId !== null
        ? await deps.ownsCoachRequest!(caller.userId, coachRequestId)
        : await deps.ownsCoachMessage!(caller.userId, coachMessageId!);
    } catch {
      console.error("notify_members: owner check failed");
      return fail("server_error", 500);
    }
  }
  if (!owns) return fail("forbidden", 403);

  if (!deps.configured()) return json({ ok: true, push: "off" }, 200);

  await runAfter(() => deps.drain(), "notify_members: drain failed", deps);
  return json({ ok: true }, 202);
}

/** `{ message_id }`: the sender of a coaching message asks for its push at once. */
async function handleSentMessage(
  messageId: string,
  caller: Caller,
  deps: Deps,
): Promise<Response> {
  if (deps.sentMessage === undefined) return fail("invalid_request", 400);
  let sender: "client" | "coach" | null;
  try {
    sender = await deps.sentMessage(caller.userId, messageId);
  } catch {
    console.error("notify_members: sender check failed");
    return fail("server_error", 500);
  }
  if (sender === null) return fail("forbidden", 403);
  if (sender === "coach") {
    if (!deps.configured()) return json({ ok: true, push: "off" }, 200);
    await runAfter(() => deps.drain(), "notify_members: drain failed", deps);
    return json({ ok: true }, 202);
  }
  const drainWebPush = deps.drainWebPush;
  if (deps.webPushConfigured?.() !== true || drainWebPush === undefined) {
    return json({ ok: true, push: "off" }, 200);
  }
  await runAfter(
    () => drainWebPush(),
    "notify_members: web push drain failed",
    deps,
  );
  return json({ ok: true }, 202);
}

/**
 * `{ test: { gym_id, title, body } }`: the owner's test send. Answers 200
 * `{ok:true, devices, sent}` or `{ok:false, error}` with `forbidden` (403), `invalid`
 * (400), `throttled` (+ `retry_at`), `no_devices` and `push_off` (200: they are
 * answers, not failures).
 */
async function handleTest(
  value: unknown,
  caller: Caller,
  deps: Deps,
): Promise<Response> {
  const request = testRequestOf(value);
  if (request === null) return fail("invalid", 400);
  if (
    caller.anonymous || deps.testTokens === undefined ||
    deps.sendTest === undefined
  ) {
    return fail("forbidden", 403);
  }
  if (!deps.configured()) return fail("push_off", 200);
  let tokens: TestTokens;
  try {
    tokens = await deps.testTokens(caller.userId, request.gymId);
  } catch {
    console.error("notify_members: test check failed");
    return fail("server_error", 500);
  }
  switch (tokens.result) {
    case "forbidden":
      return fail("forbidden", 403);
    case "throttled":
      return json(
        { ok: false, error: "throttled", retry_at: tokens.retryAt },
        200,
      );
    case "no_devices":
      return fail("no_devices", 200);
    case "ok":
      break;
  }
  try {
    const done = await deps.sendTest(
      { id: request.gymId, name: tokens.gymName },
      request.title,
      request.body,
      tokens.tokens,
    );
    return json({ ok: true, devices: done.devices, sent: done.sent }, 200);
  } catch {
    console.error("notify_members: test send failed");
    return fail("server_error", 500);
  }
}
