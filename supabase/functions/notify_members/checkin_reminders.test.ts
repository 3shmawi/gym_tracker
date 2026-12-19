import { assert, assertEquals } from "@std/assert";
import {
  type CheckinReminderClaim,
  type CheckinReminderDeps,
  checkinReminderMessage,
  checkinReminderText,
  drainCheckinReminders,
} from "./checkin_reminders.ts";
import { makeKey, PROJECT, recordingFetch } from "./testkit.ts";

const GYM = "0194a1b2-0000-7000-8000-0000000000a1";
const M1 = "0194a1b2-0000-7000-8000-0000000000c1";
const M2 = "0194a1b2-0000-7000-8000-0000000000c2";
const NOW = Date.parse("2026-12-25T08:00:00Z");
const ACCESS = "ya29.very-secret-access-token";
const tok = (n: number) => `device-token-${String(n).padStart(4, "0")}`;

function claim(
  membershipId: string,
  tokens: { token: string; lang?: string }[],
  over: Partial<CheckinReminderClaim> = {},
): CheckinReminderClaim {
  return {
    membership_id: membershipId,
    gym_id: GYM,
    coach_name: "Sara Hassan",
    tokens,
    ...over,
  };
}

type Setup = {
  rows?: CheckinReminderClaim[][];
  answer?: (token: string, n: number) => Response;
  secret?: string | undefined;
};

