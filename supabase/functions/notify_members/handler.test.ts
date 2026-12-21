import { assert, assertEquals } from "@std/assert";
import {
  ALLOWED_ORIGINS,
  type Caller,
  coachMessageIdOf,
  coachRequestIdOf,
  type Deps,
  handleNotify,
  messageIdOf,
  preflight,
  requestIdOf,
  withCors,
} from "./handler.ts";

const USER = "11111111-2222-4333-8444-555555555555";
const ANN = "0194a1b2-0000-7000-8000-0000000000b1";
const REQ = "0194a1b2-0000-7000-8000-0000000000c1";
const COACH_REQ = "0194a1b2-0000-7000-8000-0000000000d1";
const COACH_MSG = "0194a1b2-0000-7000-8000-0000000000e1";
const MSG = "0194a1b2-0000-7000-8000-0000000000f1";
const SECRET_TOKEN = "eyJhbGciOiJFUzI1NiJ9.very-secret-token.signature";

type Fakes = {
  caller?: Caller | null;
  owns?: boolean | "throw";
  ownsRequest?: boolean | "throw" | "absent";
  ownsCoachRequest?: boolean | "throw" | "absent";
  ownsCoachMessage?: boolean | "throw" | "absent";
  sentMessage?: "client" | "coach" | null | "throw" | "absent";
  webPush?: boolean;
  configured?: boolean;
  drain?: () => Promise<unknown>;
  waitUntil?: boolean;
};

