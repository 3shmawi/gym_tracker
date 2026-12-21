import { assert, assertEquals } from "@std/assert";
import { DEFAULT_MODEL, GeminiClient, pickModel } from "./model.ts";

const INPUT = { system: "SYS", user: "USER", schema: { type: "object" } };
const KEY = "test-key-123";

type Call = { url: string; init: RequestInit };

function okBody(text: string, status = "completed") {
  return {
    status,
    steps: [
      { type: "thought", content: [{ type: "text", text: "ignored" }] },
      { type: "model_output", content: [{ type: "text", text }] },
    ],
  };
}

function fakeFetch(responses: Array<Response | Error>) {
  const calls: Call[] = [];
  const fn = ((url: string | URL | Request, init?: RequestInit) => {
    calls.push({ url: String(url), init: init ?? {} });
    const next = responses.shift();
    if (next === undefined) throw new Error("no more responses");
    return next instanceof Error ? Promise.reject(next) : Promise.resolve(next);
  }) as typeof fetch;
  return { fn, calls };
}

const signal = () => new AbortController().signal;

Deno.test("the request: store false, key in a header and not in the URL", async () => {
  const { fn, calls } = fakeFetch([
    Response.json(okBody('{"answer":"hi","action":null,"exercise_id":null}')),
  ]);
  const res = await new GeminiClient(KEY, "gemini-x", fn).answer(
    INPUT,
    signal(),
  );
  assertEquals(res, {
    kind: "ok",
    json: { answer: "hi", action: null, exercise_id: null },
  });
  assertEquals(calls.length, 1);
  const { url, init } = calls[0];
  assertEquals(
    url,
    "https://generativelanguage.googleapis.com/v1beta/interactions",
  );
  assert(!url.includes(KEY));
  const headers = init.headers as Record<string, string>;
  assertEquals(headers["x-goog-api-key"], KEY);
  assertEquals(headers["content-type"], "application/json");
  assertEquals(init.method, "POST");
  const body = JSON.parse(init.body as string);
  assertEquals(body.store, false);
  assertEquals(body.model, "gemini-x");
  assertEquals(body.input, "USER");
  assertEquals(body.system_instruction, "SYS");
  assertEquals(body.response_format, {
    type: "text",
    mime_type: "application/json",
    schema: { type: "object" },
  });
  assertEquals(body.generation_config, {
    max_output_tokens: 400,
    thinking_level: "minimal",
  });
  assert(!(init.body as string).includes(KEY));
});

Deno.test("429 is busy and is not retried", async () => {
  const { fn, calls } = fakeFetch([
    new Response("{}", { status: 429 }),
    Response.json(okBody("{}")),
  ]);
  const res = await new GeminiClient(KEY, "m", fn).answer(INPUT, signal());
  assertEquals(res, { kind: "busy" });
  assertEquals(calls.length, 1);
});

Deno.test("a 500 is retried once, then failed", async () => {
  const { fn, calls } = fakeFetch([
    new Response("x", { status: 500 }),
    new Response("x", { status: 503 }),
    Response.json(okBody("{}")),
  ]);
  const res = await new GeminiClient(KEY, "m", fn).answer(INPUT, signal());
  assertEquals(res, { kind: "failed", reason: "http 503" });
  assertEquals(calls.length, 2);
});

Deno.test("a 500 then a good answer succeeds", async () => {
  const { fn, calls } = fakeFetch([
    new Response("x", { status: 500 }),
    Response.json(okBody('{"answer":"a"}')),
  ]);
  const res = await new GeminiClient(KEY, "m", fn).answer(INPUT, signal());
  assertEquals(res, { kind: "ok", json: { answer: "a" } });
  assertEquals(calls.length, 2);
});

Deno.test("a network error is retried once", async () => {
  const { fn, calls } = fakeFetch([
    new TypeError("network"),
    new TypeError("network"),
  ]);
  const res = await new GeminiClient(KEY, "m", fn).answer(INPUT, signal());
  assertEquals(res, { kind: "failed", reason: "network" });
  assertEquals(calls.length, 2);
});

Deno.test("another 4xx is failed without a retry", async () => {
  const { fn, calls } = fakeFetch([new Response("{}", { status: 400 })]);
  const res = await new GeminiClient(KEY, "m", fn).answer(INPUT, signal());
  assertEquals(res, { kind: "failed", reason: "http 400" });
  assertEquals(calls.length, 1);
});

Deno.test("malformed or incomplete replies are failed", async () => {
  const bodies: unknown[] = [
    "not json at all",
    okBody("not json"),
    okBody('{"answer":"a"}', "incomplete"),
    okBody('{"answer":"a"}', "failed"),
    { status: "completed", steps: [] },
    { status: "completed", steps: [{ type: "thought", content: [] }] },
    { status: "completed" },
    null,
  ];
  for (const b of bodies) {
    const res = typeof b === "string" ? new Response(b) : Response.json(b);
    const { fn } = fakeFetch([res]);
    const out = await new GeminiClient(KEY, "m", fn).answer(INPUT, signal());
    assertEquals(out.kind, "failed", JSON.stringify(b));
  }
});

Deno.test("a failure names its reason, never the reply text", async () => {
  const cases: [unknown, string][] = [
    ["not json at all", "bad json"],
    [okBody('{"answer":"a"}', "incomplete"), "status incomplete"],
    [{ status: "Secret text here!" }, "status unknown"],
    [{ status: "completed", steps: [] }, "no text"],
    [null, "not an object"],
  ];
  for (const [b, reason] of cases) {
    const res = typeof b === "string" ? new Response(b) : Response.json(b);
    const { fn } = fakeFetch([res]);
    const out = await new GeminiClient(KEY, "m", fn).answer(INPUT, signal());
    assertEquals(out, { kind: "failed", reason }, JSON.stringify(b));
  }
});

Deno.test("an aborted signal stops without a call", async () => {
  const c = new AbortController();
  c.abort();
  const { fn, calls } = fakeFetch([]);
  const res = await new GeminiClient(KEY, "m", fn).answer(INPUT, c.signal);
  assertEquals(res, { kind: "failed", reason: "timeout" });
  assertEquals(calls.length, 0);
});

Deno.test("pickModel accepts only gemini ids", () => {
  assertEquals(pickModel(undefined), DEFAULT_MODEL);
  assertEquals(pickModel("gemini-3.6-flash"), "gemini-3.6-flash");
  assertEquals(pickModel("gpt-5"), DEFAULT_MODEL);
  assertEquals(pickModel("gemini-x/../y"), DEFAULT_MODEL);
  assertEquals(pickModel("Gemini-3"), DEFAULT_MODEL);
  assertEquals(pickModel(""), DEFAULT_MODEL);
});
