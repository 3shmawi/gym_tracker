import { assert, assertEquals } from "@std/assert";
import {
  type AnnounceDeps,
  type AnnouncementClaim,
  BODY_POINTS,
  cut,
  drainAnnouncements,
  messageFor,
} from "./drain.ts";
import { makeKey, PROJECT, recordingFetch } from "./testkit.ts";

const GYM = "0194a1b2-0000-7000-8000-0000000000a1";
const ID1 = "0194a1b2-0000-7000-8000-0000000000b1";
const ID2 = "0194a1b2-0000-7000-8000-0000000000b2";
const NOW = Date.parse("2026-12-15T12:00:00Z");
const ACCESS = "ya29.very-secret-access-token";
const tok = (n: number) => `device-token-${String(n).padStart(4, "0")}`;

const fcmError = (status: number, code: string, detail?: string) =>
  Response.json(
    {
      error: {
        code: status,
        status: code,
        message: "secret message " + detail,
        details: detail === undefined ? [] : [{ errorCode: detail }],
      },
    },
    { status },
  );

function claim(
  id: string,
  tokens: string[],
  over: Partial<AnnouncementClaim> = {},
): AnnouncementClaim {
  return {
    id,
    gym_id: GYM,
    gym_name: "Iron House",
    title: "Closed Friday",
    body: "We are closed on Friday.",
    tokens: tokens.map((token) => ({ token, lang: "en" })),
    ...over,
  };
}

type Setup = {
  rows?: AnnouncementClaim[][];
  answer?: (token: string, n: number) => Response;
  secret?: string | undefined;
};

async function setup(s: Setup = {}) {
  const key = await makeKey();
  const batches = [...(s.rows ?? [])];
  const results: {
    id: string;
    sent: number;
    failed: number;
    dead: string[];
  }[] = [];
  let claims = 0;
  let resets = 0;
  let n = 0;
  const net = recordingFetch((call) => {
    const body = JSON.parse(call.init.body as string);
    return (s.answer ?? (() => Response.json({ name: "m" })))(
      body.message.token,
      n++,
    );
  });
  const deps: AnnounceDeps = {
    serviceAccount: () => "secret" in s ? s.secret : key.secret,
    claim: () => {
      claims++;
      return Promise.resolve(batches.shift() ?? []);
    },
    result: (id, sent, failed, dead) => {
      results.push({ id, sent, failed, dead });
      return Promise.resolve();
    },
    fetch: net.fn,
    now: () => NOW,
    tokenSource: () => ({
      get: () => Promise.resolve(ACCESS),
      reset: () => {
        resets++;
      },
    }),
  };
  return {
    deps,
    results,
    net,
    claims: () => claims,
    resets: () => resets,
    key,
  };
}

async function logged<T>(work: () => Promise<T>) {
  const lines: string[] = [];
  const original = console.log;
  const originalError = console.error;
  console.log = (...args: unknown[]) => lines.push(args.join(" "));
  console.error = (...args: unknown[]) => lines.push(args.join(" "));
  try {
    return { value: await work(), lines };
  } finally {
    console.log = original;
    console.error = originalError;
  }
}

Deno.test("cut: code points, not UTF-16 units", () => {
  assertEquals(cut("abc", 5), "abc");
  assertEquals(cut("abcdef", 3), "abc");
  const emoji = "😀".repeat(200);
  assertEquals([...cut(emoji, BODY_POINTS)].length, 180);
  assertEquals(cut("مرحبا", 3), "مرح");
});

Deno.test("messageFor: the exact FCM HTTP v1 shape", () => {
  const msg = messageFor(
    claim(ID1, [], { body: "x".repeat(300), gym_name: "Gym" }),
    tok(1),
  );
  assertEquals(msg.message.token, tok(1));
  assertEquals(msg.message.notification.title, "Gym: Closed Friday");
  assertEquals(msg.message.notification.body.length, 180);
  assertEquals(msg.message.data, {
    type: "announcement",
    gym_id: GYM,
    id: ID1,
  });
  assertEquals(msg.message.apns, {
    payload: {
      aps: {
        alert: {
          title: msg.message.notification.title,
          body: msg.message.notification.body,
        },
        sound: "default",
        "thread-id": "gym_news",
      },
    },
  });
  assertEquals(msg.message.android, {
    priority: "NORMAL",
    notification: { channel_id: "gym_news", visibility: "PRIVATE" },
  });
});

