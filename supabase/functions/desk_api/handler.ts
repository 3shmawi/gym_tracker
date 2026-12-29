// HTTP layer of desk_api, with its dependencies injected so it can be tested
// without a network or a database (docs/designs/gym_desk.md §6.2, §6.5,
// Appendix B).
//
// Routes (POST only, the last path segment): pair, push, pull, status,
// snapshot_put_url, snapshot_get_url, photo_put_url, photo_get_url, link_code,
// door_code_check and door_code_rotate (the door check-in QR: docs/designs/desk_door_code.md),
// request_decide and request_failed (member requests: docs/designs/member_requests.md
// R6), update (the desk's update feed: docs/designs/desk_releases.md 6.6).
// Three separate admin routes, `admin_retention` (snapshot and photo retention),
// `admin_reports` (message-report numbers),
// `admin_body_photo_sweep` (removes the body progress photos of people who no
// longer exist, docs/designs/body_progress.md §3.4), `admin_gym_picture_sweep`
// (the gym's own exercise pictures: closed gyms' rows, and Cloudinary files
// with no row, docs/designs/gym_uploaded_pictures.md §6) and `admin_push` (sends the alerts that are waiting with Web Push; also what
// sends `desk_silent` and the other cron-made alerts), are for the scheduled
// workflows only (see `adminRetention` and `adminPush` below).
//
// Auth (every route but `pair`): the header `x-desk-key` holds the desk key
// (43 base64url characters). The database stores only SHA-256 of that text
// (hex). The key and the pairing code are never logged or echoed; the only
// thing logged is one result word.
import { opHash, payloadHash, sha256Hex } from "../_shared/desk/hash.ts";
import { toDelete } from "./retention.ts";
import { type BodySweepStore, sweepBodyPhotos } from "./body_sweep.ts";
import {
  type GymPictureSweepStore,
  sweepGymPictures,
} from "./gym_picture_sweep.ts";
import { validateTx } from "../_shared/desk/rules.ts";
import { decideUpdate, type UpdateFeed } from "./update.ts";
import {
  clientIp,
  parseDeskKey,
  parseDoorCodeCheckBody,
  parseDoorRotateBody,
  parseEmptyBody,
  parseLinkCodeBody,
  parsePairBody,
  parsePhotoBody,
  parsePullBody,
  parsePushBody,
  parseRequestDecideBody,
  parseRequestFailedBody,
  parseSnapshotPutBody,
  parseUpdateBody,
  PUSH_MAX_BYTES,
  readJsonBody,
  type RequestDecision,
  type RequestFailCode,
  SMALL_MAX_BYTES,
} from "./validate.ts";

export type DeskState = "active" | "retired" | "revoked";

export type DeskAuth = {
  desk_id: string;
  gym_id: string;
  status: DeskState;
  retired_at: string | null;
};

export type PairResult = {
  result: string;
  desk_id?: string;
  gym_id?: string;
  gym_name?: string;
  keys?: { key_id: string; key: string }[];
  has_snapshot?: boolean;
};

export type StatusResult = {
  desk_state: string;
  license: string | null;
  cloud_until: string | null;
  needs_full_upload: boolean;
  keys: { key_id: string; key: string }[];
  server_time: number;
  unseen_alerts: number;
};

export type ApplyResult = {
  chain_seq: number;
  results: Record<string, unknown>[];
  /** tx ids of blocked txs that this push released (applied) */
  extra: string[];
};

export type PullResult = { rows: unknown[]; through: number };

export type { ReleaseRow, UpdateFeed, UpdateOffer } from "./update.ts";

export type LinkCodeResult = {
  result: string;
  code?: string;
  expires_at?: string;
};

/** public.desk_checkin_code_check: ok | mismatch | none | not_active | throttled. */
export type DoorCheckResult = { result: string };

/** public.desk_checkin_code_rotate: the new code is in the answer, once. */
export type DoorRotateResult = {
  result: string;
  code?: string;
  rotated_at?: string;
};

/** public.desk_request_decide / desk_request_failed: `{ok:true}` or `{ok:false, error}`. */
export type RequestResult = { ok: boolean; error?: string };

/** The database refused because the desk is no longer allowed (28000). */
export class DeskGoneError extends Error {
  constructor() {
    super("desk gone");
    this.name = "DeskGoneError";
  }
}

