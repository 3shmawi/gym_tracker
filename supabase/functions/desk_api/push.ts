// Sends the owner's alerts with Web Push (docs/designs/gym_desk.md §6.15, "W7
// decisions (Web Push)"). `drainPush` claims the alerts nobody has sent yet
// (public.push_claim), encrypts one notification per subscription and sends it
// to the push service, then tells the database what happened (push_result).
//
// What is logged: counts only (sent, gone, failed, skipped). Never an
// endpoint, a key, a payload or a gym name. A notification shows the kind, an
// amount or a count and the gym's name; the claim never returns a customer
// or a staff name.
import {
  buildPushRequest,
  type EncryptOptions,
  vapidPublicKey,
} from "../_shared/webpush.ts";
import {
  type MemberRequestRefs,
  type PushLang,
  pushText,
  summaryText,
  type WeeklySummaryRefs,
} from "../_shared/push_text.ts";
import {
  PARALLEL,
  runPool,
  sendRequest,
  TIMEOUT_MS,
} from "../_shared/send_pool.ts";

export { PARALLEL, TIMEOUT_MS };

/** A row of public.push_claim: one alert for one subscription. */
export type ClaimRow = {
  alert_id: number;
  gym_id: string;
  gym_name: string;
  kind: string;
  amount: number | null;
  count: number | null;
  at: string;
  sub_id: string;
  endpoint: string;
  p256dh: string;
  auth: string;
  lang: string;
  /**
   * The numbers of a `weekly_summary` alert, the kind and stuck flag of a
   * `member_request` alert; null for every other kind.
   */
  summary?: WeeklySummaryRefs | MemberRequestRefs | null;
};

export type PushDeps = {
  /** The secret VAPID_PRIVATE_KEY: a JWK (JSON text) of a P-256 key. */
  vapidPrivateKey(): string | undefined;
  /** VAPID_SUBJECT: https: or mailto: contact of the sender. */
  vapidSubject(): string | undefined;
  /** public.push_claim */
  claim(limit: number): Promise<ClaimRow[]>;
  /** public.push_result */
  result(ok: string[], gone: string[]): Promise<void>;
  fetch(url: string, init: RequestInit): Promise<Response>;
  now(): number;
  /** Fixed salt / key for tests. */
  encrypt?: EncryptOptions;
};

export type DrainResult =
  | { skipped: "not_configured" }
  | { sent: number; gone: number; failed: number; skipped: number };

export const CLAIM_LIMIT = 200;
/** At most this many notifications per subscription and run; the rest is one summary. */
export const PER_SUB_CAP = 5;

/** The rule of private.push_endpoint_ok (migration 0043); the path is printable ASCII here (real endpoints are). */
const ENDPOINT =
  /^https:\/\/(fcm\.googleapis\.com|updates\.push\.services\.mozilla\.com|([a-z0-9-]+\.)*push\.apple\.com|([a-z0-9-]+\.)*notify\.windows\.com)\/[\x21-\x7e]*$/;

