import { assert, assertEquals } from "@std/assert";
import { type Deps, handleGuide, MAX_ANSWER } from "./handler.ts";
import type { ModelClient, ModelResult } from "./model.ts";

const GOOD = {
  q: "how do I change my plan?",
  lang: "en",
  screen: "home",
  actions: ["changePlan", "howToExercise", "gymNews"],
};

function post(body: unknown, headers: Record<string, string> = {}) {
  return new Request("https://x.test/guide", {
    method: "POST",
    headers: { "content-type": "application/json", ...headers },
    body: typeof body === "string" ? body : JSON.stringify(body),
  });
}

type Log = { quota: number; giveBack: number; model: number };

function setup(opts: {
  result?: ModelResult | (() => Promise<ModelResult>);
  quota?: "ok" | "limit" | "no_user";
  apiKey?: string | undefined;
  noModel?: boolean;
} = {}) {
  const log: Log = { quota: 0, giveBack: 0, model: 0 };
  const model: ModelClient = {
    answer(_input, signal) {
      log.model++;
      const r = opts.result ?? {
        kind: "ok",
        json: { answer: "Open Plan.", action: "changePlan", exercise_id: null },
      };
      if (typeof r === "function") {
        return Promise.race([
          r(),
          new Promise<ModelResult>((resolve) =>
            signal.addEventListener(
              "abort",
              () => resolve({ kind: "failed", reason: "timeout" }),
            )
          ),
        ]);
      }
      return Promise.resolve(r);
    },
  };
  const deps: Deps = {
    apiKey: "apiKey" in opts ? opts.apiKey : "k",
    model: opts.noModel ? null : model,
    takeQuota() {
      log.quota++;
      return Promise.resolve(opts.quota ?? "ok");
    },
    giveBack() {
      log.giveBack++;
      return Promise.resolve();
    },
  };
  return { deps, log };
}

async function run(req: Request, s = setup()) {
  const res = await handleGuide(req, s.deps);
  return { res, body: await res.json(), log: s.log };
}

Deno.test("success: 200 with answer, action, exercise_id and no give back", async () => {
  const { res, body, log } = await run(post(GOOD));
  assertEquals(res.status, 200);
  assertEquals(res.headers.get("content-type"), "application/json");
  assertEquals(body, {
    answer: "Open Plan.",
    action: "changePlan",
    exercise_id: null,
  });
  assertEquals(log, { quota: 1, giveBack: 0, model: 1 });
});

Deno.test("method other than POST is 405", async () => {
  const { res, body, log } = await run(
    new Request("https://x.test/guide", { method: "GET" }),
  );
  assertEquals(res.status, 405);
  assertEquals(body, { error: "method_not_allowed" });
  assertEquals(log, { quota: 0, giveBack: 0, model: 0 });
});

Deno.test("an invalid body never calls quota or model", async () => {
  for (
    const b of [
      "{not json",
      { ...GOOD, q: "" },
      { ...GOOD, actions: ["nope"] },
      { ...GOOD, summary: "x" },
      { ...GOOD, extra: 1 },
    ]
  ) {
    const { res, body, log } = await run(post(b));
    assertEquals(res.status, 400);
    assertEquals(body, { error: "invalid_request" });
    assertEquals(log, { quota: 0, giveBack: 0, model: 0 });
  }
});

Deno.test("a body over 8 KB is 413", async () => {
  const { res, body, log } = await run(post({ ...GOOD, q: "a".repeat(9000) }));
  assertEquals(res.status, 413);
  assertEquals(body, { error: "too_large" });
  assertEquals(log.quota, 0);
});

Deno.test("EEA, CH and UK are refused before the key and the quota", async () => {
  for (const c of ["DE", "fr", "GB", "CH", "NO", "ES"]) {
    const { res, body, log } = await run(
      post(GOOD, { "cf-ipcountry": c }),
      setup({ apiKey: undefined }),
    );
    assertEquals(res.status, 451, c);
    assertEquals(body, { error: "region" });
    assertEquals(log, { quota: 0, giveBack: 0, model: 0 });
  }
  for (const c of ["EG", "SA", "US", "XX", ""]) {
    const { res } = await run(post(GOOD, { "cf-ipcountry": c }));
    assertEquals(res.status, 200, c);
  }
});

Deno.test("no key is 503 before the quota", async () => {
  for (
    const s of [
      setup({ apiKey: undefined }),
      setup({ apiKey: "" }),
      setup({ noModel: true }),
    ]
  ) {
    const { res, body, log } = await run(post(GOOD), s);
    assertEquals(res.status, 503);
    assertEquals(body, { error: "not_configured" });
    assertEquals(log, { quota: 0, giveBack: 0, model: 0 });
  }
});

Deno.test("quota limit is 429 and the model is never called", async () => {
  const { res, body, log } = await run(post(GOOD), setup({ quota: "limit" }));
  assertEquals(res.status, 429);
  assertEquals(body, { error: "quota" });
  assertEquals(log, { quota: 1, giveBack: 0, model: 0 });
});

Deno.test("no user is 401 and the model is never called", async () => {
  const { res, body, log } = await run(post(GOOD), setup({ quota: "no_user" }));
  assertEquals(res.status, 401);
  assertEquals(body, { error: "unauthorized" });
  assertEquals(log, { quota: 1, giveBack: 0, model: 0 });
});

