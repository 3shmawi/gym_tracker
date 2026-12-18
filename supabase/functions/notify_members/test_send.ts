// The owner's test send ("send a test to my phone"): the title and message the
// owner is writing, pushed to the OWNER'S OWN phones only, so they see how the
// members will get it. Nothing is stored and nothing counts toward the daily
// limit (public.announce_test_tokens only checks the owner, throttles and hands
// over the owner's own tokens).
//
// What is logged: counts only. Never a token, a title, a body or a key.
import {
  BODY_POINTS,
  cut,
  FCM_URL,
  sendAll,
  type SendRun,
  validTokens,
} from "./drain.ts";
import {
  createTokenSource,
  parseServiceAccount,
  type ServiceAccount,
  type TokenSource,
} from "./fcm.ts";

export const TITLE_MAX = 60;
export const BODY_MAX = 500;
const NAME_POINTS = 60;

// The same rules as private.announce_clean (migration 0044) and the owner web's
// announceText.ts: control and bidi characters go, a tab is a space, a title is
// one line, a body loses trailing spaces and runs of blank lines.
const STRIP =
  // deno-lint-ignore no-control-regex
  /[\u0000-\u0008\u000B-\u001F\u007F-\u009F\u061C\u200B-\u200F\u202A-\u202E\u2060\u2066-\u2069\uFEFF]/g;

/** The text as the server stores an announcement, or null when it is not valid. */
export function cleanText(text: unknown, isTitle: boolean): string | null {
  if (typeof text !== "string") return null;
  let v = text.replace(/\t/g, " ").replace(STRIP, "");
  if (isTitle) v = v.replace(/\n/g, " ").replace(/^ +| +$/g, "");
  else {
    v = v.replace(/ +(?=\n|$)/g, "").replace(/\n{3,}/g, "\n\n").replace(
      /^[ \n]+|[ \n]+$/g,
      "",
    );
  }
  const n = Array.from(v).length;
  return n >= 1 && n <= (isTitle ? TITLE_MAX : BODY_MAX) ? v : null;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

export type TestRequest = { gymId: string; title: string; body: string };

/** The body is exactly `{ test: { gym_id, title, body } }`: the keys only, nothing else. */
export function isTestBody(body: unknown): boolean {
  if (body === null || typeof body !== "object" || Array.isArray(body)) {
    return false;
  }
  const keys = Object.keys(body);
  return keys.length === 1 && keys[0] === "test";
}

/** The cleaned request, or null when anything is missing, of the wrong type or not valid. */
export function testRequestOf(body: unknown): TestRequest | null {
  if (!isTestBody(body)) return null;
  const test = (body as Record<string, unknown>).test;
  if (test === null || typeof test !== "object" || Array.isArray(test)) {
    return null;
  }
  const keys = Object.keys(test).sort().join(",");
  if (keys !== "body,gym_id,title") return null;
  const t = test as Record<string, unknown>;
  if (typeof t.gym_id !== "string" || !UUID.test(t.gym_id)) return null;
  const title = cleanText(t.title, true);
  const text = cleanText(t.body, false);
  if (title === null || text === null) return null;
  return { gymId: t.gym_id, title, body: text };
}

/** The FCM HTTP v1 request body for one token: what an announcement looks like, marked as a test. */
export function testMessageFor(
  gym: { id: string; name: string },
  title: string,
  body: string,
  token: string,
) {
  const shownTitle = `${cut(gym.name, NAME_POINTS)}: ${title}`;
  const shownBody = cut(body, BODY_POINTS);
  return {
    message: {
      token,
      notification: { title: shownTitle, body: shownBody },
      // The app only routes `announcement` and `member_request`: this type is
      // ignored by its tap handler, so tapping a test just opens the app.
      data: { type: "announcement_test", gym_id: gym.id },
      apns: {
        payload: {
          aps: {
            alert: { title: shownTitle, body: shownBody },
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

export type TestSendDeps = {
  serviceAccount(): string | undefined;
  fetch(url: string, init: RequestInit): Promise<Response>;
  now(): number;
  /** Removes the tokens FCM says are dead (UNREGISTERED). */
  dropTokens(tokens: string[]): Promise<void>;
  tokenSource?(account: ServiceAccount): TokenSource;
};

/** Sends the test to [tokens]; answers counts only. */
export async function sendTestPush(
  deps: TestSendDeps,
  gym: { id: string; name: string },
  title: string,
  body: string,
  tokens: unknown,
): Promise<{ devices: number; sent: number }> {
  const account = parseServiceAccount(deps.serviceAccount());
  const list = validTokens(tokens);
  if (account === null || list.length === 0) {
    return { devices: list.length, sent: 0 };
  }
  const source = (deps.tokenSource ??
    ((a: ServiceAccount) => createTokenSource(a, deps.fetch, deps.now)))(
      account,
    );
  let accessToken: string;
  try {
    accessToken = await source.get();
  } catch {
    return { devices: list.length, sent: 0 };
  }
  const run: SendRun = { anyOk: false };
  const done = await sendAll(
    deps,
    source,
    FCM_URL(account.projectId),
    accessToken,
    list.map((token) => ({
      token,
      message: testMessageFor(gym, title, body, token),
    })),
    run,
  );
  if (done.dead.length > 0) {
    try {
      await deps.dropTokens(done.dead);
    } catch {
      console.error("notify_members: dropping dead tokens failed");
    }
  }
  console.log(
    `announce test devices=${list.length} sent=${done.sent} dead=${done.dead.length} failed=${done.failed}`,
  );
  return { devices: list.length, sent: done.sent };
}