export function endpointAllowed(endpoint: unknown): endpoint is string {
  return typeof endpoint === "string" && endpoint.length <= 1000 &&
    ENDPOINT.test(endpoint);
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

type Message = { sub: ClaimRow; payload: Uint8Array };

function parseKey(text: string | undefined): JsonWebKey | null {
  if (text === undefined || text.trim() === "") return null;
  try {
    const jwk = JSON.parse(text) as JsonWebKey;
    if (
      jwk === null || typeof jwk !== "object" || jwk.kty !== "EC" ||
      jwk.crv !== "P-256" || typeof jwk.d !== "string" ||
      typeof jwk.x !== "string" || typeof jwk.y !== "string"
    ) return null;
    vapidPublicKey(jwk);
    return jwk;
  } catch {
    return null;
  }
}

function subjectOk(text: string | undefined): text is string {
  return text !== undefined &&
    /^(https:\/\/[^\s]+|mailto:[^\s@]+@[^\s@]+)$/.test(text);
}

/** Where a tap goes: the owner's Today for the weekly summary, the requests page for a member request, the coach's This week for waiting check-ins, the coach's Clients list for a client message, the alerts otherwise. */
function payloadOf(
  t: string,
  b: string,
  gymId: string,
  tag: string,
  kind?: string,
) {
  const page = kind === "weekly_summary"
    ? ""
    : kind === "member_request"
    ? "/requests"
    : kind === "checkins_waiting"
    ? "/week"
    : kind === "coach_message"
    ? "/members"
    : "/alerts";
  return new TextEncoder().encode(JSON.stringify({
    t,
    b,
    u: UUID.test(gymId) ? `/g/${gymId}${page}` : "/",
    tag,
  }));
}

/** The messages of one run: newest first, at most PER_SUB_CAP per subscription plus one summary. */
function plan(rows: ClaimRow[]): { messages: Message[]; skipped: number } {
  const bySub = new Map<string, ClaimRow[]>();
  let skipped = 0;
  for (const row of rows) {
    if (
      !endpointAllowed(row.endpoint) || typeof row.p256dh !== "string" ||
      typeof row.auth !== "string"
    ) {
      skipped++;
      continue;
    }
    bySub.set(row.sub_id, [...(bySub.get(row.sub_id) ?? []), row]);
  }
  const messages: Message[] = [];
  for (const list of bySub.values()) {
    list.sort((a, b) =>
      Date.parse(b.at) - Date.parse(a.at) || b.alert_id - a.alert_id
    );
    const lang: PushLang = list[0].lang === "ar" ? "ar" : "en";
    for (const row of list.slice(0, PER_SUB_CAP)) {
      const text = pushText({
        kind: row.kind,
        gymName: row.gym_name,
        amount: row.amount,
        count: row.count,
        summary: row.summary ?? null,
      }, lang);
      messages.push({
        sub: row,
        payload: payloadOf(
          text.title,
          text.body,
          row.gym_id,
          String(row.alert_id),
          row.kind,
        ),
      });
    }
    if (list.length > PER_SUB_CAP) {
      const text = summaryText(
        list[0].gym_name,
        list.length - PER_SUB_CAP,
        lang,
      );
      messages.push({
        sub: list[0],
        payload: payloadOf(
          text.title,
          text.body,
          list[0].gym_id,
          `summary-${list[0].gym_id}`,
        ),
      });
    }
  }
  return { messages, skipped };
}

export async function drainPush(deps: PushDeps): Promise<DrainResult> {
  const key = parseKey(deps.vapidPrivateKey());
  const subject = deps.vapidSubject();
  // Not configured: nothing is claimed, so the alerts wait for the day it is.
  if (key === null || !subjectOk(subject)) {
    return { skipped: "not_configured" };
  }

  const rows = await deps.claim(CLAIM_LIMIT);
  const { messages, skipped } = plan(rows);
  const ok = new Set<string>();
  const gone = new Set<string>();
  let sent = 0;
  let failed = 0;
  let notSent = skipped;

  const worker = async (message: Message) => {
    const { sub } = message;
    if (gone.has(sub.sub_id)) {
      notSent++;
      return;
    }
    // Checked again right before the request, whatever the database said.
    if (!endpointAllowed(sub.endpoint)) {
      notSent++;
      return;
    }
    try {
      const request = await buildPushRequest({
        target: {
          endpoint: sub.endpoint,
          p256dh: sub.p256dh,
          auth: sub.auth,
        },
        payload: message.payload,
        vapidJwk: key,
        subject,
        nowSeconds: Math.floor(deps.now() / 1000),
        encrypt: deps.encrypt,
      });
      const res = await sendRequest(deps.fetch, request.url, request.init);
      await res.body?.cancel().catch(() => {});
      if (res.status >= 200 && res.status < 300) {
        sent++;
        ok.add(sub.sub_id);
      } else if (res.status === 404 || res.status === 410) {
        gone.add(sub.sub_id);
        ok.delete(sub.sub_id);
      } else {
        failed++;
      }
    } catch {
      failed++;
    }
  };
  await runPool(messages, worker);

  const okIds = [...ok].filter((id) => !gone.has(id));
  if (okIds.length > 0 || gone.size > 0) {
    await deps.result(okIds, [...gone]);
  }
  const result = { sent, gone: gone.size, failed, skipped: notSent };
  console.log(
    `push sent=${result.sent} gone=${result.gone} failed=${result.failed} skipped=${result.skipped}`,
  );
  return result;
}
