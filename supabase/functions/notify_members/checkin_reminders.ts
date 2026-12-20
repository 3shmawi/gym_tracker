// Sends the weekly check-in reminder (type checkin_due) to a client of a coaching
// space on the day their check-in is due, with Firebase Cloud Messaging (HTTP v1).
// `drainCheckinReminders` claims them (public.checkin_reminder_claim: the database
// has already marked the week as reminded, once per week, and a send that fails is
// not retried) and sends one push per token of the person, in the language of that
// token; then it tells the database which tokens FCM says are dead
// (public.checkin_reminder_result).
//
// It runs right after the coach joins (notify_members) and in the `admin_push`
// sweep (desk_api, every 10 minutes).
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

/** A row of public.checkin_reminder_claim. */
export type CheckinReminderClaim = {
  membership_id: string;
  gym_id: string;
  coach_name: string;
  tokens: { token: string; lang?: string }[];
};

export type CheckinReminderDeps = {
  /** The secret FCM_SERVICE_ACCOUNT (a Google service-account key, JSON text). */
  serviceAccount(): string | undefined;
  /** public.checkin_reminder_claim */
  claim(limit: number): Promise<CheckinReminderClaim[]>;
  /** public.checkin_reminder_result: the tokens FCM says are dead. */
  result(dead: string[]): Promise<void>;
  fetch(url: string, init: RequestInit): Promise<Response>;
  now(): number;
  /** Tests: a ready token source instead of the OAuth exchange. */
  tokenSource?(account: ServiceAccount): TokenSource;
};

export type CheckinReminderDrainResult =
  | { skipped: "not_configured" }
  | { reminders: number; sent: number; dead: number; failed: number };

export const CHECKIN_REMINDER_CLAIM_LIMIT = 50;
const NAME_POINTS = 60;

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

/** The notification title and body, in the token's language (unknown: English). */
export function checkinReminderText(
  coachName: string,
  lang: string | undefined,
): { title: string; body: string } {
  const name = cut(coachName, NAME_POINTS);
  return lang === "ar"
    ? { title: `الكوتش ${name}`, body: "وقت المتابعة الأسبوعية" }
    : { title: `Coach ${name}`, body: "Time for your weekly check-in" };
}

/** The FCM HTTP v1 request body for one token. */
export function checkinReminderMessage(
  row: CheckinReminderClaim,
  token: string,
  lang: string | undefined,
) {
  const { title, body } = checkinReminderText(row.coach_name, lang);
  return {
    message: {
      token,
      notification: { title, body },
      data: {
        type: "checkin_due",
        gym_id: row.gym_id,
        id: row.membership_id,
      },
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

export async function drainCheckinReminders(
  deps: CheckinReminderDeps,
): Promise<CheckinReminderDrainResult> {
  const account = parseServiceAccount(deps.serviceAccount());
  // Not configured: nothing is claimed, so the reminders wait for the day it is
  // (the claim is made only when the push can be sent).
  if (account === null) return { skipped: "not_configured" };

  const rows = await deps.claim(CHECKIN_REMINDER_CLAIM_LIMIT);
  const total = { reminders: 0, sent: 0, dead: 0, failed: 0 };
  if (rows.length === 0) return total;

  const source = (deps.tokenSource ??
    ((a: ServiceAccount) => createTokenSource(a, deps.fetch, deps.now)))(
      account,
    );
  const url = FCM_URL(account.projectId);
  const run: SendRun = { anyOk: false };
  const dead: string[] = [];

  for (const row of rows) {
    total.reminders++;
    const valid = UUID.test(row.membership_id) && UUID.test(row.gym_id);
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
        message: checkinReminderMessage(row, token, langs.get(token)),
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
    let failed = items.length > 0 && accessToken === null ? items.length : 0;
    if (accessToken !== null) {
      const done = await sendAll(deps, source, url, accessToken, items, run);
      total.sent += done.sent;
      failed += done.failed;
      dead.push(...done.dead);
    }
    total.failed += failed;
  }
  total.dead = dead.length;
  // One report for the whole batch (only the dead tokens matter).
  if (dead.length > 0) await deps.result(dead);
  console.log(
    `checkin_reminders reminders=${total.reminders} sent=${total.sent} dead=${total.dead} failed=${total.failed}`,
  );
  return total;
}