function setup(f: Fakes = {}) {
  const calls = {
    owns: [] as string[],
    ownsRequest: [] as string[],
    ownsCoachRequest: [] as string[],
    ownsCoachMessage: [] as string[],
    drained: 0,
    webDrained: 0,
    sent: [] as string[],
  };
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
    ownsRequest: f.ownsRequest === "absent" ? undefined : (userId, id) => {
      calls.ownsRequest.push(`${userId}/${id}`);
      return f.ownsRequest === "throw"
        ? Promise.reject(new Error("db " + SECRET_TOKEN))
        : Promise.resolve(f.ownsRequest !== false);
    },
    ownsCoachRequest: f.ownsCoachRequest === "absent"
      ? undefined
      : (userId, id) => {
        calls.ownsCoachRequest.push(`${userId}/${id}`);
        return f.ownsCoachRequest === "throw"
          ? Promise.reject(new Error("db " + SECRET_TOKEN))
          : Promise.resolve(f.ownsCoachRequest !== false);
      },
    ownsCoachMessage: f.ownsCoachMessage === "absent"
      ? undefined
      : (userId, id) => {
        calls.ownsCoachMessage.push(`${userId}/${id}`);
        return f.ownsCoachMessage === "throw"
          ? Promise.reject(new Error("db " + SECRET_TOKEN))
          : Promise.resolve(f.ownsCoachMessage !== false);
      },
    sentMessage: f.sentMessage === "absent" ? undefined : (userId, id) => {
      calls.sent.push(`${userId}/${id}`);
      if (f.sentMessage === "throw") {
        return Promise.reject(new Error("db " + SECRET_TOKEN));
      }
      return Promise.resolve(
        f.sentMessage === undefined
          ? "client"
          : (f.sentMessage as "client" | "coach" | null),
      );
    },
    webPushConfigured: () => f.webPush ?? true,
    drainWebPush: () => {
      calls.webDrained++;
      return Promise.resolve({ sent: 1 });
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

Deno.test("requestIdOf: exactly one key, a lower-case UUID", () => {
  assertEquals(requestIdOf({ request_id: REQ }), REQ);
  for (
    const body of [
      {},
      [],
      null,
      "text",
      { request_id: 5 },
      { request_id: "not-a-uuid" },
      { request_id: REQ.toUpperCase() },
      { request_id: `${REQ}'; drop table x; --` },
      { request_id: REQ, announcement_id: ANN },
      { request_id: REQ, gym_id: REQ },
      { announcement_id: ANN },
    ]
  ) {
    assertEquals(requestIdOf(body), null, JSON.stringify(body));
  }
});

Deno.test("the owner of the request's gym: 202 at once, the drain runs", async () => {
  const r = await run({}, post({ request_id: REQ }));
  assertEquals(r.res.status, 202);
  assertEquals(r.calls.ownsRequest, [`${USER}/${REQ}`]);
  assertEquals(r.calls.owns, []);
  await Promise.all(r.background);
  assertEquals(r.calls.drained, 1);
});

Deno.test("a request id: non-owner, unknown request and guest are the same 403; nothing is sent", async () => {
  const notOwner = await run({ ownsRequest: false }, post({ request_id: REQ }));
  assertEquals(notOwner.res.status, 403);
  assertEquals(notOwner.json, { ok: false, error: "forbidden" });
  const guest = await run(
    { caller: { userId: USER, anonymous: true } },
    post({ request_id: REQ }),
  );
  assertEquals(guest.res.status, 403);
  assertEquals(guest.calls.ownsRequest, []);
  for (const r of [notOwner, guest]) {
    assertEquals(r.calls.drained, 0);
  }
});

Deno.test("a request id: a failing check is a plain 500; without the check it is a bad request; off means push off", async () => {
  const lines: string[] = [];
  const original = console.error;
  console.error = (...args: unknown[]) => lines.push(args.join(" "));
  try {
    const boom = await run({ ownsRequest: "throw" }, post({ request_id: REQ }));
    assertEquals(boom.res.status, 500);
    assertEquals(boom.json, { ok: false, error: "server_error" });
    assert(!lines.join("\n").includes(SECRET_TOKEN));
  } finally {
    console.error = original;
  }
  const absent = await run(
    { ownsRequest: "absent" },
    post({ request_id: REQ }),
  );
  assertEquals(absent.res.status, 400);
  const off = await run({ configured: false }, post({ request_id: REQ }));
  assertEquals(off.res.status, 200);
  assertEquals(off.json, { ok: true, push: "off" });
  assertEquals(off.calls.drained, 0);
});

Deno.test("coachRequestIdOf: exactly one key, a lower-case UUID", () => {
  assertEquals(coachRequestIdOf({ coach_request_id: COACH_REQ }), COACH_REQ);
  for (
    const body of [
      null,
      [],
      "x",
      {},
      { coach_request_id: 5 },
      { coach_request_id: "not-a-uuid" },
      { coach_request_id: COACH_REQ.toUpperCase() },
      { coach_request_id: `${COACH_REQ}'; drop table x; --` },
      { coach_request_id: COACH_REQ, announcement_id: ANN },
      { coach_request_id: COACH_REQ, gym_id: COACH_REQ },
      { request_id: COACH_REQ },
    ]
  ) {
    assertEquals(coachRequestIdOf(body), null, JSON.stringify(body));
  }
});

Deno.test("a coach request id: the space owner gets 202 at once and the drain runs", async () => {
  const r = await run({}, post({ coach_request_id: COACH_REQ }));
  assertEquals(r.res.status, 202);
  assertEquals(r.calls.ownsCoachRequest, [`${USER}/${COACH_REQ}`]);
  assertEquals(r.calls.owns, []);
  assertEquals(r.calls.ownsRequest, []);
  await Promise.all(r.background);
  assertEquals(r.calls.drained, 1);
});

Deno.test("a coach request id: non-owner, unknown request and guest are the same 403; extra keys are 400", async () => {
  const notOwner = await run(
    { ownsCoachRequest: false },
    post({ coach_request_id: COACH_REQ }),
  );
  assertEquals(notOwner.res.status, 403);
  assertEquals(notOwner.json, { ok: false, error: "forbidden" });
  const guest = await run(
    { caller: { userId: USER, anonymous: true } },
    post({ coach_request_id: COACH_REQ }),
  );
  assertEquals(guest.res.status, 403);
  assertEquals(guest.calls.ownsCoachRequest, []);
  const extra = await run(
    {},
    post({ coach_request_id: COACH_REQ, announcement_id: ANN }),
  );
  assertEquals(extra.res.status, 400);
  for (const r of [notOwner, guest, extra]) assertEquals(r.calls.drained, 0);
});

Deno.test("a coach request id: a failing check is a plain 500; without the check it is a bad request; off means push off", async () => {
  const lines: string[] = [];
  const original = console.error;
  console.error = (...args: unknown[]) => lines.push(args.join(" "));
  try {
    const boom = await run(
      { ownsCoachRequest: "throw" },
      post({ coach_request_id: COACH_REQ }),
    );
    assertEquals(boom.res.status, 500);
    assertEquals(boom.json, { ok: false, error: "server_error" });
    assert(!lines.join("\n").includes(SECRET_TOKEN));
  } finally {
    console.error = original;
  }
  const absent = await run(
    { ownsCoachRequest: "absent" },
    post({ coach_request_id: COACH_REQ }),
  );
  assertEquals(absent.res.status, 400);
  const off = await run(
    { configured: false },
    post({ coach_request_id: COACH_REQ }),
  );
  assertEquals(off.res.status, 200);
  assertEquals(off.json, { ok: true, push: "off" });
  assertEquals(off.calls.drained, 0);
});

Deno.test("coachMessageIdOf: exactly one key, a lower-case UUID", () => {
  assertEquals(coachMessageIdOf({ coach_message_id: COACH_MSG }), COACH_MSG);
  for (
    const body of [
      null,
      [],
      {},
      { coach_message_id: 5 },
      { coach_message_id: "not-a-uuid" },
      { coach_message_id: COACH_MSG.toUpperCase() },
      { coach_message_id: COACH_MSG, announcement_id: ANN },
      { coach_request_id: COACH_MSG },
    ]
  ) {
    assertEquals(coachMessageIdOf(body), null, JSON.stringify(body));
  }
});

Deno.test("a coach message id: the owner gets 202 at once and the drain runs", async () => {
  const r = await run({}, post({ coach_message_id: COACH_MSG }));
  assertEquals(r.res.status, 202);
  assertEquals(r.calls.ownsCoachMessage, [`${USER}/${COACH_MSG}`]);
  assertEquals(r.calls.ownsCoachRequest, []);
  await Promise.all(r.background);
  assertEquals(r.calls.drained, 1);
});

Deno.test("a coach message id: not owner (client message, deleted, unknown), guest are 403; bad bodies and a missing check are 400", async () => {
  const notOwner = await run(
    { ownsCoachMessage: false },
    post({ coach_message_id: COACH_MSG }),
  );
  assertEquals(notOwner.res.status, 403);
  assertEquals(notOwner.json, { ok: false, error: "forbidden" });
  const guest = await run(
    { caller: { userId: USER, anonymous: true } },
    post({ coach_message_id: COACH_MSG }),
  );
  assertEquals(guest.res.status, 403);
  assertEquals(guest.calls.ownsCoachMessage, []);
  const extra = await run(
    {},
    post({ coach_message_id: COACH_MSG, announcement_id: ANN }),
  );
  assertEquals(extra.res.status, 400);
  const bad = await run({}, post({ coach_message_id: "nope" }));
  assertEquals(bad.res.status, 400);
  const absent = await run(
    { ownsCoachMessage: "absent" },
    post({ coach_message_id: COACH_MSG }),
  );
  assertEquals(absent.res.status, 400);
  for (const r of [notOwner, guest, extra, bad, absent]) {
    assertEquals(r.calls.drained, 0);
  }
});

Deno.test("a coach message id: a failing check is a plain 500; off means push off", async () => {
  const original = console.error;
  console.error = () => {};
  try {
    const boom = await run(
      { ownsCoachMessage: "throw" },
      post({ coach_message_id: COACH_MSG }),
    );
    assertEquals(boom.res.status, 500);
  } finally {
    console.error = original;
  }
  const off = await run(
    { configured: false },
    post({ coach_message_id: COACH_MSG }),
  );
  assertEquals(off.json, { ok: true, push: "off" });
  assertEquals(off.calls.drained, 0);
});

Deno.test("CORS: the owner web's preflight is allowed, any other origin is not", async () => {
  const ok = preflight("https://azmm-dash.pages.dev");
  assertEquals(ok.status, 204);
  assertEquals(
    ok.headers.get("access-control-allow-origin"),
    "https://azmm-dash.pages.dev",
  );
  const allowed = ok.headers.get("access-control-allow-headers") ?? "";
  for (
    const h of ["authorization", "apikey", "x-client-info", "content-type"]
  ) {
    assert(allowed.includes(h), h);
  }
  assertEquals(ok.headers.get("access-control-allow-methods"), "POST, OPTIONS");

  for (
    const origin of [
      null,
      "https://evil.example",
      "https://azmm-dash.pages.dev.evil.example",
      "http://azmm-dash.pages.dev",
    ]
  ) {
    const no = preflight(origin);
    assertEquals(no.status, 403);
    assertEquals(no.headers.get("access-control-allow-origin"), null);
    await no.body?.cancel();
  }
  assertEquals(ALLOWED_ORIGINS, ["https://azmm-dash.pages.dev"]);
});

Deno.test("CORS: answers carry the header for the owner web only, and keep status and body", async () => {
  const base = () =>
    Response.json({ ok: true }, {
      status: 202,
      headers: { "cache-control": "no-store" },
    });
  const ok = withCors(base(), "https://azmm-dash.pages.dev");
  assertEquals(ok.status, 202);
  assertEquals(
    ok.headers.get("access-control-allow-origin"),
    "https://azmm-dash.pages.dev",
  );
  assertEquals(ok.headers.get("vary"), "origin");
  assertEquals(ok.headers.get("cache-control"), "no-store");
  assertEquals(await ok.json(), { ok: true });

  const other = withCors(base(), "https://evil.example");
  assertEquals(other.headers.get("access-control-allow-origin"), null);
  await other.body?.cancel();
});

Deno.test("messageIdOf: exactly one key, a lower-case UUID", () => {
  assertEquals(messageIdOf({ message_id: MSG }), MSG);
  for (
    const body of [
      null,
      [],
      {},
      7,
      { message_id: 5 },
      { message_id: [MSG] },
      { message_id: "' or 1=1 --" },
      { message_id: MSG.toUpperCase() },
      { message_id: MSG, announcement_id: ANN },
      { coach_message_id: MSG },
    ]
  ) {
    assertEquals(messageIdOf(body), null, JSON.stringify(body));
  }
});

Deno.test("a message id: a client's message (guest session) drains the Web Push only", async () => {
  const r = await run(
    { caller: { userId: USER, anonymous: true }, sentMessage: "client" },
    post({ message_id: MSG }),
  );
  assertEquals(r.res.status, 202);
  assertEquals(r.json, { ok: true });
  assertEquals(r.calls.sent, [`${USER}/${MSG}`]);
  await Promise.all(r.background);
  assertEquals(r.calls.webDrained, 1);
  assertEquals(r.calls.drained, 0);
});

Deno.test("a message id: a coach's message drains the phone push only", async () => {
  const r = await run({ sentMessage: "coach" }, post({ message_id: MSG }));
  assertEquals(r.res.status, 202);
  await Promise.all(r.background);
  assertEquals(r.calls.drained, 1);
  assertEquals(r.calls.webDrained, 0);
});

Deno.test("a message id: someone else's is 403, a failing check 500, a missing check 400", async () => {
  const original = console.error;
  console.error = () => {};
  try {
    const other = await run({ sentMessage: null }, post({ message_id: MSG }));
    assertEquals(other.res.status, 403);
    assertEquals(other.json, { ok: false, error: "forbidden" });
    const boom = await run({ sentMessage: "throw" }, post({ message_id: MSG }));
    assertEquals(boom.res.status, 500);
    assertEquals(JSON.stringify(boom.json).includes(SECRET_TOKEN), false);
    const absent = await run(
      { sentMessage: "absent" },
      post({ message_id: MSG }),
    );
    assertEquals(absent.res.status, 400);
    for (const r of [other, boom, absent]) {
      assertEquals(r.calls.drained + r.calls.webDrained, 0);
    }
  } finally {
    console.error = original;
  }
});

Deno.test("a message id: push not configured means 200 push off, nothing drained", async () => {
  const web = await run(
    { sentMessage: "client", webPush: false },
    post({ message_id: MSG }),
  );
  assertEquals(web.res.status, 200);
  assertEquals(web.json, { ok: true, push: "off" });
  const fcm = await run(
    { sentMessage: "coach", configured: false },
    post({ message_id: MSG }),
  );
  assertEquals(fcm.res.status, 200);
  assertEquals(fcm.json, { ok: true, push: "off" });
  for (const r of [web, fcm]) {
    assertEquals(r.calls.drained + r.calls.webDrained, 0);
  }
});

Deno.test("a message id: hostile bodies are 400; a guest with the other kinds is still 403", async () => {
  for (
    const body of [
      { message_id: MSG, announcement_id: ANN },
      { message_id: "nope" },
      { message_id: 5 },
      { message_id: [MSG] },
      { message_id: "' or 1=1 --" },
      [MSG],
    ]
  ) {
    const r = await run({}, post(body));
    assertEquals(r.res.status, 400, JSON.stringify(body));
    assertEquals(r.calls.sent, []);
  }
  const guest = await run(
    { caller: { userId: USER, anonymous: true } },
    post({ coach_message_id: COACH_MSG }),
  );
  assertEquals(guest.res.status, 403);
});
