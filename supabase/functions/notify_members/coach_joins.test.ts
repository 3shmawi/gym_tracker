import { assert, assertEquals } from "@std/assert";
import {
  type CoachJoinClaim,
  type CoachJoinDeps,
  coachJoinMessage,
  coachJoinText,
  drainCoachJoins,
} from "./coach_joins.ts";
import { makeKey, PROJECT, recordingFetch } from "./testkit.ts";

const GYM = "0194a1b2-0000-7000-8000-0000000000a1";
const ID1 = "0194a1b2-0000-7000-8000-0000000000c1";
const ID2 = "0194a1b2-0000-7000-8000-0000000000c2";
const NOW = Date.parse("2026-12-15T12:00:00Z");
const ACCESS = "ya29.very-secret-access-token";
const tok = (n: number) => `device-token-${String(n).padStart(4, "0")}`;

function claim(
  id: string,
  tokens: { token: string; lang?: string }[],
  over: Partial<CoachJoinClaim> = {},
): CoachJoinClaim {
  return { id, gym_id: GYM, coach_name: "Sara Hassan", tokens, ...over };
}

type Setup = {
  rows?: CoachJoinClaim[][];
  answer?: (token: string, n: number) => Response;
  secret?: string | undefined;
};

async function setup(s: Setup = {}) {
  const key = await makeKey();
  const batches = [...(s.rows ?? [])];
  const results: { id: string; dead: string[] }[] = [];
  let claims = 0;
  let n = 0;
  const net = recordingFetch((call) => {
    const body = JSON.parse(call.init.body as string);
    return (s.answer ?? (() => Response.json({ name: "m" })))(
      body.message.token,
      n++,
    );
  });
  const deps: CoachJoinDeps = {
    serviceAccount: () => "secret" in s ? s.secret : key.secret,
    claim: () => {
      claims++;
      return Promise.resolve(batches.shift() ?? []);
    },
    result: (id, dead) => {
      results.push({ id, dead });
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
  assertEquals(coachJoinText("Sara", "en"), {
    title: "Coach Sara",
    body: "accepted you as a client. Tap to open.",
  });
  assertEquals(coachJoinText("Sara", "ar"), {
    title: "الكوتش Sara",
    body: "قبلك كعميل. دوس عشان تفتح.",
  });
  assertEquals(coachJoinText("Sara", "fr"), coachJoinText("Sara", "en"));
  assertEquals(coachJoinText("Sara", undefined), coachJoinText("Sara", "en"));
});

Deno.test("coachJoinMessage: the exact FCM HTTP v1 shape, a cut name, no person data", () => {
  const msg = coachJoinMessage(
    claim(ID1, [], { coach_name: "G".repeat(100) }),
    tok(1),
    "en",
  );
  const title = "Coach " + "G".repeat(60);
  const body = "accepted you as a client. Tap to open.";
  assertEquals(msg.message.token, tok(1));
  assertEquals(msg.message.notification, { title, body });
  assertEquals(msg.message.data, {
    type: "coach_joined",
    id: ID1,
    gym_id: GYM,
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
      rows: [[claim(ID1, [{ token: tok(1) }])]],
      secret,
    });
    assertEquals(await drainCoachJoins(t.deps), { skipped: "not_configured" });
    assertEquals(t.claims(), 0);
    assertEquals(t.net.calls.length, 0);
  }
});

Deno.test("every token of the person gets the text in its own language", async () => {
  const t = await setup({
    rows: [[
      claim(ID1, [
        { token: tok(1), lang: "en" },
        { token: tok(2), lang: "ar" },
        { token: tok(3) },
      ]),
    ]],
  });
  const { value, lines } = await logged(() => drainCoachJoins(t.deps));
  assertEquals(value, { joins: 1, sent: 3, dead: 0, failed: 0 });
  const titles = t.net.calls.map((c) => {
    const m = JSON.parse(c.init.body as string).message;
    return `${m.token}:${m.notification.title}`;
  }).sort();
  assertEquals(titles, [
    `${tok(1)}:Coach Sara Hassan`,
    `${tok(2)}:الكوتش Sara Hassan`,
    `${tok(3)}:Coach Sara Hassan`,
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
  assertEquals(t.results, [{ id: ID1, dead: [] }]);
  assertEquals(lines, ["coach_joins joins=1 sent=3 dead=0 failed=0"]);
});

Deno.test("claim once: a second drain finds nothing", async () => {
  const t = await setup({ rows: [[claim(ID1, [{ token: tok(1) }])]] });
  await drainCoachJoins(t.deps);
  assertEquals(await drainCoachJoins(t.deps), {
    joins: 0,
    sent: 0,
    dead: 0,
    failed: 0,
  });
  assertEquals(t.net.calls.length, 1);
});

Deno.test("a join without tokens is answered and sends nothing", async () => {
  const t = await setup({ rows: [[claim(ID1, [])]] });
  assertEquals(await drainCoachJoins(t.deps), {
    joins: 1,
    sent: 0,
    dead: 0,
    failed: 0,
  });
  assertEquals(t.net.calls.length, 0);
  assertEquals(t.results, [{ id: ID1, dead: [] }]);
});

Deno.test("a dead token is reported; other failures are counted and never reported dead", async () => {
  const t = await setup({
    rows: [[
      claim(ID1, [{ token: tok(1) }, { token: tok(2) }, { token: tok(3) }]),
    ]],
    answer: (token) =>
      token === tok(1)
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
        : Response.json({ name: "m" }),
  });
  assertEquals(await drainCoachJoins(t.deps), {
    joins: 1,
    sent: 1,
    dead: 1,
    failed: 1,
  });
  assertEquals(t.results, [{ id: ID1, dead: [tok(1)] }]);
});

Deno.test("bad rows (an id that is no UUID, a token that is no token) send nothing", async () => {
  const t = await setup({
    rows: [[
      claim("not-a-uuid", [{ token: tok(1) }]),
      claim(ID2, [{ token: "x y; drop" }, { token: tok(2) }]),
    ]],
  });
  assertEquals(await drainCoachJoins(t.deps), {
    joins: 2,
    sent: 1,
    dead: 0,
    failed: 0,
  });
  assertEquals(t.net.calls.length, 1);
});

Deno.test("a failed OAuth exchange fails the tokens and still answers the database", async () => {
  const t = await setup({
    rows: [[claim(ID1, [{ token: tok(1) }, { token: tok(2) }])]],
  });
  t.deps.tokenSource = () => ({
    get: () => Promise.reject(new Error("boom " + ACCESS)),
    reset: () => {},
  });
  assertEquals(await drainCoachJoins(t.deps), {
    joins: 1,
    sent: 0,
    dead: 0,
    failed: 2,
  });
  assertEquals(t.results, [{ id: ID1, dead: [] }]);
});

Deno.test("the secret, the access token, the device tokens, the coach name and the id are in no log line and no result", async () => {
  const t = await setup({
    rows: [[claim(ID1, [{ token: tok(1) }, { token: tok(2) }])]],
    answer: (token) =>
      token === tok(1)
        ? new Response("secret message " + ACCESS, { status: 500 })
        : Response.json({ name: "m" }),
  });
  const { value, lines } = await logged(() => drainCoachJoins(t.deps));
  const everything = JSON.stringify(value) + lines.join("\n");
  for (
    const secret of [
      ACCESS,
      t.key.pem,
      t.key.secret,
      "device-token",
      "Sara",
      "Hassan",
      ID1,
      "secret message",
    ]
  ) {
    assert(!everything.includes(secret), `leaked: ${secret.slice(0, 8)}`);
  }
});
