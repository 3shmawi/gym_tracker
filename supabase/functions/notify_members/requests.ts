// Sends the member push of a request (renewal or freeze) that was decided,
// applied or could not be applied, with Firebase Cloud Messaging (HTTP v1).
// `drainMemberRequests` claims them (public.member_request_claim: a claim is held
// for 10 minutes) and sends one request per token of the person, in the
// language of that token; then it tells the database it is done
// (public.member_request_result: the tokens FCM says are dead).
//
// It runs right after the announcements (notify_members) and in the
// `admin_push` sweep and after the desk's decisions (desk_api).
//
// What is logged: counts only. Never a token, a text, a gym name or an id.
// The notification carries the gym name and a fixed sentence only: no payer, no
// reference, no package, no amount, and no name of the member. The lock screen
// hides it (visibility PRIVATE), like the gym news.
import { cut, FCM_URL, sendAll, type SendRun, validTokens } from "./drain.ts";
import {
  createTokenSource,
  parseServiceAccount,
  type ServiceAccount,
  type TokenSource,
} from "./fcm.ts";

/** A row of public.member_request_claim. */
export type RequestClaim = {
  id: string;
  gym_id: string;
  gym_name: string;
  kind: string;
  status: string;
  tokens: { token: string; lang?: string }[];
};

export type RequestDeps = {
  /** The secret FCM_SERVICE_ACCOUNT (a Google service-account key, JSON text). */
  serviceAccount(): string | undefined;
  /** public.member_request_claim */
  claim(limit: number): Promise<RequestClaim[]>;
  /** public.member_request_result */
  result(id: string, dead: string[]): Promise<void>;
  fetch(url: string, init: RequestInit): Promise<Response>;
  now(): number;
  /** Tests: a ready token source instead of the OAuth exchange. */
  tokenSource?(account: ServiceAccount): TokenSource;
};

export type RequestDrainResult =
  | { skipped: "not_configured" }
  | { requests: number; sent: number; dead: number; failed: number };

export const REQUEST_CLAIM_LIMIT = 20;
const NAME_POINTS = 60;

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

type Lang = "en" | "ar";
type Words = Record<Lang, string>;

/** The sentence of each (kind, status): what the member is told. */
const TEXTS: Record<string, Record<string, Words>> = {
  renew: {
    accepted: { en: "Renewal accepted", ar: "اتقبل طلب التجديد" },
    done: { en: "Renewal applied", ar: "التجديد اتطبّق" },
    declined: { en: "Request declined", ar: "طلبك اترفض" },
    failed: {
      en: "We couldn't apply your request: the gym will contact you",
      ar: "معرفناش نطبّق طلبك: الجيم هيتواصل معاك",
    },
  },
  freeze: {
    accepted: { en: "Freeze request accepted", ar: "اتقبل طلب إيقاف الاشتراك" },
    done: { en: "Your subscription is frozen", ar: "اشتراكك اتوقّف" },
    declined: { en: "Request declined", ar: "طلبك اترفض" },
    failed: {
      en: "We couldn't apply your request: the gym will contact you",
      ar: "معرفناش نطبّق طلبك: الجيم هيتواصل معاك",
    },
  },
};

/** The notification body for a request state, or null when it has no text. */
export function requestText(
  kind: string,
  status: string,
  lang: string | undefined,
): string | null {
  if (!Object.hasOwn(TEXTS, kind)) return null;
  const byStatus = TEXTS[kind];
  if (!Object.hasOwn(byStatus, status)) return null;
  return byStatus[status][lang === "ar" ? "ar" : "en"];
}

/** The FCM HTTP v1 request body for one token; null when the state has no text. */
export function requestMessage(
  row: RequestClaim,
  token: string,
  lang: string | undefined,
) {
  const body = requestText(row.kind, row.status, lang);
  if (body === null) return null;
  const title = cut(row.gym_name, NAME_POINTS);
  return {
    message: {
      token,
      notification: { title, body },
      data: { type: "member_request", id: row.id, gym_id: row.gym_id },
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

export async function drainMemberRequests(
  deps: RequestDeps,
): Promise<RequestDrainResult> {
  const account = parseServiceAccount(deps.serviceAccount());
  // Not configured: nothing is claimed, so the rows wait for the day it is.
  if (account === null) return { skipped: "not_configured" };

  const rows = await deps.claim(REQUEST_CLAIM_LIMIT);
  const total = { requests: 0, sent: 0, dead: 0, failed: 0 };
  if (rows.length === 0) return total;

  const source = (deps.tokenSource ??
    ((a: ServiceAccount) => createTokenSource(a, deps.fetch, deps.now)))(
      account,
    );
  const url = FCM_URL(account.projectId);
  const run: SendRun = { anyOk: false };

  for (const row of rows) {
    total.requests++;
    const valid = UUID.test(row.id) && UUID.test(row.gym_id);
    const langs = new Map<string, string | undefined>();
    for (const t of Array.isArray(row.tokens) ? row.tokens : []) {
      if (typeof t?.token === "string" && !langs.has(t.token)) {
        langs.set(t.token, t.lang);
      }
    }
    const tokens = validTokens(row.tokens);
    const items = valid
      ? tokens.flatMap((token) => {
        const message = requestMessage(row, token, langs.get(token));
        return message === null ? [] : [{ token, message }];
      })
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
    `member_requests requests=${total.requests} sent=${total.sent} dead=${total.dead} failed=${total.failed}`,
  );
  return total;
}
