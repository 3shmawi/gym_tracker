import { assert, assertEquals } from "@std/assert";
import {
  type Caller,
  type Deps,
  handleNotify,
  type TestTokens,
} from "./handler.ts";
import { type AnnouncementClaim, messageFor } from "./drain.ts";
import {
  cleanText,
  sendTestPush,
  testMessageFor,
  testRequestOf,
} from "./test_send.ts";
import { makeKey, recordingFetch } from "./testkit.ts";

const USER = "11111111-2222-4333-8444-555555555555";
const GYM = "0194a1b2-0000-7000-8000-0000000000a1";
const SECRET = "eyJhbGciOiJFUzI1NiJ9.very-secret-token.signature";
const TOKEN_A = "fcm-token-aaaaaaaaaa:APA91b-one";
const TOKEN_B = "fcm-token-bbbbbbbbbb:APA91b-two";
const ACCESS = "ya29.test-access-token";

type Fakes = {
  caller?: Caller;
  configured?: boolean;
  tokens?: TestTokens | "throw";
  send?: () => Promise<{ devices: number; sent: number }>;
};

function setup(f: Fakes = {}) {
  const calls = {
    tokens: [] as string[],
    sent: [] as { gym: string; name: string; title: string; body: string }[],
    drained: 0,
  };
  const deps: Deps = {
    authenticate: () =>
      Promise.resolve(f.caller ?? { userId: USER, anonymous: false }),
    ownsAnnouncement: () => Promise.resolve(true),
    configured: () => f.configured ?? true,
    drain: () => {
      calls.drained++;
      return Promise.resolve({});
    },
    testTokens: (userId, gymId) => {
      calls.tokens.push(`${userId}/${gymId}`);
      if (f.tokens === "throw") return Promise.reject(new Error(SECRET));
      return Promise.resolve(
        f.tokens ?? { result: "ok", tokens: [TOKEN_A, TOKEN_B], gymName: "G" },
      );
    },
    sendTest: (gym, title, body) => {
      calls.sent.push({ gym: gym.id, name: gym.name, title, body });
      return (f.send ?? (() => Promise.resolve({ devices: 2, sent: 2 })))();
    },
  };
  return { deps, calls };
}

function post(body: unknown, headers: Record<string, string> = {}) {
  return new Request("https://example.test/notify_members", {
    method: "POST",
    headers: {
      "content-type": "application/json",
      authorization: `Bearer ${SECRET}`,
      ...headers,
    },
    body: typeof body === "string" ? body : JSON.stringify(body),
  });
}

const test = (over: Record<string, unknown> = {}) => ({
  test: {
    gym_id: GYM,
    title: "Closed Friday",
    body: "Back on Saturday",
    ...over,
  },
});

async function run(f: Fakes, req: Request) {
  const s = setup(f);
  const res = await handleNotify(req, s.deps);
  return { res, json: await res.json(), ...s };
}

Deno.test("test send: the owner's phones get it, counts come back, no drain runs", async () => {
  const r = await run(
    {},
    post(test({ title: "  Closed\tFriday ", body: "A  \n\n\n\nB" })),
  );
  assertEquals(r.res.status, 200);
  assertEquals(r.json, { ok: true, devices: 2, sent: 2 });
  assertEquals(r.calls.tokens, [`${USER}/${GYM}`]);
  assertEquals(r.calls.sent, [
    { gym: GYM, name: "G", title: "Closed Friday", body: "A\n\nB" },
  ]);
  assertEquals(r.calls.drained, 0);
});

Deno.test("test send: a long Arabic message fits the body limit", async () => {
  const body = "ا".repeat(500);
  const r = await run({}, post(test({ title: "ت".repeat(60), body })));
  assertEquals(r.res.status, 200);
  assertEquals(r.json.ok, true);
  const tooLong = await run({}, post(test({ body: "ا".repeat(501) })));
  assertEquals(tooLong.res.status, 400);
  assertEquals(tooLong.json, { ok: false, error: "invalid" });
});

