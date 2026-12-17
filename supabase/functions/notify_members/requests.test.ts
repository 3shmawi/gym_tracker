import { assert, assertEquals } from "@std/assert";
import {
  drainMemberRequests,
  type RequestClaim,
  type RequestDeps,
  requestMessage,
  requestText,
} from "./requests.ts";
import { makeKey, PROJECT, recordingFetch } from "./testkit.ts";

const GYM = "0194a1b2-0000-7000-8000-0000000000a1";
const ID1 = "0194a1b2-0000-7000-8000-0000000000c1";
const ID2 = "0194a1b2-0000-7000-8000-0000000000c2";
const NOW = Date.parse("2026-12-15T12:00:00Z");
const ACCESS = "ya29.very-secret-access-token";
const tok = (n: number) => `device-token-${String(n).padStart(4, "0")}`;

function claim(
  id: string,
  kind: string,
  status: string,
  tokens: { token: string; lang?: string }[],
  over: Partial<RequestClaim> = {},
): RequestClaim {
  return {
    id,
    gym_id: GYM,
    gym_name: "Iron House",
    kind,
    status,
    tokens,
    ...over,
  };
}

type Setup = {
  rows?: RequestClaim[][];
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
  const deps: RequestDeps = {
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

Deno.test("texts: English and Egyptian Arabic for every kind and state", () => {
  assertEquals(requestText("renew", "accepted", "en"), "Renewal accepted");
  assertEquals(requestText("renew", "accepted", "ar"), "اتقبل طلب التجديد");
  assertEquals(requestText("renew", "done", "en"), "Renewal applied");
  assertEquals(requestText("renew", "declined", "en"), "Request declined");
  assertEquals(
    requestText("renew", "failed", "en"),
    "We couldn't apply your request: the gym will contact you",
  );
  assertEquals(
    requestText("freeze", "accepted", "en"),
    "Freeze request accepted",
  );
  assertEquals(
    requestText("freeze", "done", "en"),
    "Your subscription is frozen",
  );
  for (const kind of ["renew", "freeze"]) {
    for (const status of ["accepted", "done", "declined", "failed"]) {
      for (const lang of ["en", "ar"]) {
        const text = requestText(kind, status, lang);
        assert(text !== null && text.length > 0, `${kind} ${status} ${lang}`);
      }
      assert(
        requestText(kind, status, "ar") !== requestText(kind, status, "en"),
        `${kind} ${status}`,
      );
    }
  }
});

Deno.test("texts: an unknown language is English; an unknown state or kind has none", () => {
  assertEquals(requestText("renew", "accepted", "fr"), "Renewal accepted");
  assertEquals(requestText("renew", "accepted", undefined), "Renewal accepted");
  for (
    const [kind, status] of [
      ["renew", "pending"],
      ["renew", "checking"],
      ["renew", "closed"],
      ["renew", "__proto__"],
      ["gift", "accepted"],
      ["toString", "accepted"],
    ]
  ) {
    assertEquals(requestText(kind, status, "en"), null, `${kind} ${status}`);
  }
});

Deno.test("requestMessage: the exact FCM HTTP v1 shape, no payer, no amount, no name", () => {
  const msg = requestMessage(
    claim(ID1, "renew", "accepted", [], { gym_name: "G".repeat(100) }),
    tok(1),
    "ar",
  )!;
  assertEquals(msg.message.token, tok(1));
  assertEquals(msg.message.notification.title, "G".repeat(60));
  assertEquals(msg.message.notification.body, "اتقبل طلب التجديد");
  assertEquals(msg.message.data, {
    type: "member_request",
    id: ID1,
    gym_id: GYM,
  });
  assertEquals(msg.message.apns, {
    payload: {
      aps: {
        alert: { title: "G".repeat(60), body: "اتقبل طلب التجديد" },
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
  assertEquals(
    requestMessage(claim(ID1, "renew", "pending", []), tok(1), "en"),
    null,
  );
});

Deno.test("not configured: nothing is claimed, nothing is sent", async () => {
  for (const secret of [undefined, "", "  ", "not json"]) {
    const t = await setup({
      rows: [[claim(ID1, "renew", "accepted", [{ token: tok(1) }])]],
      secret,
    });
    assertEquals(await drainMemberRequests(t.deps), {
      skipped: "not_configured",
    });
    assertEquals(t.claims(), 0);
    assertEquals(t.net.calls.length, 0);
  }
});

Deno.test("every token of the person gets the text in its own language", async () => {
  const t = await setup({
    rows: [[
      claim(ID1, "renew", "accepted", [
        { token: tok(1), lang: "en" },
        { token: tok(2), lang: "ar" },
        { token: tok(3) },
      ]),
    ]],
  });
  const { value, lines } = await logged(() => drainMemberRequests(t.deps));
  assertEquals(value, { requests: 1, sent: 3, dead: 0, failed: 0 });
  assertEquals(t.net.calls.length, 3);
  const bodies = t.net.calls.map((c) => {
    const m = JSON.parse(c.init.body as string).message;
    return `${m.token}:${m.notification.body}`;
  }).sort();
  assertEquals(bodies, [
    `${tok(1)}:Renewal accepted`,
    `${tok(2)}:اتقبل طلب التجديد`,
    `${tok(3)}:Renewal accepted`,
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
  assertEquals(lines, ["member_requests requests=1 sent=3 dead=0 failed=0"]);
});

Deno.test("claim once: a second drain finds nothing", async () => {
  const t = await setup({
    rows: [[claim(ID1, "freeze", "done", [{ token: tok(1) }])]],
  });
  await drainMemberRequests(t.deps);
  assertEquals(await drainMemberRequests(t.deps), {
    requests: 0,
    sent: 0,
    dead: 0,
    failed: 0,
  });
  assertEquals(t.net.calls.length, 1);
});

Deno.test("a request without tokens, or in a state with no text, is answered and sends nothing", async () => {
  const t = await setup({
    rows: [[
      claim(ID1, "renew", "declined", []),
      claim(ID2, "renew", "closed", [{ token: tok(1) }]),
    ]],
  });
  assertEquals(await drainMemberRequests(t.deps), {
    requests: 2,
    sent: 0,
    dead: 0,
    failed: 0,
  });
  assertEquals(t.net.calls.length, 0);
  assertEquals(t.results, [{ id: ID1, dead: [] }, { id: ID2, dead: [] }]);
});

Deno.test("a dead token is reported; other failures are counted and never reported dead", async () => {
  const t = await setup({
    rows: [[
      claim(ID1, "renew", "done", [
        { token: tok(1) },
        { token: tok(2) },
        { token: tok(3) },
      ]),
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
  assertEquals(await drainMemberRequests(t.deps), {
    requests: 1,
    sent: 1,
    dead: 1,
    failed: 1,
  });
  assertEquals(t.results, [{ id: ID1, dead: [tok(1)] }]);
});

Deno.test("bad rows (an id that is no UUID, a token that is no token) send nothing", async () => {
  const t = await setup({
    rows: [[
      claim("not-a-uuid", "renew", "done", [{ token: tok(1) }]),
      claim(ID2, "renew", "done", [{ token: "x y; drop" }, { token: tok(2) }]),
    ]],
  });
  const value = await drainMemberRequests(t.deps);
  assertEquals(value, { requests: 2, sent: 1, dead: 0, failed: 0 });
  assertEquals(t.net.calls.length, 1);
});

Deno.test("a failed OAuth exchange fails the tokens and still answers the database", async () => {
  const t = await setup({
    rows: [[
      claim(ID1, "renew", "done", [{ token: tok(1) }, { token: tok(2) }]),
    ]],
  });
  t.deps.tokenSource = () => ({
    get: () => Promise.reject(new Error("boom " + ACCESS)),
    reset: () => {},
  });
  assertEquals(await drainMemberRequests(t.deps), {
    requests: 1,
    sent: 0,
    dead: 0,
    failed: 2,
  });
  assertEquals(t.net.calls.length, 0);
  assertEquals(t.results, [{ id: ID1, dead: [] }]);
});

Deno.test("the secret, the access token, the device tokens, the gym and the id are in no log line and no result", async () => {
  const t = await setup({
    rows: [[
      claim(ID1, "renew", "failed", [{ token: tok(1) }, { token: tok(2) }]),
    ]],
    answer: (token) =>
      token === tok(1)
        ? new Response("secret message " + ACCESS, { status: 500 })
        : Response.json({ name: "m" }),
  });
  const { value, lines } = await logged(() => drainMemberRequests(t.deps));
  const everything = JSON.stringify(value) + lines.join("\n");
  for (
    const secret of [
      ACCESS,
      t.key.pem,
      t.key.secret,
      "device-token",
      "Iron House",
      ID1,
      "secret message",
      "couldn't",
    ]
  ) {
    assert(!everything.includes(secret), `leaked: ${secret.slice(0, 8)}`);
  }
});