Deno.test("busy gives back once and is 429 busy", async () => {
  const { res, body, log } = await run(
    post(GOOD),
    setup({ result: { kind: "busy" } }),
  );
  assertEquals(res.status, 429);
  assertEquals(body, { error: "busy" });
  assertEquals(log, { quota: 1, giveBack: 1, model: 1 });
});

Deno.test("failed gives back once and is 502 model_failed", async () => {
  const { res, body, log } = await run(
    post(GOOD),
    setup({ result: { kind: "failed", reason: "http 400" } }),
  );
  assertEquals(res.status, 502);
  assertEquals(body, { error: "model_failed" });
  assertEquals(log, { quota: 1, giveBack: 1, model: 1 });
});

Deno.test("a model that throws is 502 and gives back once", async () => {
  const s = setup({ result: () => Promise.reject(new Error("boom")) });
  const { res, log } = await run(post(GOOD), s);
  assertEquals(res.status, 502);
  assertEquals(log.giveBack, 1);
});

Deno.test("the deadline is 504 timeout and gives back once", async () => {
  const realSetTimeout = globalThis.setTimeout;
  // Run the deadline timer at once; the fake model waits for the abort.
  globalThis.setTimeout =
    ((fn: () => void) => realSetTimeout(fn, 0)) as typeof setTimeout;
  try {
    const s = setup({ result: () => new Promise<ModelResult>(() => {}) });
    const { res, body, log } = await run(post(GOOD), s);
    assertEquals(res.status, 504);
    assertEquals(body, { error: "timeout" });
    assertEquals(log, { quota: 1, giveBack: 1, model: 1 });
  } finally {
    globalThis.setTimeout = realSetTimeout;
  }
});

Deno.test("an action not in the request becomes null, with its exercise", async () => {
  const s = setup({
    result: {
      kind: "ok",
      json: { answer: "ok", action: "backUp", exercise_id: "plank" },
    },
  });
  const { res, body } = await run(post(GOOD), s);
  assertEquals(res.status, 200);
  assertEquals(body, { answer: "ok", action: null, exercise_id: null });
});

Deno.test("an unknown action id becomes null", async () => {
  const s = setup({
    result: {
      kind: "ok",
      json: { answer: "ok", action: "profile_delete", exercise_id: null },
    },
  });
  assertEquals((await run(post(GOOD), s)).body.action, null);
});

Deno.test("exercise_id is kept only with howToExercise and a catalog id", async () => {
  const mk = (action: string | null, exercise_id: unknown) =>
    setup({
      result: { kind: "ok", json: { answer: "ok", action, exercise_id } },
    });
  assertEquals((await run(post(GOOD), mk("howToExercise", "plank"))).body, {
    answer: "ok",
    action: "howToExercise",
    exercise_id: "plank",
  });
  assertEquals(
    (await run(post(GOOD), mk("changePlan", "plank"))).body.exercise_id,
    null,
  );
  assertEquals(
    (await run(post(GOOD), mk(null, "plank"))).body.exercise_id,
    null,
  );
  assertEquals(
    (await run(post(GOOD), mk("howToExercise", "not_in_catalog"))).body
      .exercise_id,
    null,
  );
  assertEquals(
    (await run(post(GOOD), mk("howToExercise", 5))).body.exercise_id,
    null,
  );
  assertEquals(
    (await run(post(GOOD), mk("howToExercise", null))).body.exercise_id,
    null,
  );
});

Deno.test("the answer is trimmed, stripped and capped", async () => {
  const mk = (answer: unknown) =>
    setup({
      result: { kind: "ok", json: { answer, action: null, exercise_id: null } },
    });
  assertEquals(
    (await run(post(GOOD), mk("  hi\u0000 there\u202E\n  "))).body.answer,
    "hi there",
  );
  const long = (await run(post(GOOD), mk("x".repeat(1000)))).body.answer;
  assertEquals(long.length, MAX_ANSWER);
  const emoji = (await run(post(GOOD), mk("😀".repeat(1000)))).body.answer;
  assertEquals([...emoji].length, MAX_ANSWER);
});

Deno.test("an empty or non-string answer is 502 with a give back", async () => {
  for (const answer of ["", "   ", "\u0000\u202E", 5, null, { a: 1 }]) {
    const s = setup({
      result: { kind: "ok", json: { answer, action: null, exercise_id: null } },
    });
    const { res, body, log } = await run(post(GOOD), s);
    assertEquals(res.status, 502);
    assertEquals(body, { error: "model_failed" });
    assertEquals(log.giveBack, 1);
  }
  const s = setup({ result: { kind: "ok", json: "just text" } });
  const { res, log } = await run(post(GOOD), s);
  assertEquals(res.status, 502);
  assertEquals(log.giveBack, 1);
});

Deno.test("only one outcome word is logged, never the question", async () => {
  const lines: string[] = [];
  const original = console.log;
  console.log = (...a: unknown[]) => lines.push(a.join(" "));
  try {
    await run(post({ ...GOOD, q: "my secret question" }));
    await run(post({ ...GOOD, q: "" }));
  } finally {
    console.log = original;
  }
  assertEquals(lines, [
    '{"event":"guide","outcome":"ok"}',
    '{"event":"guide","outcome":"invalid_request"}',
  ]);
  assert(!lines.join("").includes("secret"));
});