export type Deps = {
  now(): number;
  /** 32 random bytes for a new desk key. */
  randomBytes(length: number): Uint8Array;
  /** public.desk_pair */
  pair(input: {
    code: string;
    deviceName: string;
    ip: string;
    keyHash: string;
  }): Promise<PairResult>;
  /** public.desk_auth: null for an unknown key. */
  auth(keyHash: string): Promise<DeskAuth | null>;
  /** public.desk_rate_check: false when over 30 calls a minute. */
  rateCheck(deskId: string): Promise<boolean>;
  /** public.desk_status */
  status(deskId: string): Promise<StatusResult>;
  /** public.desk_apply_batch; throws DeskGoneError when the desk is refused. */
  apply(deskId: string, batch: unknown): Promise<ApplyResult>;
  /** public.desk_pull */
  pull(
    deskId: string,
    input: { after: number; includeOwn: boolean; limit: number },
  ): Promise<PullResult>;
  /** public.desk_link_code_create; throws DeskGoneError when the desk is refused. */
  linkCode(deskId: string, customerId: string): Promise<LinkCodeResult>;
  /** public.desk_checkin_code_check; throws DeskGoneError when the desk is refused. */
  doorCodeCheck(deskId: string, code: string): Promise<DoorCheckResult>;
  /** public.desk_checkin_code_rotate; throws DeskGoneError when the desk is refused. */
  doorCodeRotate(deskId: string): Promise<DoorRotateResult>;
  /**
   * public.desk_request_decide (one SQL transition under the gym lock);
   * throws DeskGoneError when the desk is refused.
   */
  requestDecide(
    deskId: string,
    input: {
      staffId: string;
      requestId: string;
      decision: RequestDecision;
      text: string | null;
    },
  ): Promise<RequestResult>;
  /** public.desk_request_failed; throws DeskGoneError when the desk is refused. */
  requestFailed(
    deskId: string,
    input: { requestId: string; code: RequestFailCode },
  ): Promise<RequestResult>;
  /** `desk_update_control` and `desk_releases` (service role). */
  updateFeed(): Promise<UpdateFeed>;
  /** Stores the version the desk reported and the time (`gym_desks`). */
  recordUpdateCheck(deskId: string, version: string): Promise<void>;
  signedUploadUrl(bucket: string, path: string): Promise<string | null>;
  signedUrl(
    bucket: string,
    path: string,
    seconds: number,
  ): Promise<string | null>;
  /** Newest object path under `desk-snapshots/<gym>/`, or null. */
  latestSnapshot(gymId: string): Promise<string | null>;
  /** The secret `DESK_ADMIN_TOKEN` (undefined when not set: the admin route is off). */
  adminToken(): string | undefined;
  /** Every snapshot object path of every gym, grouped by gym (`<gym>/<desk>/<ms>.bin`). */
  listSnapshots(): Promise<{ gym: string; paths: string[] }[]>;
  /** Deletes snapshot objects (at most 100 per call). */
  removeSnapshots(paths: string[]): Promise<void>;
  /** Every photo object of every gym, grouped by gym (`desk-photos/<gym>/<photo_id>.jpg`); `createdAt` in ms. */
  listPhotos(): Promise<
    { gym: string; files: { name: string; createdAt: number }[] }[]
  >;
  /** The `photo_id`s (lower-case) of the gym's customers that are not anonymized (service role). */
  livePhotoIds(gymId: string): Promise<Set<string>>;
  /** Deletes photo objects (at most 100 per call). */
  removePhotos(paths: string[]): Promise<void>;
  /** The `body-photos` bucket and `public.people`, for `admin_body_photo_sweep`. */
  bodySweep: BodySweepStore;
  /** The gym pictures table and Cloudinary, for `admin_gym_picture_sweep`. Absent: the route answers `skipped`. */
  gymPictureSweep?: GymPictureSweepStore;
  /**
   * Sends the alerts that are waiting (Web Push, push.ts). Absent: Web Push is off.
   * Answers counts only; may throw (the caller never lets that change its answer).
   */
  drainPush?(): Promise<unknown>;
  /**
   * Sends the gym news that is still waiting (FCM, notify_members/drain.ts).
   * Absent: off. Only the `admin_push` sweep calls it. Counts only; may throw.
   */
  drainAnnouncements?(): Promise<unknown>;
  /**
   * Sends the member push of the requests that were decided or applied (FCM,
   * notify_members/requests.ts). Absent: off. The `admin_push` sweep and the
   * request routes call it. Counts only; may throw.
   */
  drainMemberRequests?(): Promise<unknown>;
  /**
   * Sends the "Coach <name> accepted you" push (FCM, notify_members/coach_joins.ts).
   * Absent: off. Only the `admin_push` sweep calls it. Counts only; may throw.
   */
  drainCoachJoins?(): Promise<unknown>;
  /**
   * Sends the weekly check-in reminder (FCM, notify_members/checkin_reminders.ts).
   * Absent: off. Only the `admin_push` sweep calls it. Counts only; may throw.
   */
  drainCheckinReminders?(): Promise<unknown>;
  /**
   * Sends the "New message from your coach" push (FCM, notify_members/coach_messages.ts).
   * Absent: off. Only the `admin_push` sweep calls it. Counts only; may throw.
   */
  drainCoachMessages?(): Promise<unknown>;
  /**
   * The message-report numbers for the daily GitHub issue (`admin_reports`):
   * `content_reports_summary(now() - 25 h)`. Absent: off. Numbers only; may throw.
   */
  contentReports?(): Promise<unknown>;
  /** `EdgeRuntime.waitUntil` when the runtime has it: the drain outlives the response. */
  waitUntil?(work: Promise<unknown>): void;
};

/** Without `waitUntil`, the push route waits for the drain at most this long. */
export const DRAIN_CAP_MS = 8000;