Deno.test("not configured: nothing is claimed, nothing is sent", async () => {
  for (const secret of [undefined, "", "  ", "not json"]) {
    const t = await setup({ rows: [[claim(ID1, [tok(1)])]], secret });
    assertEquals(await drainAnnouncements(t.deps), {
      skipped: "not_configured",
    });
    assertEquals(t.claims(), 0);
    assertEquals(t.net.calls.length, 0);
  }
});

Deno.test("sends one request per token to the project's messages:send, with the bearer token", async () => {
  const t = await setup({
    rows: [[claim(ID1, [tok(1), tok(2), tok(3)])]],
  });
  const { value, lines } = await logged(() => drainAnnouncements(t.deps));
  assertEquals(value, { announcements: 1, sent: 3, dead: 0, failed: 0 });
  assertEquals(t.net.calls.length, 3);
  for (const call of t.net.calls) {
    assertEquals(
      call.url,
      `https://fcm.googleapis.com/v1/projects/${PROJECT}/messages:send`,
    );
    assertEquals(call.init.method, "POST");
    assertEquals(call.init.redirect, "manual");
    assert(call.init.signal instanceof AbortSignal);
    assertEquals(
      (call.init.headers as Record<string, string>).authorization,
      `Bearer ${ACCESS}`,
    );
  }
  assertEquals(t.results, [{ id: ID1, sent: 3, failed: 0, dead: [] }]);
  assertEquals(lines, ["announce announcements=1 sent=3 dead=0 failed=0"]);
});

Deno.test("claim once: a second drain finds nothing and sends nothing", async () => {
  const t = await setup({ rows: [[claim(ID1, [tok(1)])]] });
  await drainAnnouncements(t.deps);
  const again = await drainAnnouncements(t.deps);
  assertEquals(again, { announcements: 0, sent: 0, dead: 0, failed: 0 });
  assertEquals(t.net.calls.length, 1);
  assertEquals(t.results.length, 1);
});

Deno.test("an announcement without tokens is still answered (0 sent)", async () => {
  const t = await setup({ rows: [[claim(ID1, [])]] });
  await drainAnnouncements(t.deps);
  assertEquals(t.results, [{ id: ID1, sent: 0, failed: 0, dead: [] }]);
  assertEquals(t.net.calls.length, 0);
});

Deno.test("UNREGISTERED (404) is dead; a 404 without that word is only a failure", async () => {
  const t = await setup({
    rows: [[claim(ID1, [tok(1), tok(2), tok(3)])]],
    answer: (token) =>
      token === tok(1)
        ? fcmError(404, "NOT_FOUND", "UNREGISTERED")
        : token === tok(2)
        ? fcmError(404, "NOT_FOUND")
        : Response.json({ name: "m" }),
  });
  const value = await drainAnnouncements(t.deps);
  assertEquals(value, { announcements: 1, sent: 1, dead: 1, failed: 1 });
  assertEquals(t.results, [
    { id: ID1, sent: 1, failed: 2, dead: [tok(1)] },
  ]);
});

Deno.test("INVALID_ARGUMENT (400) is dead only when another token of the run succeeded", async () => {
  const withOk = await setup({
    rows: [[claim(ID1, [tok(1), tok(2)])]],
    answer: (token) =>
      token === tok(1)
        ? fcmError(400, "INVALID_ARGUMENT", "INVALID_ARGUMENT")
        : Response.json({ name: "m" }),
  });
  const a = await drainAnnouncements(withOk.deps);
  assertEquals(a, { announcements: 1, sent: 1, dead: 1, failed: 0 });
  assertEquals(withOk.results[0].dead, [tok(1)]);

  const allBad = await setup({
    rows: [[claim(ID1, [tok(1), tok(2)])]],
    answer: () => fcmError(400, "INVALID_ARGUMENT", "INVALID_ARGUMENT"),
  });
  const b = await drainAnnouncements(allBad.deps);
  assertEquals(b, { announcements: 1, sent: 0, dead: 0, failed: 2 });
  assertEquals(allBad.results[0].dead, []);

  // A 400 with another word is a failure, never a deletion.
  const other = await setup({
    rows: [[claim(ID1, [tok(1), tok(2)])]],
    answer: (token) =>
      token === tok(1)
        ? fcmError(400, "FAILED_PRECONDITION")
        : Response.json({}),
  });
  const c = await drainAnnouncements(other.deps);
  assertEquals(c, { announcements: 1, sent: 1, dead: 0, failed: 1 });
});