Deno.test("test send: forbidden, throttled, no devices, push off, failures", async () => {
  const forbidden = await run(
    { tokens: { result: "forbidden" } },
    post(test()),
  );
  assertEquals(forbidden.res.status, 403);
  assertEquals(forbidden.json, { ok: false, error: "forbidden" });
  assertEquals(forbidden.calls.sent, []);

  const guest = await run(
    { caller: { userId: USER, anonymous: true } },
    post(test()),
  );
  assertEquals(guest.res.status, 403);
  assertEquals(
    guest.calls.tokens,
    [],
    "a guest session is refused before any lookup",
  );

  const throttled = await run(
    { tokens: { result: "throttled", retryAt: "2026-12-18T10:00:00+00:00" } },
    post(test()),
  );
  assertEquals(throttled.res.status, 200);
  assertEquals(throttled.json, {
    ok: false,
    error: "throttled",
    retry_at: "2026-12-18T10:00:00+00:00",
  });

  const none = await run({ tokens: { result: "no_devices" } }, post(test()));
  assertEquals(none.json, { ok: false, error: "no_devices" });
  assertEquals(none.calls.sent, []);

  const off = await run({ configured: false }, post(test()));
  assertEquals(off.json, { ok: false, error: "push_off" });
  assertEquals(off.calls.tokens, [], "nothing is used up while push is off");

  const lines: string[] = [];
  const original = console.error;
  console.error = (...a: unknown[]) => lines.push(a.join(" "));
  try {
    const down = await run({ tokens: "throw" }, post(test()));
    assertEquals(down.res.status, 500);
    assertEquals(down.json, { ok: false, error: "server_error" });
    const failing = await run(
      { send: () => Promise.reject(new Error(SECRET + TOKEN_A)) },
      post(test()),
    );
    assertEquals(failing.res.status, 500);
    assertEquals(failing.json, { ok: false, error: "server_error" });
  } finally {
    console.error = original;
  }
  assert(lines.length === 2);
  for (const line of lines) {
    assert(
      !line.includes(SECRET) && !line.includes(TOKEN_A) &&
        !line.includes("Closed"),
    );
  }
});

Deno.test("test send: hostile and malformed input is invalid, nothing is looked up", async () => {
  const bad: unknown[] = [
    test({ title: "" }),
    test({ body: "" }),
    test({ title: "   " }),
    test({ title: "\u202E\u200B\u0007" }),
    test({ title: "x".repeat(61) }),
    test({ body: "x".repeat(501) }),
    test({ title: 5 }),
    test({ body: null }),
    test({ title: ["a"] }),
    test({ body: { a: 1 } }),
    test({ gym_id: "not-a-uuid" }),
    test({ gym_id: GYM.toUpperCase() }),
    test({ gym_id: `${GYM}'; drop table x; --` }),
    test({ gym_id: 7 }),
    test({ extra: 1 }),
    { test: null },
    { test: [] },
    { test: "text" },
    { test: { gym_id: GYM, title: "T" } },
  ];
  for (const body of bad) {
    const r = await run({}, post(JSON.stringify(body)));
    assertEquals(r.res.status, 400, JSON.stringify(body).slice(0, 80));
    assertEquals(r.json, { ok: false, error: "invalid" });
    assertEquals(r.calls.tokens, []);
    assertEquals(r.calls.sent, []);
  }
  // Two shapes at once is neither shape.
  const both = await run({}, post({ test: test().test, announcement_id: GYM }));
  assertEquals(both.res.status, 400);
  assertEquals(both.calls.tokens, []);
  // Injection-like text is plain text: it is sent as written.
  const html = await run(
    {},
    post(
      test({
        title: "<b>Hi</b>",
        body: "'; drop table x; -- <script>1</script>",
      }),
    ),
  );
  assertEquals(html.json.ok, true);
  assertEquals(html.calls.sent[0].title, "<b>Hi</b>");
});