export const SNAPSHOT_BUCKET = "desk-snapshots";
export const PHOTO_BUCKET = "desk-photos";
const SIGNED_SECONDS = 600;
const RETIRED_DAYS = 30;

/** Only the desk shell (Tauri on Windows / macOS-Linux dev) may call from a webview. */
export const ALLOWED_ORIGINS: readonly string[] = [
  "http://tauri.localhost",
  "tauri://localhost",
];

const HEADERS = {
  "content-type": "application/json",
  "cache-control": "no-store",
  "x-content-type-options": "nosniff",
};

type Env = { cors: Record<string, string> };

function reply(
  env: Env,
  body: unknown,
  status: number,
  extra: Record<string, string> = {},
) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...HEADERS, ...env.cors, ...extra },
  });
}

/** One result word in the log, nothing else; an `{ok:false,error}` answer. */
function failure(
  env: Env,
  error: string,
  status: number,
  extra: Record<string, string> = {},
) {
  console.log(error);
  return reply(env, { ok: false, error }, status, extra);
}

function corsFor(origin: string | null): Record<string, string> {
  if (origin === null || !ALLOWED_ORIGINS.includes(origin)) return {};
  return { "access-control-allow-origin": origin, vary: "origin" };
}

function base64Url(bytes: Uint8Array): string {
  let binary = "";
  for (const b of bytes) binary += String.fromCharCode(b);
  return btoa(binary).replaceAll("+", "-").replaceAll("/", "_").replaceAll(
    "=",
    "",
  );
}

function route(req: Request): string {
  const parts = new URL(req.url).pathname.split("/").filter((p) => p !== "");
  return parts.at(-1) ?? "";
}

const ROUTES = [
  "pair",
  "push",
  "pull",
  "status",
  "snapshot_put_url",
  "snapshot_get_url",
  "photo_put_url",
  "photo_get_url",
  "link_code",
  "door_code_check",
  "door_code_rotate",
  "request_decide",
  "request_failed",
  "update",
] as const;
type Route = (typeof ROUTES)[number];

/** Routes a retired desk may call (docs/designs/gym_desk.md §6.2). */
const RETIRED_ROUTES: readonly Route[] = ["push", "status"];
function cloudExpired(status: StatusResult, now: number): boolean {
  if (status.cloud_until === null || status.cloud_until === undefined) {
    return false;
  }
  const until = Date.parse(status.cloud_until);
  return Number.isFinite(until) && until < now;
}

export async function handleDesk(req: Request, deps: Deps): Promise<Response> {
  const origin = req.headers.get("origin");
  const env: Env = { cors: corsFor(origin) };

  if (req.method === "OPTIONS") {
    if (
      origin === null || env.cors["access-control-allow-origin"] === undefined
    ) {
      return reply(env, { ok: false, error: "forbidden_origin" }, 403);
    }
    return new Response(null, {
      status: 204,
      headers: {
        ...env.cors,
        "access-control-allow-methods": "POST, OPTIONS",
        "access-control-allow-headers": "content-type, x-desk-key",
        "access-control-max-age": "600",
      },
    });
  }
  if (req.method !== "POST") {
    return reply(env, { ok: false, error: "method_not_allowed" }, 405, {
      allow: "POST, OPTIONS",
    });
  }

  const name = route(req);
  if (name === "admin_push") {
    try {
      // Never any CORS headers: this route is not for browsers.
      return await adminPush(req, deps, { cors: {} });
    } catch {
      return failure(env, "error", 500);
    }
  }
  if (name === "admin_retention") {
    try {
      // Never any CORS headers: this route is not for browsers.
      return await adminRetention(req, deps, { cors: {} });
    } catch {
      return failure(env, "error", 500);
    }
  }
  if (name === "admin_reports") {
    try {
      // Never any CORS headers: this route is not for browsers.
      return await adminReports(req, deps, { cors: {} });
    } catch {
      console.log("reports_failed");
      return failure(env, "error", 500);
    }
  }
  if (name === "admin_body_photo_sweep") {
    try {
      // Never any CORS headers: this route is not for browsers.
      return await adminBodyPhotoSweep(req, deps, { cors: {} });
    } catch {
      return failure(env, "error", 500);
    }
  }
  if (name === "admin_gym_picture_sweep") {
    try {
      // Never any CORS headers: this route is not for browsers.
      return await adminGymPictureSweep(req, deps, { cors: {} });
    } catch {
      return failure(env, "error", 500);
    }
  }
  if (!(ROUTES as readonly string[]).includes(name)) {
    return reply(env, { ok: false, error: "not_found" }, 404);
  }
  const which = name as Route;

  if (
    !(req.headers.get("content-type") ?? "").toLowerCase().startsWith(
      "application/json",
    )
  ) {
    return reply(env, { ok: false, error: "unsupported_media_type" }, 415);
  }

  try {
    if (which === "pair") return await pair(req, deps, env);
    return await authed(which, req, deps, env);
  } catch (error) {
    if (error instanceof DeskGoneError) {
      return failure(env, "desk_revoked", 401);
    }
    return failure(env, "error", 500);
  }
}

