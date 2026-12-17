import { assert, assertEquals } from "@std/assert";
import { type Caller, type Deps, handleNotify } from "./handler.ts";

const USER = "11111111-2222-4333-8444-555555555555";
const ANN = "0194a1b2-0000-7000-8000-0000000000b1";
const SECRET_TOKEN = "eyJhbGciOiJFUzI1NiJ9.very-secret-token.signature";

type Fakes = {
  caller?: Caller | null;
  owns?: boolean | "throw";
  configured?: boolean;
  drain?: () => Promise<unknown>;
  waitUntil?: boolean;
};

function setup(f: Fakes = {}) {
  const calls = { owns: [] as string[], drained: 0 };
  const background: Promise<unknown>[] = [];
  const deps: Deps = {
    authenticate: () =>
      Promise.resolve(
        f.caller === undefined ? { userId: USER, anonymous: false } : f.caller,
      ),
    ownsAnnouncement: (userId, id) => {
      calls.owns.push(`${userId}/${id}`);
      return f.owns === "throw"
        ? Promise.reject(new Error("db " + SECRET_TOKEN))
        : Promise.resolve(f.owns ?? true);
    },
    configured: () => f.configured ?? true,
    drain: () => {
      calls.drained++;
      return (f.drain ?? (() => Promise.resolve({ sent: 1 })))();
    },
  };
  if (f.waitUntil !== false) deps.waitUntil = (w) => background.push(w);
  return { deps, calls, background };
}

function post(
  body: unknown,
  headers: Record<string, string> = {},
  method = "POST",
) {
  return new Request("https://example.test/notify_members", {
    method,
    headers: {
      "content-type": "application/json",
      authorization: `Bearer ${SECRET_TOKEN}`,
      ...headers,
    },
    body: method === "GET"
      ? undefined
      : typeof body === "string"
      ? body
      : JSON.stringify(body),
  });
}

async function run(f: Fakes, req: Request) {
  const s = setup(f);
  const res = await handleNotify(req, s.deps);
  return { res, json: await res.json(), ...s };
}

Deno.test("the owner: 202 at once, the drain runs after the answer", async () => {
  let release!: () => void;
  const gate = new Promise<void>((r) => (release = r));
  let finished = false;
  const { res, json, calls, background } = await run({
    drain: async () => {
      await gate;
      finished = true;
      return {};
    },
  }, post({ announcement_id: ANN }));
  assertEquals(res.status, 202);
  assertEquals(json, { ok: true });
  assertEquals(calls.owns, [`${USER}/${ANN}`]);
  assertEquals(calls.drained, 1);
  assertEquals(finished, false, "the answer did not wait for the sending");
  release();
  await Promise.all(background);
  assert(finished);
});

Deno.test("a non-owner, an unknown announcement and a guest session get the same 403, and nothing is sent", async () => {
  const stranger = await run({ owns: false }, post({ announcement_id: ANN }));
  assertEquals(stranger.res.status, 403);
  assertEquals(stranger.json, { ok: false, error: "forbidden" });
  assertEquals(stranger.calls.drained, 0);

  const guest = await run(
    { caller: { userId: USER, anonymous: true } },
    post({ announcement_id: ANN }),
  );
  assertEquals(guest.res.status, 403);
  assertEquals(
    guest.calls.owns,
    [],
    "a guest session is refused before any lookup",
  );
  assertEquals(guest.calls.drained, 0);
});

Deno.test("signed out: 401, nothing looked up", async () => {
  const r = await run({ caller: null }, post({ announcement_id: ANN }));
  assertEquals(r.res.status, 401);
  assertEquals(r.json, { ok: false, error: "unauthorized" });
  assertEquals(r.calls.owns, []);
  assertEquals(r.calls.drained, 0);
});

Deno.test("without FCM_SERVICE_ACCOUNT: 200 push off, nothing is claimed; a non-owner is still 403", async () => {
  const off = await run(
    { configured: false },
    post({ announcement_id: ANN }),
  );
  assertEquals(off.res.status, 200);
  assertEquals(off.json, { ok: true, push: "off" });
  assertEquals(off.calls.drained, 0);

  const stranger = await run(
    { configured: false, owns: false },
    post({ announcement_id: ANN }),
  );
  assertEquals(stranger.res.status, 403);
});

Deno.test("bad requests: method, media type, size, shape", async () => {
  assertEquals((await run({}, post({}, {}, "GET"))).res.status, 405);
  assertEquals(
    (await run(
      {},
      post({ announcement_id: ANN }, { "content-type": "text/plain" }),
    ))
      .res.status,
    415,
  );
  assertEquals((await run({}, post("{not json"))).res.status, 400);
  assertEquals(
    (await run({}, post({ announcement_id: ANN, pad: "x".repeat(2000) }))).res
      .status,
    413,
  );
  for (
    const body of [
      {},
      [],
      null,
      "text",
      { announcement_id: 5 },
      { announcement_id: "not-a-uuid" },
      { announcement_id: ANN.toUpperCase() },
      { announcement_id: `${ANN}'; drop table x; --` },
      { announcement_id: ANN, gym_id: ANN },
      { id: ANN },
    ]
  ) {
    const r = await run({}, post(JSON.stringify(body)));
    assertEquals(r.res.status, 400, JSON.stringify(body));
    assertEquals(r.calls.owns, []);
    assertEquals(r.calls.drained, 0);
  }
});

Deno.test("a failing owner check is a plain 500; a failing drain still answers 202 and logs a fixed word", async () => {
  const lines: string[] = [];
  const original = console.error;
  console.error = (...args: unknown[]) => lines.push(args.join(" "));
  try {
    const bad = await run({ owns: "throw" }, post({ announcement_id: ANN }));
    assertEquals(bad.res.status, 500);
    assertEquals(bad.json, { ok: false, error: "server_error" });

    const failing = await run({
      drain: () => Promise.reject(new Error("secret " + SECRET_TOKEN)),
    }, post({ announcement_id: ANN }));
    await Promise.all(failing.background);
    assertEquals(failing.res.status, 202);
  } finally {
    console.error = original;
  }
  assert(lines.length >= 2);
  assert(!lines.join("\n").includes(SECRET_TOKEN));
  assert(!lines.join("\n").includes(ANN));
});

Deno.test("without waitUntil the answer comes after the drain", async () => {
  const { res, calls } = await run(
    { waitUntil: false },
    post({ announcement_id: ANN }),
  );
  assertEquals(res.status, 202);
  assertEquals(calls.drained, 1);
});

Deno.test("no reply carries the token or an id of the caller", async () => {
  for (const f of [{}, { owns: false }, { configured: false }]) {
    const r = await run(f, post({ announcement_id: ANN }));
    const text = JSON.stringify(r.json);
    assert(!text.includes(SECRET_TOKEN));
    assert(!text.includes(USER));
  }
});
