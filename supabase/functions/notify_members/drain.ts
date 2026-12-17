// Sends the announcements nobody has sent yet to the members' phones with
// Firebase Cloud Messaging (HTTP v1). `drainAnnouncements` claims them
// (public.announce_claim: each row once, never one older than an hour), sends
// one request per token and tells the database what happened
// (public.announce_result: counts, and the tokens FCM says are dead).
//
// Used by the Edge Function `notify_members` (right after the owner sends) and
// by the `admin_push` sweep of `desk_api` (what is still waiting).
//
// What is logged: counts only (announcements, sent, dead, failed). Never a
// token, a title, a body, a gym name, the key or the access token.
import { PARALLEL, runPool, sendRequest } from "../_shared/send_pool.ts";
import {
  createTokenSource,
  parseServiceAccount,
  type ServiceAccount,
  type TokenSource,
} from "./fcm.ts";

/** A row of public.announce_claim. */
export type AnnouncementClaim = {
  id: string;
  gym_id: string;
  gym_name: string;
  title: string;
  body: string;
  tokens: { token: string; lang?: string }[];
};

export type AnnounceDeps = {
  /** The secret FCM_SERVICE_ACCOUNT (a Google service-account key, JSON text). */
  serviceAccount(): string | undefined;
  /** public.announce_claim */
  claim(limit: number): Promise<AnnouncementClaim[]>;
  /** public.announce_result */
  result(
    id: string,
    sent: number,
    failed: number,
    dead: string[],
  ): Promise<void>;
  fetch(url: string, init: RequestInit): Promise<Response>;
  now(): number;
  /** Tests: a ready token source instead of the OAuth exchange. */
  tokenSource?(account: ServiceAccount): TokenSource;
};

export type AnnounceDrainResult =
  | { skipped: "not_configured" }
  | {
    announcements: number;
    sent: number;
    dead: number;
    failed: number;
  };

export const CLAIM_LIMIT = 20;
/** The notification body is cut to this many code points. */
export const BODY_POINTS = 180;
const NAME_POINTS = 60;

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const TOKEN = /^[A-Za-z0-9_:.-]{10,4096}$/;

/** The first [max] code points of [text]. */
export function cut(text: string, max: number): string {
  const points = [...text];
  return points.length <= max ? text : points.slice(0, max).join("");
}

/** The FCM HTTP v1 request body for one token. */
export function messageFor(row: AnnouncementClaim, token: string) {
  return {
    message: {
      token,
      notification: {
        title: `${cut(row.gym_name, NAME_POINTS)}: ${row.title}`,
        body: cut(row.body, BODY_POINTS),
      },
      data: { type: "announcement", gym_id: row.gym_id, id: row.id },
      android: {
        priority: "NORMAL",
        notification: { channel_id: "gym_news", visibility: "PRIVATE" },
      },
    },
  };
}

type Verdict = "ok" | "dead" | "suspect" | "failed";

/** The `errorCode` / `status` words of an FCM error reply (never anything else of it). */
async function errorWords(res: Response): Promise<string[]> {
  try {
    const reader = res.body?.getReader();
    if (reader === undefined) return [];
    const chunks: Uint8Array[] = [];
    let total = 0;
    while (total < 8192) {
      const { done, value } = await reader.read();
      if (done) break;
      chunks.push(value);
      total += value.byteLength;
    }
    await reader.cancel().catch(() => {});
    const bytes = new Uint8Array(total);
    let at = 0;
    for (const chunk of chunks) {
      bytes.set(chunk, at);
      at += chunk.byteLength;
    }
    const json = JSON.parse(new TextDecoder().decode(bytes)) as {
      error?: { status?: unknown; details?: unknown };
    };
    const words: string[] = [];
    if (typeof json.error?.status === "string") words.push(json.error.status);
    if (Array.isArray(json.error?.details)) {
      for (const detail of json.error.details) {
        const code = (detail as { errorCode?: unknown } | null)?.errorCode;
        if (typeof code === "string") words.push(code);
      }
    }
    return words;
  } catch {
    return [];
  }
}

export async function drainAnnouncements(
  deps: AnnounceDeps,
): Promise<AnnounceDrainResult> {
  const account = parseServiceAccount(deps.serviceAccount());
  // Not configured: nothing is claimed, so the rows wait for the day it is.
  if (account === null) return { skipped: "not_configured" };

  const rows = await deps.claim(CLAIM_LIMIT);
  const total = { announcements: 0, sent: 0, dead: 0, failed: 0 };
  if (rows.length === 0) return total;

  const source = (deps.tokenSource ??
    ((a: ServiceAccount) => createTokenSource(a, deps.fetch, deps.now)))(
      account,
    );
  const url =
    `https://fcm.googleapis.com/v1/projects/${account.projectId}/messages:send`;
  // Dead means "FCM said so" (UNREGISTERED). A 400 INVALID_ARGUMENT is dead only
  // once the same kind of message went through for another token in this run.
  let anyOk = false;

  for (const row of rows) {
    total.announcements++;
    const valid = UUID.test(row.id) && UUID.test(row.gym_id);
    const tokens = [
      ...new Set(
        (Array.isArray(row.tokens) ? row.tokens : []).map((t) => t?.token)
          .filter((t): t is string => typeof t === "string" && TOKEN.test(t)),
      ),
    ];
    let accessToken: string | null = null;
    if (valid && tokens.length > 0) {
      try {
        accessToken = await source.get();
      } catch {
        accessToken = null;
      }
    }
    let sent = 0;
    let failed = valid && accessToken !== null ? 0 : tokens.length;
    const dead = new Set<string>();
    const suspects: string[] = [];

    if (valid && accessToken !== null) {
      const send = async (token: string): Promise<Verdict> => {
        try {
          const res = await sendRequest(deps.fetch, url, {
            method: "POST",
            headers: {
              authorization: `Bearer ${accessToken}`,
              "content-type": "application/json",
            },
            body: JSON.stringify(messageFor(row, token)),
          });
          if (res.status >= 200 && res.status < 300) {
            await res.body?.cancel().catch(() => {});
            return "ok";
          }
          if (res.status === 401 || res.status === 403) source.reset();
          const words = res.status === 404 || res.status === 400
            ? await errorWords(res)
            : (await res.body?.cancel().catch(() => {}), []);
          if (res.status === 404 && words.includes("UNREGISTERED")) {
            return "dead";
          }
          if (res.status === 400 && words.includes("INVALID_ARGUMENT")) {
            return "suspect";
          }
          return "failed";
        } catch {
          return "failed";
        }
      };
      await runPool(tokens, async (token) => {
        const verdict = await send(token);
        if (verdict === "ok") sent++;
        else if (verdict === "dead") dead.add(token);
        else if (verdict === "suspect") suspects.push(token);
        else failed++;
      }, PARALLEL);
      if (sent > 0) anyOk = true;
      for (const token of suspects) {
        if (anyOk) dead.add(token);
        else failed++;
      }
    }

    await deps.result(row.id, sent, failed + dead.size, [...dead]);
    total.sent += sent;
    total.dead += dead.size;
    total.failed += failed;
  }
  console.log(
    `announce announcements=${total.announcements} sent=${total.sent} dead=${total.dead} failed=${total.failed}`,
  );
  return total;
}
