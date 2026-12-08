import { assert, assertEquals } from "@std/assert";
import { type CheckResult, type Deps, handleReview } from "./handler.ts";

const EMAIL = "review@example.test";
const CODE = "QXZ7-RT2K 9MNP";
const ACCESS = "access-token-secret-value";
const REFRESH = "refresh-token-secret-value";

type Opts = {
  start?: () => Promise<boolean>;
  check?: () => Promise<CheckResult>;
  mint?: () => Promise<{ accessToken: string; refreshToken: string } | null>;
};

function setup(opts: Opts = {}) {
  const calls = {
    start: [] as string[],
    check: [] as { email: string; code: string; ip: string }[],
    mint: [] as string[],
  };
  const deps: Deps = {
    start: (email) => {
      calls.start.push(email);
      return (opts.start ?? (() => Promise.resolve(false)))();
    },
    check: (input) => {
      calls.check.push(input);
      return (opts.check ??
        (() => Promise.resolve({ result: "wrong", userId: null })))();
    },
    mint: (userId) => {
      calls.mint.push(userId);
      return (opts.mint ??
        (() =>
          Promise.resolve({ accessToken: ACCESS, refreshToken: REFRESH })))();
    },
  };
  return { deps, calls };
}

function post(body: unknown, headers: Record<string, string> = {}) {
  return new Request("https://example.test/review_sign_in", {
    method: "POST",
    headers: {
      "content-type": "application/json",
      "cf-connecting-ip": "203.0.113.50",
      ...headers,
    },
    body: typeof body === "string" ? body : JSON.stringify(body),
  });
}

/** Runs [fn] and returns everything written with console.log. */
async function captureLog(fn: () => Promise<void>): Promise<unknown[][]> {
  const original = console.log;
  const lines: unknown[][] = [];
  console.log = (...args: unknown[]) => {
    lines.push(args);
  };
  try {
    await fn();
  } finally {
    console.log = original;
  }
  return lines;
}

const OK_CHECK = () => Promise.resolve({ result: "ok", userId: "user-1" });

Deno.test("start: a non-review email gets review:false, same status", async () => {
  const { deps, calls } = setup();
  const res = await handleReview(
    post({ action: "start", email: "someone@else.test" }),
    deps,
  );
  assertEquals(res.status, 200);
  assertEquals(await res.json(), { ok: true, review: false });
  assertEquals(calls.start, ["someone@else.test"]);
  assertEquals(calls.mint.length, 0);
});

Deno.test("start: the email is trimmed and lower-cased; review:true when set", async () => {
  const { deps, calls } = setup({ start: () => Promise.resolve(true) });
  const res = await handleReview(
    post({ action: "start", email: `  ${EMAIL.toUpperCase()} ` }),
    deps,
  );
  assertEquals(res.status, 200);
  assertEquals(await res.json(), { ok: true, review: true });
  assertEquals(calls.start, [EMAIL]);
});

Deno.test("start: a database failure answers review:false (the app continues normally)", async () => {
  const { deps } = setup({ start: () => Promise.reject(new Error("db down")) });
  const res = await handleReview(
    post({ action: "start", email: EMAIL }),
    deps,
  );
  assertEquals(res.status, 200);
  assertEquals(await res.json(), { ok: true, review: false });
});

Deno.test("start: malformed but short emails get the same answer, not an error", async () => {
  for (const email of ["", "not an email", "a'; drop table x;--", "\u0000"]) {
    const { deps } = setup();
    const res = await handleReview(post({ action: "start", email }), deps);
    assertEquals(res.status, 200, email);
    assertEquals(await res.json(), { ok: true, review: false });
  }
});

Deno.test("path off: start says review:false, verify says 401 off", async () => {
  const { deps } = setup({
    check: () => Promise.resolve({ result: "off", userId: null }),
  });
  const start = await handleReview(
    post({ action: "start", email: EMAIL }),
    deps,
  );
  assertEquals(await start.json(), { ok: true, review: false });
  const verify = await handleReview(
    post({ action: "verify", email: EMAIL, code: CODE }),
    deps,
  );
  assertEquals(verify.status, 401);
  assertEquals(await verify.json(), { ok: false, error: "off" });
});

Deno.test("verify: wrong code is 401 wrong and mints nothing", async () => {
  const { deps, calls } = setup({
    check: () => Promise.resolve({ result: "wrong", userId: null }),
  });
  const res = await handleReview(
    post({ action: "verify", email: EMAIL, code: CODE }),
    deps,
  );
  assertEquals(res.status, 401);
  assertEquals(await res.json(), { ok: false, error: "wrong" });
  assertEquals(calls.mint.length, 0);
});

Deno.test("verify: throttled is 429 with retry-after and mints nothing", async () => {
  const { deps, calls } = setup({
    check: () => Promise.resolve({ result: "throttled", userId: null }),
  });
  const res = await handleReview(
    post({ action: "verify", email: EMAIL, code: CODE }),
    deps,
  );
  assertEquals(res.status, 429);
  assertEquals(res.headers.get("retry-after"), "600");
  assertEquals(await res.json(), { ok: false, error: "throttled" });
  assertEquals(calls.mint.length, 0);
});

Deno.test("verify: the code is normalized and the caller's address is passed on", async () => {
  const { deps, calls } = setup({ check: OK_CHECK });
  await handleReview(
    post({ action: "verify", email: ` ${EMAIL.toUpperCase()}`, code: CODE }),
    deps,
  );
  assertEquals(calls.check, [
    { email: EMAIL, code: "QXZ7RT2K9MNP", ip: "203.0.113.50" },
  ]);
});