async function setup(s: Setup = {}) {
  const key = await makeKey();
  const batches = [...(s.rows ?? [])];
  const results: string[][] = [];
  let claims = 0;
  let n = 0;
  const net = recordingFetch((call) => {
    const body = JSON.parse(call.init.body as string);
    return (s.answer ?? (() => Response.json({ name: "m" })))(
      body.message.token,
      n++,
    );
  });
  const deps: CheckinReminderDeps = {
    serviceAccount: () => "secret" in s ? s.secret : key.secret,
    claim: () => {
      claims++;
      return Promise.resolve(batches.shift() ?? []);
    },
    result: (dead) => {
      results.push(dead);
      return Promise.resolve();
    },
    fetch: net.fn,
    now: () => NOW,
    tokenSource: () => ({
      get: () => Promise.resolve(ACCESS),
      reset: () => {},
    }),
  };
  return { deps, results, net, claims: () => claims, key };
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

Deno.test("texts: English and Egyptian Arabic, an unknown language is English", () => {
  assertEquals(checkinReminderText("Sara", "en"), {
    title: "Coach Sara",
    body: "Time for your weekly check-in",
  });
  assertEquals(checkinReminderText("Sara", "ar"), {
    title: "الكوتش Sara",
    body: "وقت المتابعة الأسبوعية",
  });
  assertEquals(
    checkinReminderText("Sara", "fr"),
    checkinReminderText("Sara", "en"),
  );
  assertEquals(
    checkinReminderText("Sara", undefined),
    checkinReminderText("Sara", "en"),
  );
});

Deno.test("checkinReminderMessage: the exact FCM HTTP v1 shape, a cut name, no person data", () => {
  const msg = checkinReminderMessage(
    claim(M1, [], { coach_name: "G".repeat(100) }),
    tok(1),
    "en",
  );
  const title = "Coach " + "G".repeat(60);
  const body = "Time for your weekly check-in";
  assertEquals(msg.message.token, tok(1));
  assertEquals(msg.message.notification, { title, body });
  assertEquals(msg.message.data, {
    type: "checkin_due",
    gym_id: GYM,
    id: M1,
  });
  assertEquals(msg.message.apns, {
    payload: {
      aps: {
        alert: { title, body },
        sound: "default",
        "thread-id": "gym_news",
      },
    },
  });
  assertEquals(msg.message.android, {
    priority: "NORMAL",
    notification: { channel_id: "gym_news", visibility: "PRIVATE" },
  });
  assertEquals(Object.keys(msg.message).sort(), [
    "android",
    "apns",
    "data",
    "notification",
    "token",
  ]);
});

Deno.test("not configured: nothing is claimed, nothing is sent", async () => {
  for (const secret of [undefined, "", "  ", "not json"]) {
    const t = await setup({
      rows: [[claim(M1, [{ token: tok(1) }])]],
      secret,
    });
    assertEquals(await drainCheckinReminders(t.deps), {
      skipped: "not_configured",
    });
    assertEquals(t.claims(), 0);
    assertEquals(t.net.calls.length, 0);
  }
});

Deno.test("every token of the person gets the text in its own language", async () => {
  const t = await setup({
    rows: [[
      claim(M1, [
        { token: tok(1), lang: "en" },
        { token: tok(2), lang: "ar" },
        { token: tok(3) },
      ]),
    ]],
  });
  const { value, lines } = await logged(() => drainCheckinReminders(t.deps));
  assertEquals(value, { reminders: 1, sent: 3, dead: 0, failed: 0 });
  const titles = t.net.calls.map((c) => {
    const m = JSON.parse(c.init.body as string).message;
    return `${m.token}:${m.notification.title}:${m.notification.body}`;
  }).sort();
  assertEquals(titles, [
    `${tok(1)}:Coach Sara Hassan:Time for your weekly check-in`,
    `${tok(2)}:الكوتش Sara Hassan:وقت المتابعة الأسبوعية`,
    `${tok(3)}:Coach Sara Hassan:Time for your weekly check-in`,
  ]);
  for (const call of t.net.calls) {
    assertEquals(
      call.url,
      `https://fcm.googleapis.com/v1/projects/${PROJECT}/messages:send`,
    );
    assertEquals(
      (call.init.headers as Record<string, string>).authorization,
      `Bearer ${ACCESS}`,
    );
  }
  assertEquals(t.results, []);
  assertEquals(lines, [
    "checkin_reminders reminders=1 sent=3 dead=0 failed=0",
  ]);
});

Deno.test("claim once: a second drain finds nothing", async () => {
  const t = await setup({ rows: [[claim(M1, [{ token: tok(1) }])]] });
  await drainCheckinReminders(t.deps);
  assertEquals(await drainCheckinReminders(t.deps), {
    reminders: 0,
    sent: 0,
    dead: 0,
    failed: 0,
  });
  assertEquals(t.net.calls.length, 1);
});

Deno.test("a reminder without tokens sends nothing and reports nothing", async () => {
  const t = await setup({ rows: [[claim(M1, [])]] });
  assertEquals(await drainCheckinReminders(t.deps), {
    reminders: 1,
    sent: 0,
    dead: 0,
    failed: 0,
  });
  assertEquals(t.net.calls.length, 0);
  assertEquals(t.results, []);
});

Deno.test("dead tokens of the whole batch are reported once; other failures are counted and never reported dead", async () => {
  const dead = (token: string) =>
    token === tok(1) || token === tok(4)
      ? Response.json(
        {
          error: {
            status: "NOT_FOUND",
            details: [{ errorCode: "UNREGISTERED" }],
          },
        },
        { status: 404 },
      )
      : token === tok(2)
      ? new Response("secret", { status: 500 })
      : Response.json({ name: "m" });
  const t = await setup({
    rows: [[
      claim(M1, [{ token: tok(1) }, { token: tok(2) }, { token: tok(3) }]),
      claim(M2, [{ token: tok(4) }]),
    ]],
    answer: dead,
  });
  assertEquals(await drainCheckinReminders(t.deps), {
    reminders: 2,
    sent: 1,
    dead: 2,
    failed: 1,
  });
  assertEquals(t.results, [[tok(1), tok(4)]]);
});

Deno.test("bad rows (an id that is no UUID, a token that is no token) send nothing", async () => {
  const t = await setup({
    rows: [[
      claim("not-a-uuid", [{ token: tok(1) }]),
      claim(M2, [{ token: "x y; drop" }, { token: tok(2) }]),
      claim(M1, [{ token: tok(3) }], { gym_id: "nope" }),
    ]],
  });
  assertEquals(await drainCheckinReminders(t.deps), {
    reminders: 3,
    sent: 1,
    dead: 0,
    failed: 0,
  });
  assertEquals(t.net.calls.length, 1);
});

Deno.test("a failed OAuth exchange fails the tokens and reports nothing dead", async () => {
  const t = await setup({
    rows: [[claim(M1, [{ token: tok(1) }, { token: tok(2) }])]],
  });
  t.deps.tokenSource = () => ({
    get: () => Promise.reject(new Error("boom " + ACCESS)),
    reset: () => {},
  });
  assertEquals(await drainCheckinReminders(t.deps), {
    reminders: 1,
    sent: 0,
    dead: 0,
    failed: 2,
  });
  assertEquals(t.results, []);
});

Deno.test("the secret, the access token, the device tokens, the coach name and the ids are in no log line and no result", async () => {
  const t = await setup({
    rows: [[claim(M1, [{ token: tok(1) }, { token: tok(2) }])]],
    answer: (token) =>
      token === tok(1)
        ? new Response("secret message " + ACCESS, { status: 500 })
        : Response.json({ name: "m" }),
  });
  const { value, lines } = await logged(() => drainCheckinReminders(t.deps));
  const everything = JSON.stringify(value) + lines.join("\n");
  for (
    const secret of [
      ACCESS,
      t.key.pem,
      t.key.secret,
      "device-token",
      "Sara",
      "Hassan",
      M1,
      GYM,
      "secret message",
    ]
  ) {
    assert(!everything.includes(secret), `leaked: ${secret.slice(0, 8)}`);
  }
});
