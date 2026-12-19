// Sends the push "Coach <name> accepted you" (type coach_joined) to a person whose
// join request to a coaching space was accepted, with Firebase Cloud Messaging
// (HTTP v1). `drainCoachJoins` claims them (public.coach_join_claim: a claim is
// held for 10 minutes) and sends one push per token of the person, in the
// language of that token; then it tells the database it is done
// (public.coach_join_result: the tokens FCM says are dead).
//
// It runs right after the member requests (notify_members) and in the
// `admin_push` sweep (desk_api).
//
// What is logged: counts only. Never a token, a text, a coach name or an id.
// The notification carries the coach space name and a fixed sentence only: no
// phone, no e-mail, no name of the person. The lock screen hides it
// (visibility PRIVATE), like the gym news.
import { cut, FCM_URL, sendAll, type SendRun, validTokens } from "./drain.ts";
import {
  createTokenSource,
  parseServiceAccount,
  type ServiceAccount,
  type TokenSource,
} from "./fcm.ts";

/** A row of public.coach_join_claim. */
export type CoachJoinClaim = {
  id: string;
  gym_id: string;
  coach_name: string;
  tokens: { token: string; lang?: string }[];
};

export type CoachJoinDeps = {
  /** The secret FCM_SERVICE_ACCOUNT (a Google service-account key, JSON text). */
  serviceAccount(): string | undefined;
  /** public.coach_join_claim */
  claim(limit: number): Promise<CoachJoinClaim[]>;
  /** public.coach_join_result */
  result(id: string, dead: string[]): Promise<void>;
  fetch(url: string, init: RequestInit): Promise<Response>;
  now(): number;
  /** Tests: a ready token source instead of the OAuth exchange. */
  tokenSource?(account: ServiceAccount): TokenSource;
};

export type CoachJoinDrainResult =
  | { skipped: "not_configured" }
  | { joins: number; sent: number; dead: number; failed: number };

export const COACH_JOIN_CLAIM_LIMIT = 20;
const NAME_POINTS = 60;

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

/** The notification title and body, in the token's language (unknown: English). */
export function coachJoinText(
  coachName: string,
  lang: string | undefined,
): { title: string; body: string } {
  const name = cut(coachName, NAME_POINTS);
  return lang === "ar"
    ? { title: `الكوتش ${name}`, body: "قبلك كعميل. دوس عشان تفتح." }
    : {
      title: `Coach ${name}`,
      body: "accepted you as a client. Tap to open.",
    };
}

/** The FCM HTTP v1 request body for one token. */
export function coachJoinMessage(
  row: CoachJoinClaim,
  token: string,
  lang: string | undefined,
) {
  const { title, body } = coachJoinText(row.coach_name, lang);
  return {
    message: {
      token,
      notification: { title, body },
      data: { type: "coach_joined", id: row.id, gym_id: row.gym_id },
      apns: {
        payload: {
          aps: {
            alert: { title, body },
            sound: "default",
            "thread-id": "gym_news",
          },
        },
      },
      android: {
        priority: "NORMAL",
        notification: { channel_id: "gym_news", visibility: "PRIVATE" },
      },
    },
  };
}

export async function drainCoachJoins(
  deps: CoachJoinDeps,
): Promise<CoachJoinDrainResult> {
  const account = parseServiceAccount(deps.serviceAccount());
  // Not configured: nothing is claimed, so the rows wait for the day it is.
  if (account === null) return { skipped: "not_configured" };

  const rows = await deps.claim(COACH_JOIN_CLAIM_LIMIT);
  const total = { joins: 0, sent: 0, dead: 0, failed: 0 };
  if (rows.length === 0) return total;

  const source = (deps.tokenSource ??
    ((a: ServiceAccount) => createTokenSource(a, deps.fetch, deps.now)))(
      account,
    );
  const url = FCM_URL(account.projectId);
  const run: SendRun = { anyOk: false };

  for (const row of rows) {
    total.joins++;
    const valid = UUID.test(row.id) && UUID.test(row.gym_id);
    const langs = new Map<string, string | undefined>();
    for (const t of Array.isArray(row.tokens) ? row.tokens : []) {
      if (typeof t?.token === "string" && !langs.has(t.token)) {
        langs.set(t.token, t.lang);
      }
    }
    const tokens = validTokens(row.tokens);
    const items = valid
      ? tokens.map((token) => ({
        token,
        message: coachJoinMessage(row, token, langs.get(token)),
      }))
      : [];

    let accessToken: string | null = null;
    if (items.length > 0) {
      try {
        accessToken = await source.get();
      } catch {
        accessToken = null;
      }
    }
    let sent = 0;
    let failed = items.length > 0 && accessToken === null ? items.length : 0;
    let dead: string[] = [];
    if (accessToken !== null) {
      const done = await sendAll(deps, source, url, accessToken, items, run);
      sent = done.sent;
      failed += done.failed;
      dead = done.dead;
    }
    await deps.result(row.id, dead);
    total.sent += sent;
    total.dead += dead.length;
    total.failed += failed;
  }
  console.log(
    `coach_joins joins=${total.joins} sent=${total.sent} dead=${total.dead} failed=${total.failed}`,
  );
  return total;
}