// ---------------------------------------------------------------------------

/** The token is at least this long, or the admin route does not exist. */
const ADMIN_TOKEN_MIN = 32;
const REMOVE_CHUNK = 100;
/** `<photo_id>.jpg` with a lower-case UUID, as `photo_put_url` writes it. */
const PHOTO_FILE =
  /^([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\.jpg$/;
/** A photo younger than this is never deleted by the retention job. */
const PHOTO_GRACE_MS = 24 * 60 * 60 * 1000;

/** Compares two secrets without leaking where they differ: both are hashed to equal length first. */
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

/** The checks every admin route makes; a Response when the call must stop. */
async function adminGate(
  req: Request,
  deps: Deps,
  env: Env,
): Promise<Response | null> {
  const token = deps.adminToken();
  if (token === undefined || token.length < ADMIN_TOKEN_MIN) {
    return failure(env, "not_found", 404);
  }
  if (req.headers.get("origin") !== null) {
    return failure(env, "forbidden_origin", 403);
  }
  const given = req.headers.get("x-desk-admin") ?? "";
  if (!(await sameSecret(given, token))) {
    return failure(env, "unauthorized", 401);
  }
  if (
    !(req.headers.get("content-type") ?? "").toLowerCase().startsWith(
      "application/json",
    )
  ) {
    return failure(env, "unsupported_media_type", 415);
  }
  const body = await readJsonBody(req, SMALL_MAX_BYTES);
  if (!body.ok) return failure(env, "bad_request", 400);
  if (
    body.value === null || typeof body.value !== "object" ||
    Array.isArray(body.value) || Object.keys(body.value).length !== 0
  ) return failure(env, "bad_request", 400);
  return null;
}

/**
 * `POST admin_push` (header `x-desk-admin`): sends the alerts that are waiting
 * with Web Push. For the scheduled workflow (every 10 minutes: the alerts that
 * no desk push made, such as `desk_silent`). Same token rules as
 * `admin_retention`; the answer has counts only.
 */
async function adminPush(
  req: Request,
  deps: Deps,
  env: Env,
): Promise<Response> {
  const stop = await adminGate(req, deps, env);
  if (stop !== null) return stop;
  if (
    deps.drainPush === undefined && deps.drainAnnouncements === undefined &&
    deps.drainMemberRequests === undefined &&
    deps.drainCoachJoins === undefined &&
    deps.drainCheckinReminders === undefined &&
    deps.drainCoachMessages === undefined
  ) {
    return reply(env, { ok: true, skipped: "not_configured" }, 200);
  }
  // The gym news first: a failure of one sender never stops the other, and the
  // answer never carries more than counts.
  let announcements: unknown;
  if (deps.drainAnnouncements !== undefined) {
    try {
      announcements = await deps.drainAnnouncements();
    } catch {
      console.log("announce_drain_failed");
    }
  }
  let members: unknown;
  if (deps.drainMemberRequests !== undefined) {
    try {
      members = await deps.drainMemberRequests();
    } catch {
      console.log("member_drain_failed");
    }
  }
  let coachJoins: unknown;
  if (deps.drainCoachJoins !== undefined) {
    try {
      coachJoins = await deps.drainCoachJoins();
    } catch {
      console.log("coach_join_drain_failed");
    }
  }
  let checkinReminders: unknown;
  if (deps.drainCheckinReminders !== undefined) {
    try {
      checkinReminders = await deps.drainCheckinReminders();
    } catch {
      console.log("checkin_reminder_drain_failed");
    }
  }
  let coachMessages: unknown;
  if (deps.drainCoachMessages !== undefined) {
    try {
      coachMessages = await deps.drainCoachMessages();
    } catch {
      console.log("coach_message_drain_failed");
    }
  }
  const result = deps.drainPush === undefined
    ? { skipped: "not_configured" }
    : await deps.drainPush();
  return reply(
    env,
    {
      ok: true,
      ...(result as Record<string, unknown>),
      ...(announcements === undefined ? {} : { announcements }),
      ...(members === undefined ? {} : { members }),
      ...(coachJoins === undefined ? {} : { coachJoins }),
      ...(checkinReminders === undefined ? {} : { checkinReminders }),
      ...(coachMessages === undefined ? {} : { coachMessages }),
    },
    200,
  );
}

/**
 * After a successful batch: sends the new alerts. It never changes the desk's
 * answer: a failure is one log word. With `waitUntil` the work outlives the
 * response; without it the push route waits for it, at most DRAIN_CAP_MS.
 */
async function drainAfterApply(deps: Deps): Promise<void> {
  if (deps.drainPush === undefined) return;
  const work = (async () => {
    try {
      await deps.drainPush!();
    } catch {
      console.log("push_drain_failed");
    }
  })();
  if (deps.waitUntil !== undefined) {
    try {
      deps.waitUntil(work);
    } catch {
      // The runtime refused: the work still runs, just not tracked.
    }
    return;
  }
  let timer: ReturnType<typeof setTimeout> | undefined;
  const cap = new Promise<void>((resolve) => {
    timer = setTimeout(resolve, DRAIN_CAP_MS);
  });
  await Promise.race([work, cap]);
  clearTimeout(timer);
}

/**
 * After a request decision: sends the member push that is waiting. Same rules
 * as drainAfterApply: it never changes the answer, a failure is one log word.
 */
async function drainMembersAfter(deps: Deps): Promise<void> {
  if (deps.drainMemberRequests === undefined) return;
  const work = (async () => {
    try {
      await deps.drainMemberRequests!();
    } catch {
      console.log("member_drain_failed");
    }
  })();
  if (deps.waitUntil !== undefined) {
    try {
      deps.waitUntil(work);
    } catch {
      // The runtime refused: the work still runs, just not tracked.
    }
    return;
  }
  let timer: ReturnType<typeof setTimeout> | undefined;
  const cap = new Promise<void>((resolve) => {
    timer = setTimeout(resolve, DRAIN_CAP_MS);
  });
  await Promise.race([work, cap]);
  clearTimeout(timer);
}

/**
 * `POST admin_retention` (header `x-desk-admin`): deletes the snapshot files
 * that the retention rule (retention.ts) no longer keeps. For the scheduled
 * workflow only: no desk key, no browser (a request with an Origin is
 * refused), and it does not exist at all without DESK_ADMIN_TOKEN (32+
 * characters). The answer has counts only: no paths, no gym ids.
 */
async function adminRetention(
  req: Request,
  deps: Deps,
  env: Env,
): Promise<Response> {
  const stop = await adminGate(req, deps, env);
  if (stop !== null) return stop;

  const now = deps.now();
  const gyms = await deps.listSnapshots();
  let deleted = 0;
  for (const gym of gyms) {
    // Only files under this gym's own folder, whatever the listing returned.
    const own = gym.paths.filter((path) => path.startsWith(`${gym.gym}/`));
    const doomed = toDelete(own, now);
    for (let i = 0; i < doomed.length; i += REMOVE_CHUNK) {
      await deps.removeSnapshots(doomed.slice(i, i + REMOVE_CHUNK));
    }
    deleted += doomed.length;
  }

  // Photos nobody points to any more (deleted or anonymized member, or a
  // replaced photo), once they are a day old: an upload whose customer row is
  // still on its way is never deleted.
  let photosDeleted = 0;
  for (const gym of await deps.listPhotos()) {
    const live = await deps.livePhotoIds(gym.gym);
    const doomed: string[] = [];
    for (const file of gym.files) {
      const match = PHOTO_FILE.exec(file.name);
      if (match === null) continue; // only `<uuid>.jpg` in the gym's own folder
      if (live.has(match[1])) continue;
      if (now - file.createdAt <= PHOTO_GRACE_MS) continue;
      doomed.push(`${gym.gym}/${file.name}`);
    }
    for (let i = 0; i < doomed.length; i += REMOVE_CHUNK) {
      await deps.removePhotos(doomed.slice(i, i + REMOVE_CHUNK));
    }
    photosDeleted += doomed.length;
  }
  return reply(
    env,
    { ok: true, gyms: gyms.length, deleted, photos_deleted: photosDeleted },
    200,
  );
}

/**
 * `POST admin_reports` (header `x-desk-admin`): the numbers of the message
 * reports that wait for the developer (for the daily GitHub issue; the
 * repository is public, so numbers only). Same token rules as
 * `admin_retention`.
 */
async function adminReports(
  req: Request,
  deps: Deps,
  env: Env,
): Promise<Response> {
  const stop = await adminGate(req, deps, env);
  if (stop !== null) return stop;
  if (deps.contentReports === undefined) {
    return reply(env, { ok: true, skipped: "not_configured" }, 200);
  }
  const summary = await deps.contentReports();
  return reply(
    env,
    { ok: true, ...(summary as Record<string, unknown>) },
    200,
  );
}

/**
 * `POST admin_body_photo_sweep` (header `x-desk-admin`): removes the files in
 * `body-photos/<person_id>/` of people that have no `people` row any more, and
 * files older than a day that have no live photo row.
 * Gated exactly like `admin_retention`; the answer has counts only.
 */
async function adminBodyPhotoSweep(
  req: Request,
  deps: Deps,
  env: Env,
): Promise<Response> {
  const stop = await adminGate(req, deps, env);
  if (stop !== null) return stop;
  const result = await sweepBodyPhotos(deps.bodySweep);
  return reply(env, { ok: true, ...result }, 200);
}

/**
 * `POST admin_gym_picture_sweep` (header `x-desk-admin`): drops the pictures
 * of gyms closed over 30 days ago and destroys the Cloudinary files that have
 * no row (older than a day, at most 500 per run). Gated exactly like
 * `admin_retention`; the answer has counts only. Without the Cloudinary
 * secrets only the database part runs and the answer says `skipped`.
 */
async function adminGymPictureSweep(
  req: Request,
  deps: Deps,
  env: Env,
): Promise<Response> {
  const stop = await adminGate(req, deps, env);
  if (stop !== null) return stop;
  if (deps.gymPictureSweep === undefined) {
    return reply(env, { ok: true, skipped: "not_configured" }, 200);
  }
  const result = await sweepGymPictures(deps.gymPictureSweep);
  return reply(env, { ok: true, ...result }, 200);
}

async function pair(req: Request, deps: Deps, env: Env): Promise<Response> {
  const body = await readJsonBody(req, SMALL_MAX_BYTES);
  if (!body.ok) {
    return body.reason === "too_large"
      ? failure(env, "too_large", 413)
      : failure(env, "bad_request", 400);
  }
  const parsed = parsePairBody(body.value);
  if (!parsed.ok) return failure(env, "bad_request", 400);

  // A desk that sends `key_hash` made its own key; the server never sees it.
  // Older desks send none: the key is made here and returned once.
  const deskKey = parsed.value.keyHash === null
    ? base64Url(deps.randomBytes(32))
    : null;
  const result = await deps.pair({
    code: parsed.value.code,
    deviceName: parsed.value.deviceName,
    ip: clientIp(req.headers),
    keyHash: parsed.value.keyHash ??
      await sha256Hex(deskKey as string),
  });

  switch (result.result) {
    case "ok":
      break;
    case "bad_request":
      return failure(env, "bad_request", 400);
    case "code_unknown":
      return failure(env, "code_unknown", 404);
    case "code_expired":
      return failure(env, "code_expired", 410);
    case "code_used":
      return failure(env, "code_used", 410);
    case "key_in_use":
      return failure(env, "key_in_use", 409);
    case "throttled":
      return failure(env, "throttled", 429, { "retry-after": "600" });
    default:
      return failure(env, "error", 500);
  }
  if (
    typeof result.desk_id !== "string" || typeof result.gym_id !== "string" ||
    !Array.isArray(result.keys)
  ) {
    return failure(env, "error", 500);
  }
  console.log("paired");
  return reply(env, {
    ok: true,
    desk_id: result.desk_id,
    ...(deskKey === null ? {} : { desk_key: deskKey }),
    keys: result.keys,
    gym: { id: result.gym_id, name: result.gym_name ?? "" },
    has_snapshot: result.has_snapshot === true,
  }, 200);
}

async function authed(
  which: Exclude<Route, "pair">,
  req: Request,
  deps: Deps,
  env: Env,
): Promise<Response> {
  const key = parseDeskKey(req.headers.get("x-desk-key"));
  if (key === null) return failure(env, "desk_key_invalid", 401);
  const auth = await deps.auth(await sha256Hex(key));
  if (auth === null) return failure(env, "desk_key_invalid", 401);

  // State table of §6.2.
  const now = deps.now();
  if (auth.status === "revoked") return failure(env, "desk_revoked", 401);
  if (auth.status === "retired") {
    const since = auth.retired_at === null ? NaN : Date.parse(auth.retired_at);
    if (!Number.isFinite(since) || now - since > RETIRED_DAYS * 86_400_000) {
      return failure(env, "desk_revoked", 401);
    }
    if (!RETIRED_ROUTES.includes(which)) return failure(env, "not_active", 403);
  } else if (auth.status !== "active") {
    return failure(env, "desk_key_invalid", 401);
  }

  const body = await readJsonBody(
    req,
    which === "push" ? PUSH_MAX_BYTES : SMALL_MAX_BYTES,
  );
  if (!body.ok) {
    return body.reason === "too_large"
      ? failure(env, "too_large", 413)
      : failure(env, "bad_request", 400);
  }

  // Every route that names a desk must name the one the key belongs to.
  const sameDesk = (id: string | null) =>
    id === null || id.toLowerCase() === auth.desk_id.toLowerCase();

  switch (which) {
    case "push":
      return await push(body.value, auth, deps, env, now);
    case "pull": {
      const parsed = parsePullBody(body.value);
      if (!parsed.ok) return failure(env, "bad_request", 400);
      if (!sameDesk(parsed.value.deskId)) {
        return failure(env, "desk_key_invalid", 401);
      }
      const pulled = await deps.pull(auth.desk_id, parsed.value);
      return reply(env, {
        ok: true,
        rows: pulled.rows,
        through: pulled.through,
      }, 200);
    }
    case "status": {
      const parsed = parseEmptyBody(body.value);
      if (!parsed.ok) return failure(env, "bad_request", 400);
      if (!sameDesk(parsed.value.deskId)) {
        return failure(env, "desk_key_invalid", 401);
      }
      const s = await deps.status(auth.desk_id);
      return reply(env, {
        ok: true,
        desk_state: s.desk_state,
        license: s.license,
        cloud_until: s.cloud_until,
        needs_full_upload: s.needs_full_upload,
        // every backup key the gym has; the desk keeps the ones it lacks
        keys: s.keys,
        server_time: s.server_time,
        unseen_alerts: s.unseen_alerts,
      }, 200);
    }
    case "snapshot_put_url": {
      const parsed = parseSnapshotPutBody(body.value);
      if (!parsed.ok) return failure(env, "bad_request", 400);
      if (await expired(auth, deps, now)) {
        return failure(env, "cloud_expired", 402);
      }
      const path = `${auth.gym_id}/${auth.desk_id}/${deps.now()}.bin`;
      const url = await deps.signedUploadUrl(SNAPSHOT_BUCKET, path);
      if (url === null) return failure(env, "error", 500);
      return reply(env, { ok: true, url, path }, 200);
    }
    case "snapshot_get_url": {
      const parsed = parseEmptyBody(body.value);
      if (!parsed.ok) return failure(env, "bad_request", 400);
      const path = await deps.latestSnapshot(auth.gym_id);
      if (path === null) return failure(env, "none", 404);
      const url = await deps.signedUrl(SNAPSHOT_BUCKET, path, SIGNED_SECONDS);
      if (url === null) return failure(env, "none", 404);
      // The snapshot's key_id and snapshot_pulled_through are in the file's
      // header (docs/features/desk.md), not known to the server.
      return reply(env, { ok: true, url, path }, 200);
    }
    case "photo_put_url": {
      const parsed = parsePhotoBody(body.value);
      if (!parsed.ok) return failure(env, "bad_request", 400);
      if (await expired(auth, deps, now)) {
        return failure(env, "cloud_expired", 402);
      }
      const path = `${auth.gym_id}/${parsed.value.photoId}.jpg`;
      const url = await deps.signedUploadUrl(PHOTO_BUCKET, path);
      if (url === null) return failure(env, "error", 500);
      return reply(env, { ok: true, url, path }, 200);
    }
    case "link_code": {
      const parsed = parseLinkCodeBody(body.value);
      if (!parsed.ok) return failure(env, "bad_request", 400);
      if (!sameDesk(parsed.value.deskId)) {
        return failure(env, "desk_key_invalid", 401);
      }
      const made = await deps.linkCode(auth.desk_id, parsed.value.customerId);
      switch (made.result) {
        case "ok":
          break;
        case "not_active":
          return failure(env, "not_active", 403);
        case "unknown_customer":
          return failure(env, "unknown_customer", 404);
        case "throttled":
          return failure(env, "throttled", 429, { "retry-after": "600" });
        default:
          return failure(env, "error", 500);
      }
      if (
        typeof made.code !== "string" || typeof made.expires_at !== "string"
      ) return failure(env, "error", 500);
      // The code is in the answer only: never in the log.
      console.log("link_code");
      return reply(env, {
        ok: true,
        code: made.code,
        expires_at: made.expires_at,
      }, 200);
    }
    case "door_code_check": {
      const parsed = parseDoorCodeCheckBody(body.value);
      if (!parsed.ok) return failure(env, "bad_request", 400);
      if (!sameDesk(parsed.value.deskId)) {
        return failure(env, "desk_key_invalid", 401);
      }
      const checked = await deps.doorCodeCheck(
        auth.desk_id,
        parsed.value.code,
      );
      // The code is never logged: one word only.
      console.log("door_code_check");
      switch (checked.result) {
        case "ok":
          return reply(env, { ok: true, match: true }, 200);
        case "mismatch":
          return reply(env, { ok: true, match: false }, 200);
        case "none":
          return reply(env, { ok: true, match: false, none: true }, 200);
        case "not_active":
          return failure(env, "not_active", 403);
        case "throttled":
          return failure(env, "throttled", 429, { "retry-after": "600" });
        default:
          return failure(env, "error", 500);
      }
    }
    case "door_code_rotate": {
      const parsed = parseDoorRotateBody(body.value);
      if (!parsed.ok) return failure(env, "bad_request", 400);
      if (!sameDesk(parsed.value.deskId)) {
        return failure(env, "desk_key_invalid", 401);
      }
      const made = await deps.doorCodeRotate(auth.desk_id);
      switch (made.result) {
        case "ok":
          break;
        case "not_active":
          return failure(env, "not_active", 403);
        default:
          return failure(env, "error", 500);
      }
      if (
        typeof made.code !== "string" || typeof made.rotated_at !== "string"
      ) return failure(env, "error", 500);
      // The code is in the answer only: never in the log.
      console.log("door_code_rotate");
      return reply(env, {
        ok: true,
        code: made.code,
        rotated_at: made.rotated_at,
      }, 200);
    }
    case "request_decide": {
      const parsed = parseRequestDecideBody(body.value);
      if (!parsed.ok) return failure(env, "bad_request", 400);
      if (!sameDesk(parsed.value.deskId)) {
        return failure(env, "desk_key_invalid", 401);
      }
      const done = await deps.requestDecide(auth.desk_id, {
        staffId: parsed.value.staffId,
        requestId: parsed.value.requestId,
        decision: parsed.value.decision,
        text: parsed.value.text,
      });
      const stop = requestAnswer(env, done);
      if (stop !== null) return stop;
      console.log("request_decide");
      await drainMembersAfter(deps);
      return reply(env, { ok: true }, 200);
    }
    case "request_failed": {
      const parsed = parseRequestFailedBody(body.value);
      if (!parsed.ok) return failure(env, "bad_request", 400);
      if (!sameDesk(parsed.value.deskId)) {
        return failure(env, "desk_key_invalid", 401);
      }
      const done = await deps.requestFailed(auth.desk_id, {
        requestId: parsed.value.requestId,
        code: parsed.value.code,
      });
      const stop = requestAnswer(env, done);
      if (stop !== null) return stop;
      console.log("request_failed");
      await drainMembersAfter(deps);
      return reply(env, { ok: true }, 200);
    }
    case "update": {
      // Not behind Cloud: a gym whose Cloud has ended still gets updates
      // (the license is one-time). Called from Rust, so no CORS header is
      // added to the answer.
      const parsed = parseUpdateBody(body.value);
      if (!parsed.ok) return failure(env, "bad_request", 400);
      await deps.recordUpdateCheck(auth.desk_id, parsed.value.current);
      const feed = await deps.updateFeed();
      // `paused` is only a flag for the desk to say "paused by Azm"; the
      // offer is already null when it is set.
      return reply(
        env,
        {
          ok: true,
          update: decideUpdate(parsed.value.current, feed),
          paused: feed.paused,
        },
        200,
      );
    }
    case "photo_get_url": {
      const parsed = parsePhotoBody(body.value);
      if (!parsed.ok) return failure(env, "bad_request", 400);
      const path = `${auth.gym_id}/${parsed.value.photoId}.jpg`;
      const url = await deps.signedUrl(PHOTO_BUCKET, path, SIGNED_SECONDS);
      if (url === null) return failure(env, "none", 404);
      return reply(env, { ok: true, url, path }, 200);
    }
  }
}

/**
 * The database's answer to a request decision. null = it went through. A lost
 * race (`already_decided`) or a request that is no longer open is 409, an
 * unknown one 404, a text the database refused 400; anything else is a plain
 * 500. Never more than a fixed word.
 */
function requestAnswer(env: Env, done: RequestResult): Response | null {
  if (done.ok === true) return null;
  switch (done.error) {
    case "already_decided":
      return failure(env, "already_decided", 409);
    case "not_open":
      return failure(env, "not_open", 409);
    case "not_found":
      return failure(env, "not_found", 404);
    case "bad_text":
      return failure(env, "bad_text", 400);
    default:
      return failure(env, "error", 500);
  }
}

async function expired(
  auth: DeskAuth,
  deps: Deps,
  now: number,
): Promise<boolean> {
  return cloudExpired(await deps.status(auth.desk_id), now);
}

async function push(
  raw: unknown,
  auth: DeskAuth,
  deps: Deps,
  env: Env,
  now: number,
): Promise<Response> {
  const parsed = parsePushBody(raw);
  if (!parsed.ok) return failure(env, "bad_request", 400);
  const input = parsed.value;
  if (input.deskId.toLowerCase() !== auth.desk_id.toLowerCase()) {
    return failure(env, "desk_key_invalid", 401);
  }
  if (!(await deps.rateCheck(auth.desk_id))) {
    return failure(env, "rate_limited", 429, { "retry-after": "60" });
  }
  if (await expired(auth, deps, now)) {
    return failure(env, "cloud_expired", 402);
  }

  // The server recomputes every hash and runs the rules (R2, R4); the
  // database decides what to do with the answers.
  const txs: unknown[] = [];
  try {
    for (const tx of input.txs) {
      const verdict = validateTx({
        tx_id: tx.tx_id,
        ops: tx.ops.map((o) => ({
          table: o.table,
          action: o.action,
          row: o.row,
        })),
      });
      const ops = [];
      for (const o of tx.ops) {
        const expected = await opHash(o.prev_hash, {
          tx_id: tx.tx_id,
          seq: o.seq,
          table: o.table,
          action: o.action,
          row: o.row,
        });
        ops.push({ ...o, hash_ok: expected === o.hash });
      }
      txs.push({
        tx_id: tx.tx_id,
        resend: tx.resend,
        payload_hash: await payloadHash({
          tx_id: tx.tx_id,
          ops: tx.ops.map((o) => ({
            table: o.table,
            action: o.action,
            row: o.row,
          })),
        }),
        invalid_code: verdict.ok ? null : verdict.code,
        ops,
      });
    }
  } catch {
    // A value JSON text can carry but JCS cannot hash (1e999).
    return failure(env, "bad_request", 400);
  }

  const applied = await deps.apply(auth.desk_id, {
    client_time: input.clientTime,
    local_restore: input.localRestore,
    txs,
  });
  const results = [
    ...applied.results,
    ...applied.extra.map((txId) => ({ tx_id: txId, status: "applied" })),
  ];
  const response = reply(env, {
    ok: true,
    server_time: deps.now(),
    chain_seq: applied.chain_seq,
    results,
  }, 200);
  // After the commit, in the same request (docs/designs/gym_desk.md §6.15).
  await drainAfterApply(deps);
  return response;
}