Deno.test("verify: a right code answers 200 with exactly the two tokens", async () => {
  const { deps, calls } = setup({ check: OK_CHECK });
  const res = await handleReview(
    post({ action: "verify", email: EMAIL, code: CODE }),
    deps,
  );
  assertEquals(res.status, 200);
  assertEquals(await res.json(), {
    ok: true,
    access_token: ACCESS,
    refresh_token: REFRESH,
  });
  assertEquals(calls.mint, ["user-1"]);
});

Deno.test("generateLink (mint) is never reached without a match", async () => {
  const results: CheckResult[] = [
    { result: "wrong", userId: null },
    { result: "off", userId: null },
    { result: "throttled", userId: null },
    { result: "unknown_word", userId: "user-1" },
    // "ok" without a user id is not a match either
    { result: "ok", userId: null },
    // a user id with a failing result is not a match either
    { result: "wrong", userId: "user-1" },
  ];
  for (const r of results) {
    const { deps, calls } = setup({ check: () => Promise.resolve(r) });
    await handleReview(
      post({ action: "verify", email: EMAIL, code: CODE }),
      deps,
    );
    assertEquals(calls.mint.length, 0, JSON.stringify(r));
  }
  // start never mints either
  const { deps, calls } = setup({ start: () => Promise.resolve(true) });
  await handleReview(post({ action: "start", email: EMAIL }), deps);
  assertEquals(calls.mint.length, 0);
});

Deno.test("missing hashed_token / session (mint null) is 500 error", async () => {
  const { deps } = setup({
    check: OK_CHECK,
    mint: () => Promise.resolve(null),
  });
  const res = await handleReview(
    post({ action: "verify", email: EMAIL, code: CODE }),
    deps,
  );
  assertEquals(res.status, 500);
  assertEquals(await res.json(), { ok: false, error: "error" });
});

Deno.test("a database or Auth failure is 500 error", async () => {
  for (
    const opts of [
      { check: () => Promise.reject(new Error("db")) },
      { check: OK_CHECK, mint: () => Promise.reject(new Error("auth")) },
    ] as Opts[]
  ) {
    const { deps } = setup(opts);
    const res = await handleReview(
      post({ action: "verify", email: EMAIL, code: CODE }),
      deps,
    );
    assertEquals(res.status, 500);
    assertEquals(await res.json(), { ok: false, error: "error" });
  }
});

Deno.test("oversized or malformed input is 400 invalid before any database call", async () => {
  const bodies: unknown[] = [
    { action: "start", email: "a".repeat(255) },
    { action: "verify", email: EMAIL, code: "A".repeat(65) },
    { action: "verify", email: "a".repeat(255), code: CODE },
    { action: "other", email: EMAIL },
    { action: "start" },
    { action: "start", email: 5 },
    { action: "start", email: EMAIL, extra: 1 },
    { action: "verify", email: EMAIL },
    { action: "verify", email: EMAIL, code: "" },
    { action: "verify", email: EMAIL, code: " - " },
    { action: "verify", email: EMAIL, code: ["ABC"] },
    { email: EMAIL },
    [],
    null,
    "x".repeat(5000),
    "{not json",
  ];
  for (const body of bodies) {
    const { deps, calls } = setup({ check: OK_CHECK });
    const res = await handleReview(
      post(typeof body === "string" ? body : body),
      deps,
    );
    assertEquals(res.status, 400, JSON.stringify(body)?.slice(0, 60));
    assertEquals(await res.json(), { ok: false, error: "invalid" });
    assertEquals(
      calls.start.length + calls.check.length + calls.mint.length,
      0,
    );
  }
});

Deno.test("only POST with a JSON content type is served", async () => {
  const { deps } = setup();
  const get = await handleReview(
    new Request("https://example.test/review_sign_in"),
    deps,
  );
  assertEquals(get.status, 405);
  assertEquals(get.headers.get("allow"), "POST");
  const text = await handleReview(
    post("x", { "content-type": "text/plain" }),
    deps,
  );
  assertEquals(text.status, 415);
});

Deno.test("nothing is logged but the result word", async () => {
  const cases: { opts: Opts; body: unknown; word: string }[] = [
    {
      opts: { check: OK_CHECK },
      body: { action: "verify", email: EMAIL, code: CODE },
      word: "ok",
    },
    {
      opts: {},
      body: { action: "verify", email: EMAIL, code: CODE },
      word: "wrong",
    },
    {
      opts: { check: () => Promise.resolve({ result: "off", userId: null }) },
      body: { action: "verify", email: EMAIL, code: CODE },
      word: "off",
    },
    {
      opts: {
        check: () => Promise.resolve({ result: "throttled", userId: null }),
      },
      body: { action: "verify", email: EMAIL, code: CODE },
      word: "throttled",
    },
    { opts: {}, body: { action: "verify", email: EMAIL }, word: "invalid" },
    {
      opts: {
        check: () => Promise.reject(new Error(`${EMAIL} ${CODE} ${ACCESS}`)),
      },
      body: { action: "verify", email: EMAIL, code: CODE },
      word: "error",
    },
  ];
  for (const c of cases) {
    const { deps } = setup(c.opts);
    const lines = await captureLog(async () => {
      await handleReview(post(c.body), deps);
    });
    assertEquals(lines, [[c.word]], c.word);
  }
  // the start action logs nothing at all
  const { deps } = setup({ start: () => Promise.resolve(true) });
  const lines = await captureLog(async () => {
    await handleReview(post({ action: "start", email: EMAIL }), deps);
  });
  assert(lines.length === 0);
});