Deno.test("other answers (500, 429, 401) are failures; 401 forgets the access token; a throw is a failure", async () => {
  const t = await setup({
    rows: [[claim(ID1, [tok(1), tok(2), tok(3), tok(4)])]],
    answer: (token) =>
      token === tok(1)
        ? new Response("boom", { status: 500 })
        : token === tok(2)
        ? new Response("slow down", { status: 429 })
        : token === tok(3)
        ? new Response("no", { status: 401 })
        : (() => {
          throw new Error("network down with " + ACCESS);
        })(),
  });
  const value = await drainAnnouncements(t.deps);
  assertEquals(value, { announcements: 1, sent: 0, dead: 0, failed: 4 });
  assertEquals(t.resets(), 1);
  assertEquals(t.results[0].dead, []);
});

Deno.test("several announcements, a failed OAuth exchange and bad rows", async () => {
  const t = await setup({
    rows: [[
      claim(ID1, [tok(1), "bad token with spaces", tok(1), "x"]),
      claim("not-a-uuid", [tok(7)]),
      claim(ID2, [tok(2)]),
    ]],
  });
  const value = await drainAnnouncements(t.deps);
  // ID1: one valid token (the duplicate is one), 2 invalid ones are not sent; bad id: not sent
  assertEquals((value as { announcements: number }).announcements, 3);
  assertEquals((value as { sent: number }).sent, 2);
  assertEquals(t.net.calls.length, 2);
  assertEquals(t.results.map((r) => r.id), [ID1, "not-a-uuid", ID2]);
  assertEquals(t.results[1], {
    id: "not-a-uuid",
    sent: 0,
    failed: 1,
    dead: [],
  });

  const noToken = await setup({ rows: [[claim(ID1, [tok(1), tok(2)])]] });
  noToken.deps.tokenSource = () => ({
    get: () => Promise.reject(new Error("oauth down")),
    reset: () => {},
  });
  const failed = await drainAnnouncements(noToken.deps);
  assertEquals(failed, { announcements: 1, sent: 0, dead: 0, failed: 2 });
  assertEquals(noToken.net.calls.length, 0);
  assertEquals(noToken.results, [{ id: ID1, sent: 0, failed: 2, dead: [] }]);
});

Deno.test("the real OAuth exchange is used by default (one request for the token, then the sends)", async () => {
  const key = await makeKey();
  const urls: string[] = [];
  const deps: AnnounceDeps = {
    serviceAccount: () => key.secret,
    claim: () => Promise.resolve([claim(ID1, [tok(1), tok(2)])]),
    result: () => Promise.resolve(),
    now: () => NOW,
    fetch: (url) => {
      urls.push(url);
      return Promise.resolve(
        url === "https://oauth2.googleapis.com/token"
          ? Response.json({ access_token: ACCESS, expires_in: 3599 })
          : Response.json({ name: "m" }),
      );
    },
  };
  const value = await drainAnnouncements(deps);
  assertEquals(value, { announcements: 1, sent: 2, dead: 0, failed: 0 });
  assertEquals(urls.filter((u) => u.includes("oauth2")).length, 1);
});

Deno.test("the secret, the access token and the device tokens are in no log line and no result", async () => {
  const t = await setup({
    rows: [[claim(ID1, [tok(1), tok(2), tok(3)])]],
    answer: (token) =>
      token === tok(1)
        ? fcmError(404, "NOT_FOUND", "UNREGISTERED")
        : token === tok(2)
        ? new Response("secret message " + ACCESS, { status: 500 })
        : Response.json({ name: "m" }),
  });
  const { value, lines } = await logged(() => drainAnnouncements(t.deps));
  const everything = JSON.stringify(value) + lines.join("\n");
  for (
    const secret of [
      ACCESS,
      t.key.pem,
      t.key.secret,
      "device-token",
      "Closed Friday",
      "Iron House",
      "secret message",
    ]
  ) {
    assert(!everything.includes(secret), `leaked: ${secret.slice(0, 8)}`);
  }
});