Deno.test("the other shapes keep their small size limit, a test may be bigger", async () => {
  const big = await run(
    {},
    post({ announcement_id: GYM, pad: "x".repeat(2000) }),
  );
  assertEquals(big.res.status, 413);
  const huge = await run({}, post(test({ body: "x".repeat(5000) })));
  assertEquals(huge.res.status, 413);
});

Deno.test("cleanText follows the announcement rules", () => {
  assertEquals(cleanText("  a\tb  ", true), "a b");
  assertEquals(cleanText("a\nb", true), "a b");
  assertEquals(cleanText("a \r\n\r\n\r\n\r\nb  ", false), "a\n\nb");
  assertEquals(cleanText("\u202Eab\u200B", true), "ab");
  assertEquals(cleanText("😀".repeat(60), true), "😀".repeat(60));
  assertEquals(cleanText("😀".repeat(61), true), null);
  assertEquals(cleanText(undefined, true), null);
  assertEquals(testRequestOf(test()), {
    gymId: GYM,
    title: "Closed Friday",
    body: "Back on Saturday",
  });
});

Deno.test("the test notification looks like the real one, marked as a test", () => {
  const row: AnnouncementClaim = {
    id: GYM,
    gym_id: GYM,
    gym_name: "Power Gym",
    title: "Closed Friday",
    body: "x".repeat(300),
    tokens: [],
  };
  const real = messageFor(row, TOKEN_A).message;
  const mine = testMessageFor(
    { id: GYM, name: "Power Gym" },
    "Closed Friday",
    "x".repeat(300),
    TOKEN_A,
  ).message;
  assertEquals(mine.notification, real.notification);
  assertEquals(mine.apns, real.apns);
  assertEquals(mine.android, real.android);
  assertEquals(mine.token, TOKEN_A);
  assertEquals(mine.data, { type: "announcement_test", gym_id: GYM });
});

Deno.test("sendTestPush: one message per token, dead tokens dropped, counts only", async () => {
  const key = await makeKey();
  const net = recordingFetch((call) => {
    const sent = JSON.parse(String(call.init.body)).message.token;
    return sent === TOKEN_B
      ? new Response(
        JSON.stringify({
          error: {
            status: "NOT_FOUND",
            details: [{ errorCode: "UNREGISTERED" }],
          },
        }),
        { status: 404 },
      )
      : new Response("{}", { status: 200 });
  });
  const dropped: string[][] = [];
  const done = await sendTestPush(
    {
      serviceAccount: () => key.secret,
      fetch: net.fn,
      now: () => 1_000,
      dropTokens: (t) => {
        dropped.push(t);
        return Promise.resolve();
      },
      tokenSource: () => ({
        get: () => Promise.resolve(ACCESS),
        reset: () => {},
      }),
    },
    { id: GYM, name: "G" },
    "T",
    "B",
    [
      { token: TOKEN_A },
      { token: TOKEN_B },
      { token: "bad token!" },
      { token: TOKEN_A },
    ],
  );
  assertEquals(done, { devices: 2, sent: 1 });
  assertEquals(net.calls.length, 2);
  assertEquals(dropped, [[TOKEN_B]]);
  assertEquals(
    (net.calls[0].init.headers as Record<string, string>).authorization,
    `Bearer ${ACCESS}`,
  );

  const none = await sendTestPush(
    {
      serviceAccount: () => key.secret,
      fetch: net.fn,
      now: () => 1_000,
      dropTokens: () => Promise.resolve(),
    },
    { id: GYM, name: "G" },
    "T",
    "B",
    [],
  );
  assertEquals(none, { devices: 0, sent: 0 });

  const oauthDown = await sendTestPush(
    {
      serviceAccount: () => key.secret,
      fetch: net.fn,
      now: () => 1_000,
      dropTokens: () => Promise.resolve(),
      tokenSource: () => ({
        get: () => Promise.reject(new Error("down")),
        reset: () => {},
      }),
    },
    { id: GYM, name: "G" },
    "T",
    "B",
    [{ token: TOKEN_A }],
  );
  assertEquals(oauthDown, { devices: 1, sent: 0 });
});
