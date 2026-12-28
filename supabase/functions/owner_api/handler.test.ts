import {
  assert,
  assertEquals,
  assertMatch,
  assertNotEquals,
} from "@std/assert";
import { Authenticator, FLAGS, type Tweaks } from "./authenticator.test.ts";
import {
  type Deps,
  handleOwner,
  ORIGIN,
  ROUTE_NAMES,
  RP_ID,
} from "./handler.ts";
import { fromBase64url, toBase64url, toHex } from "./validate.ts";

const ADMIN = "A".repeat(40);
const TOKEN = "t".repeat(43);
const RECIPIENT = "owner@example.com";
const WORDS = [
  "ok",
  "refused",
  "throttled",
  "invalid",
  "no_session",
  "blocked",
  "error",
  "mail_failed",
];
const ALL_ROUTES = [...ROUTE_NAMES, "admin_mail"];
/** The only routes that work without a session: a new route is not here, so it
 * has to ask for one. */
const PUBLIC_ROUTES = ["sign_in_options", "sign_in", "redeem"];
const SESSION_ROUTES = ROUTE_NAMES.filter((r) => !PUBLIC_ROUTES.includes(r));
/** The ones that check a signature. */
const SIGNED_ROUTES = [
  "add_passkey_options",
  "register",
  "revoke_passkey",
  "sign_out_everywhere",
  "add_place",
  "resend_invite",
];

type Call = { name: string; args: Record<string, unknown> };
type Answer = (args: Record<string, unknown>) => unknown;

const hex = (bytes: Uint8Array) => `\\x${toHex(bytes)}`;
async function hashed(value: string | Uint8Array<ArrayBuffer>) {
  const bytes = typeof value === "string"
    ? new TextEncoder().encode(value)
    : value;
  return hex(
    new Uint8Array(await crypto.subtle.digest("SHA-256", bytes)),
  );
}

/** The database as the handler sees it: stored passkeys and canned answers. */
function fake(
  options: {
    passkeys?: Authenticator[];
    answers?: Record<string, Answer>;
    enabled?: boolean;
    mailReady?: boolean;
    send?: () => Promise<string | null>;
    adminToken?: string;
  } = {},
) {
  const calls: Call[] = [];
  const mails: { to: string; subject: string; text: string }[] = [];
  const work: Promise<unknown>[] = [];
  const defaults: Record<string, Answer> = {
    owner_console_passkey: (args) => {
      const found = options.passkeys?.find((k) =>
        hex(k.id) === args.p_credential_id
      );
      return found ? { public_key: toHex(found.publicKey) } : null;
    },
    owner_console_mail_claim: () => [],
    owner_console_mail_prepare: () => null,
    owner_console_mail_done: () => null,
    owner_console_failure: () => null,
  };
  const deps: Deps = {
    enabled: () => options.enabled ?? true,
    adminToken: () => options.adminToken,
    rpc(name, args) {
      calls.push({ name, args });
      const answer = options.answers?.[name] ?? defaults[name];
      try {
        return Promise.resolve(answer ? answer(args) : { status: "ok" });
      } catch (error) {
        return Promise.reject(error);
      }
    },
    sendMail(mail) {
      mails.push(mail);
      return options.send ? options.send() : Promise.resolve(null);
    },
    mailReady: () => options.mailReady ?? false,
    waitUntil: (p) => {
      work.push(p);
    },
    now: () => Date.UTC(2026, 11, 27, 22),
    randomBytes: (n) => crypto.getRandomValues(new Uint8Array(n)),
  };
  const names = () => calls.map((c) => c.name);
  /** Without the session lookup that the signed routes make first. */
  const after = () => names().filter((n) => n !== "owner_console_session");
  const args = (name: string) => calls.find((c) => c.name === name)!.args;
  return { deps, calls, mails, work, names, after, args };
}

type Init = {
  method?: string;
  origin?: string | null;
  headers?: Record<string, string>;
  raw?: BodyInit;
};

/** One request, and everything it wrote to the log. */
async function send(
  deps: Deps,
  route: string,
  body: unknown = {},
  init: Init = {},
) {
  const headers = new Headers({
    "content-type": "application/json",
    ...init.headers,
  });
  const origin = init.origin === undefined ? ORIGIN : init.origin;
  if (origin !== null) headers.set("origin", origin);
  const method = init.method ?? "POST";
  const logs: string[] = [];
  const original = console.log;
  console.log = (...parts: unknown[]) => logs.push(parts.join(" "));
  try {
    const res = await handleOwner(
      new Request(`https://x.example.com/owner_api/${route}`, {
        method,
        headers,
        body: method === "GET" || method === "OPTIONS"
          ? undefined
          : init.raw ?? JSON.stringify(body),
      }),
      deps,
    );
    const text = await res.text();
    return { res, text, json: text ? JSON.parse(text) : null, logs };
  } finally {
    console.log = original;
    for (const line of logs) assert(WORDS.includes(line), `logged ${line}`);
  }
}

const session = (token = TOKEN) => ({ headers: { "x-owner-session": token } });

function challenge(): string {
  return toBase64url(crypto.getRandomValues(new Uint8Array(32)));
}

// ---------------------------------------------------------------------------
// The switch, the origin, the request shape

Deno.test("switched off, nothing exists", async () => {
  const db = fake({ enabled: false, adminToken: ADMIN });
  for (const route of [...ALL_ROUTES, "nothing"]) {
    for (const method of ["POST", "GET", "OPTIONS", "DELETE"]) {
      const out = await send(db.deps, route, {}, {
        method,
        headers: { "x-desk-admin": ADMIN, "x-owner-session": TOKEN },
      });
      assertEquals(out.res.status, 404);
      assertEquals(out.json, { ok: false, error: "not_found" });
      assertEquals(out.res.headers.get("access-control-allow-origin"), null);
    }
  }
  assertEquals(db.calls, []);
});

Deno.test("only the console's own origin gets in, and gets no CORS otherwise", async () => {
  const db = fake();
  const others = [
    null,
    "null",
    "",
    "*",
    "http://azm-owner.pages.dev",
    "https://azm-owner.pages.dev.example.com",
    "https://preview.azm-owner.pages.dev",
    "https://azm-owner.pages.dev/",
    "https://AZM-OWNER.pages.dev",
    "https://azmm-dash.pages.dev",
    "https://azmm.pages.dev",
  ];
  for (const origin of others) {
    for (const method of ["POST", "OPTIONS"]) {
      const out = await send(db.deps, "sign_in_options", {}, {
        origin,
        method,
      });
      assertEquals(out.res.status, 403, `${origin}`);
      assertEquals(out.json.error, "forbidden_origin");
      assertEquals(out.res.headers.get("access-control-allow-origin"), null);
    }
  }
  assertEquals(db.calls, []);
});

Deno.test("preflight allows only what the page sends", async () => {
  const out = await send(fake().deps, "sign_in", {}, { method: "OPTIONS" });
  assertEquals(out.res.status, 204);
  const h = out.res.headers;
  assertEquals(h.get("access-control-allow-origin"), ORIGIN);
  assertEquals(h.get("vary"), "origin");
  assertEquals(h.get("access-control-allow-methods"), "POST, OPTIONS");
  assertEquals(
    h.get("access-control-allow-headers"),
    "content-type, x-owner-session, apikey",
  );
  assertEquals(h.get("access-control-max-age"), "600");
  assertEquals(h.get("access-control-allow-credentials"), null);
});

Deno.test("route, method, content type, size and JSON are checked first", async () => {
  const db = fake();
  const cases: [string, Init, number, string][] = [
    ["nothing", {}, 404, "not_found"],
    ["", {}, 404, "not_found"],
    ["constructor", {}, 404, "not_found"],
    ["__proto__", {}, 404, "not_found"],
    ["toString", {}, 404, "not_found"],
    ["sign_in_options", { method: "GET" }, 405, "method_not_allowed"],
    ["sign_in_options", { method: "PUT" }, 405, "method_not_allowed"],
    [
      "sign_in_options",
      { headers: { "content-type": "text/plain" } },
      415,
      "unsupported_media_type",
    ],
    [
      "sign_in_options",
      { headers: { "content-type": "application/jsonp" } },
      415,
      "unsupported_media_type",
    ],
    ["sign_in_options", { raw: "{" }, 400, "invalid"],
    ["sign_in_options", { raw: "" }, 400, "invalid"],
    ["sign_in_options", { raw: "null" }, 400, "invalid"],
    ["sign_in_options", { raw: "[]" }, 400, "invalid"],
    ["sign_in_options", { raw: new Uint8Array([0xff, 0xfe]) }, 400, "invalid"],
    [
      "sign_in_options",
      { raw: `{${" ".repeat(16 * 1024)}}` },
      400,
      "invalid",
    ],
  ];
  for (const [route, init, status, error] of cases) {
    const out = await send(db.deps, route, {}, init);
    assertEquals(out.res.status, status, `${route} ${error}`);
    assertEquals(out.json.error, error);
    assertEquals(out.res.headers.get("cache-control"), "no-store");
    assertEquals(out.res.headers.get("x-content-type-options"), "nosniff");
    assertEquals(out.res.headers.get("access-control-allow-origin"), ORIGIN);
  }
  assertEquals(db.calls, []);
});

Deno.test("a body with a missing, extra or wrongly typed field is invalid", async () => {
  const db = fake();
  const id = "11111111-1111-4111-8111-111111111111";
  const good = await (await Authenticator.create()).get(challenge());
  const cases: [string, unknown][] = [
    ["sign_in_options", { extra: 1 }],
    ["sign_in", {}],
    ["sign_in", { response: good, extra: 1 }],
    ["sign_in", { response: null }],
    ["sign_in", { response: "x" }],
    ["sign_in", { response: [] }],
    ["sign_in", { response: { ...good, type: "password" } }],
    ["sign_in", { response: { ...good, id: 5 } }],
    ["sign_in", { response: { ...good, id: "a b" } }],
    ["sign_in", { response: { ...good, response: {} } }],
    [
      "sign_in",
      {
        response: {
          ...good,
          response: { ...good.response, clientDataJSON: "e30" },
        },
      },
    ],
    [
      "sign_in",
      {
        response: {
          ...good,
          response: { ...good.response, clientDataJSON: "bm90IGpzb24" },
        },
      },
    ],
    ["redeem", {}],
    ["redeem", { code: 123 }],
    ["redeem", { code: ["a"] }],
    ["register_options", { a: 1 }],
    ["register", { label: "x" }],
    ["register", { label: 1, response: {} }],
    ["add_passkey_options", {}],
    ["add_passkey_options", { confirm: 1 }],
    ["revoke_passkey", { confirm: good }],
    ["revoke_passkey", { passkey_id: id.toUpperCase() + "x", confirm: good }],
    ["revoke_passkey", { passkey_id: "1 or 1=1", confirm: good }],
    ["revoke_passkey", { passkey_id: 7, confirm: good }],
    ["sign_out_everywhere", { confirm: {} }],
    ["sign_out", { all: true }],
    ["security", { limit: 100 }],
    ["audit", {}],
    ["audit", { before: null }],
    ["audit", { problems: false }],
    ["audit", { before: null, problems: false, limit: 1000 }],
    ["audit", { before: "5", problems: false }],
    ["audit", { before: "1 or 1=1", problems: false }],
    ["audit", { before: 0, problems: false }],
    ["audit", { before: -1, problems: false }],
    ["audit", { before: 1.5, problems: false }],
    ["audit", { before: 1e300, problems: false }],
    ["audit", { before: [5], problems: false }],
    ["audit", { before: {}, problems: false }],
    ["audit", { before: true, problems: false }],
    ["audit", { before: null, problems: null }],
    ["audit", { before: null, problems: "true" }],
    ["audit", { before: null, problems: 1 }],
    ["audit", { before: null, problems: [] }],
    ["gyms", { limit: 1000 }],
    ["gym", {}],
    ["gym", { gym_id: null }],
    ["gym", { gym_id: 7 }],
    ["gym", { gym_id: [id] }],
    ["gym", { gym_id: "1 or 1=1" }],
    ["gym", { gym_id: `${id}x` }],
    ["gym", { gym_id: id, all: true }],
    ["save_note", { gym_id: id, body: "x" }],
    ["save_note", { gym_id: id, version: 0 }],
    ["save_note", { body: "x", version: 0 }],
    ["save_note", { gym_id: id, body: "x", version: 0, force: true }],
    ["save_note", { gym_id: "x", body: "x", version: 0 }],
    ["save_note", { gym_id: id, body: null, version: 0 }],
    ["save_note", { gym_id: id, body: ["x"], version: 0 }],
    ["save_note", { gym_id: id, body: "a\u0000b", version: 0 }],
    ["save_note", { gym_id: id, body: "a\ud800", version: 0 }],
    ["save_note", { gym_id: id, body: "x", version: "0" }],
    ["save_note", { gym_id: id, body: "x", version: -1 }],
    ["save_note", { gym_id: id, body: "x", version: 1.5 }],
    ["save_note", { gym_id: id, body: "x", version: 2147483648 }],
    ["save_note", { gym_id: id, body: "x", version: null }],
    ["add_place", { ...PLACE }],
    ["add_place", { confirm: good }],
    ["add_place", { ...PLACE, confirm: good, x: 1 }],
    ["add_place", { ...PLACE, kind: "desk", confirm: good }],
    ["add_place", { ...PLACE, name: 1, confirm: good }],
    ["add_place", { ...PLACE, name: "a\u0000", confirm: good }],
    ["add_place", { ...PLACE, name: "a\ud800", confirm: good }],
    ["add_place", { ...PLACE, email: null, confirm: good }],
    ["add_place", { ...PLACE, trial_days: "14", confirm: good }],
    ["add_place", { ...PLACE, trial_days: 1.5, confirm: good }],
    ["add_place", { ...PLACE, trial_days: 2147483648, confirm: good }],
    ["resend_invite", { gym_id: id, confirm: good }],
    ["resend_invite", { gym_id: "x", email: null, confirm: good }],
    ["resend_invite", { gym_id: id, email: 1, confirm: good }],
    ["resend_invite", { gym_id: id, email: "a\u0000", confirm: good }],
    ["save_note", { gym_id: id, body: "x".repeat(33 * 1024), version: 0 }],
  ];
  for (const [route, body] of cases) {
    const out = await send(db.deps, route, body, session());
    assertEquals(out.res.status, 400, `${route} ${JSON.stringify(body)}`);
    assertEquals(out.json, { ok: false, error: "invalid" });
  }
  assertEquals(db.after(), []);
});

Deno.test("a malformed session header is refused without the database", async () => {
  const db = fake();
  const bad = [
    "",
    "short",
    "t".repeat(42),
    "t".repeat(44),
    "t".repeat(42) + "=",
    "t".repeat(42) + "+",
    "' or 1=1 --",
  ];
  for (const route of SESSION_ROUTES) {
    for (const token of [...bad, null]) {
      const out = await send(
        db.deps,
        route,
        await bodyFor(route),
        token === null ? {} : session(token),
      );
      assertEquals(out.res.status, 401, route);
      assertEquals(out.text, '{"ok":false,"error":"no_session"}', route);
    }
  }
  assertEquals(db.calls, []);
});

/** A body of the right shape for a session route. */
async function bodyFor(route: string): Promise<unknown> {
  const key = await Authenticator.create();
  const proof = await key.get(challenge());
  switch (route) {
    case "add_passkey_options":
    case "sign_out_everywhere":
      return { confirm: proof };
    case "revoke_passkey":
      return { passkey_id: PASSKEY_ID, confirm: proof };
    case "register":
      return { label: "Key", response: await key.register(challenge()) };
    case "confirm_options":
      return { action: "add_passkey", params: {} };
    case "audit":
      return { before: null, problems: false };
    case "gym":
      return { gym_id: PASSKEY_ID };
    case "save_note":
      return { gym_id: PASSKEY_ID, body: "x", version: 0 };
    case "add_place":
      return { ...PLACE, confirm: proof };
    case "resend_invite":
      return { gym_id: PASSKEY_ID, email: null, confirm: proof };
    default:
      return {};
  }
}

Deno.test("an unknown token is refused before any signature is looked at", async () => {
  assertEquals(SIGNED_ROUTES.filter((r) => !ROUTE_NAMES.includes(r)), []);
  for (const route of SIGNED_ROUTES) {
    const db = fake({
      answers: { owner_console_session: () => ({ status: "no_session" }) },
    });
    const out = await send(db.deps, route, await bodyFor(route), session());
    assertEquals(out.res.status, 401, route);
    assertEquals(out.text, '{"ok":false,"error":"no_session"}', route);
    assertEquals(db.calls, [{
      name: "owner_console_session",
      args: { p_token_hash: await hashed(TOKEN), p_ip: "unknown" },
    }], route);
  }
});

// ---------------------------------------------------------------------------
// Sign-in

Deno.test("sign-in options ask for the passkey and name no credential", async () => {
  const db = fake();
  const out = await send(db.deps, "sign_in_options", {}, {
    headers: { "cf-connecting-ip": "203.0.113.9" },
  });
  assertEquals(out.res.status, 200);
  const options = out.json.options;
  assertEquals(options.rpId, RP_ID);
  assertEquals(options.userVerification, "required");
  assertEquals(options.timeout, 120_000);
  assertEquals(options.allowCredentials, undefined);
  const call = db.args("owner_console_sign_in_challenge");
  assertEquals(
    call.p_challenge_hash,
    await hashed(fromBase64url(options.challenge)!),
  );
  assertEquals(call.p_ip, "203.0.113.9");
  const again = await send(db.deps, "sign_in_options");
  assertNotEquals(again.json.options.challenge, options.challenge);
});

Deno.test("a good passkey signs in; only hashes reach the database, nothing is logged", async () => {
  const key = await Authenticator.create();
  const db = fake({ passkeys: [key] });
  const nonce = challenge();
  const out = await send(db.deps, "sign_in", {
    response: await key.get(nonce, { counter: 7 }),
  });
  assertEquals(out.res.status, 200);
  assertMatch(out.json.token, /^[A-Za-z0-9_-]{43}$/);
  const call = db.args("owner_console_sign_in");
  assertEquals(call.p_token_hash, await hashed(out.json.token));
  assertEquals(call.p_challenge_hash, await hashed(fromBase64url(nonce)!));
  assertEquals(call.p_credential_id, hex(key.id));
  assertEquals(call.p_sign_count, 7);
  assertEquals(call.p_backed_up, false);
  assert(!JSON.stringify(db.calls).includes(out.json.token));
  assert(!JSON.stringify(db.calls).includes(nonce));
  assertEquals(out.logs, ["ok"]);
});

Deno.test("an unknown passkey and a bad signature answer exactly the same", async () => {
  const known = await Authenticator.create();
  const unknown = await Authenticator.create();
  const db = fake({ passkeys: [known] });
  const nonce = challenge();
  const first = await send(db.deps, "sign_in", {
    response: await unknown.get(nonce),
  });
  const second = await send(db.deps, "sign_in", {
    response: await known.get(nonce, { wrongKey: true }),
  });
  assertEquals(first.res.status, 401);
  assertEquals(second.res.status, first.res.status);
  assertEquals(second.text, first.text);
  assertEquals([...second.res.headers], [...first.res.headers]);
  assertEquals(second.logs, first.logs);
});

Deno.test("anything wrong with an assertion is refused and recorded", async () => {
  const key = await Authenticator.create();
  const cases: [string, Tweaks][] = [
    ["another origin", { origin: "https://azmm-dash.pages.dev" }],
    ["another RP ID", { rpId: "pages.dev" }],
    ["no user verification", { flags: FLAGS.up }],
    ["no user presence", { flags: FLAGS.uv }],
    ["a registration used to sign in", { type: "webauthn.create" }],
    ["cross origin", { crossOrigin: true }],
    ["tampered authenticator data", { tamper: true }],
    ["another key", { wrongKey: true }],
  ];
  for (const [name, tweaks] of cases) {
    const db = fake({ passkeys: [key] });
    const nonce = challenge();
    const out = await send(db.deps, "sign_in", {
      response: await key.get(nonce, tweaks),
    }, { headers: { "x-forwarded-for": "10.0.0.1, 198.51.100.4" } });
    assertEquals(out.res.status, 401, name);
    assertEquals(out.json, { ok: false, error: "refused" });
    assertEquals(db.names(), [
      "owner_console_passkey",
      "owner_console_failure",
    ], name);
    assertEquals(db.args("owner_console_failure"), {
      p_kind: "sign_in",
      p_ip: "198.51.100.4",
      p_challenge_hash: await hashed(fromBase64url(nonce)!),
    });
  }
});

Deno.test("an Authorization header changes nothing", async () => {
  const key = await Authenticator.create();
  const headers = { authorization: "Bearer a-gym-owners-token" };
  const db = fake({ passkeys: [key] });
  const signed = await send(db.deps, "sign_in", {
    response: await key.get(challenge()),
  }, { headers });
  assertEquals(signed.res.status, 200);
  assert(!JSON.stringify(db.calls).includes("gym-owners"));
  const locked = await send(db.deps, "security", {}, { headers });
  assertEquals(locked.res.status, 401);
});

Deno.test("every database answer has its status", async () => {
  const cases: [string, number, string][] = [
    ["throttled", 429, "throttled"],
    ["no_session", 401, "no_session"],
    ["refused", 401, "refused"],
    ["not_confirmed", 403, "not_confirmed"],
    ["blocked", 403, "blocked"],
    ["second_passkey", 403, "second_passkey"],
    ["same_passkey", 409, "same_passkey"],
    ["too_many", 409, "too_many"],
    ["last_two", 409, "last_two"],
    ["not_found", 404, "passkey_not_found"],
    ["gym_not_found", 404, "gym_not_found"],
    ["note_changed", 409, "note_changed"],
    ["invalid_note", 400, "invalid_note"],
    ["surprise", 500, "error"],
    ["constructor", 500, "error"],
  ];
  for (const [status, code, error] of cases) {
    const db = fake({
      answers: { owner_console_security: () => ({ status }) },
    });
    const out = await send(db.deps, "security", {}, session());
    assertEquals(out.res.status, code, status);
    assertEquals(out.json, { ok: false, error });
    assertEquals(
      out.res.headers.get("retry-after"),
      code === 429 ? "3600" : null,
    );
  }
});

Deno.test("a failing or strange database answer is a plain 500", async () => {
  const key = await Authenticator.create();
  const secret = `boom ${RECIPIENT}`;
  const boom = () => {
    throw new Error(secret);
  };
  const failing: [string, unknown, Record<string, Answer>][] = [
    ["sign_in_options", {}, { owner_console_sign_in_challenge: boom }],
    ["security", {}, { owner_console_security: boom }],
    ["security", {}, { owner_console_security: () => null }],
    ["security", {}, { owner_console_security: () => "ok" }],
    ["audit", { before: null, problems: false }, { owner_console_audit: boom }],
    ["audit", { before: 2, problems: true }, {
      owner_console_audit: () => null,
    }],
    ["gyms", {}, { owner_console_gyms: boom }],
    ["gym", { gym_id: PASSKEY_ID }, { owner_console_gym: () => null }],
    ["save_note", { gym_id: PASSKEY_ID, body: "x", version: 0 }, {
      owner_console_save_note: boom,
    }],
    ["sign_in", { response: await key.get(challenge()) }, {
      owner_console_passkey: boom,
    }],
    ["sign_in", { response: await key.get(challenge()) }, {
      owner_console_sign_in: boom,
    }],
  ];
  for (const [route, body, answers] of failing) {
    const db = fake({ passkeys: [key], answers });
    const out = await send(db.deps, route, body, session());
    assertEquals(out.res.status, 500, route);
    assertEquals(out.json, { ok: false, error: "error" });
    assertEquals(out.res.headers.get("access-control-allow-origin"), ORIGIN);
    assertEquals(out.logs, ["error"]);
  }
});

// ---------------------------------------------------------------------------
// The one-time code and registration

Deno.test("a code is normalised and only its hash goes on", async () => {
  const db = fake({
    answers: { owner_console_redeem: () => ({ status: "ok", recovery: true }) },
  });
  const out = await send(db.deps, "redeem", {
    code: " 0123-4567-89AB-cdef 0123-4567-89ab-CDEF\n",
  });
  assertEquals(out.res.status, 200);
  assertEquals(out.json.recovery, true);
  const call = db.args("owner_console_redeem");
  assertEquals(
    call.p_code_hash,
    await hashed("0123456789abcdef0123456789abcdef"),
  );
  assertEquals(call.p_token_hash, await hashed(out.json.token));
  assert(!JSON.stringify(db.calls).includes("0123456789abcdef0123"));
});

Deno.test("a code that is not 32 hex characters counts as a failure", async () => {
  const bad = [
    "",
    "0".repeat(31),
    "0".repeat(33),
    "g".repeat(32),
    "' or 1=1 --",
    "0".repeat(5000),
    "٠".repeat(32),
  ];
  for (const code of bad) {
    const db = fake();
    const out = await send(db.deps, "redeem", { code });
    assertEquals(out.res.status, 401);
    assertEquals(out.json, { ok: false, error: "refused" });
    assertEquals(db.calls, [{
      name: "owner_console_failure",
      args: { p_kind: "code", p_ip: "unknown" },
    }]);
  }
});

Deno.test("registration options require a passkey that stays on the device's account", async () => {
  const old = await Authenticator.create();
  const db = fake({
    answers: {
      owner_console_enrol_challenge: () => ({
        status: "ok",
        exclude: [toHex(old.id)],
      }),
    },
  });
  const one = await send(db.deps, "register_options", {}, session());
  const two = await send(db.deps, "register_options", {}, session());
  const options = one.json.options;
  assertEquals(options.rp, { id: RP_ID, name: "Azm Owner" });
  // The date tells the passkeys apart on the device.
  assertEquals(options.user.name, "Azm owner 2026-12-27");
  assertEquals(options.user.displayName, "Azm owner 2026-12-27");
  assertEquals(fromBase64url(options.user.id)!.length, 32);
  assertNotEquals(two.json.options.user.id, options.user.id);
  assertNotEquals(two.json.options.challenge, options.challenge);
  assertEquals(options.attestation, "none");
  assertEquals(options.timeout, 300_000);
  assertEquals(options.authenticatorSelection.userVerification, "required");
  assertEquals(options.authenticatorSelection.residentKey, "required");
  assertEquals(options.excludeCredentials, [{
    id: toBase64url(old.id),
    type: "public-key",
  }]);
  const call = db.args("owner_console_enrol_challenge");
  assertEquals(call.p_token_hash, await hashed(TOKEN));
  assertEquals(
    call.p_challenge_hash,
    await hashed(fromBase64url(options.challenge)!),
  );
});

Deno.test("a new passkey is stored as the database expects it", async () => {
  const key = await Authenticator.create();
  const db = fake({
    answers: {
      owner_console_register: () => ({ status: "ok", done: false }),
    },
  });
  const nonce = challenge();
  const out = await send(db.deps, "register", {
    label: "  iPhone ١  ",
    response: await key.register(nonce, { counter: 3 }, [
      "usb",
      "nfc",
      "usb",
      "moon",
      5,
    ]),
  }, session());
  assertEquals(out.res.status, 200, out.text);
  assertEquals(out.json, { ok: true, done: false });
  assertEquals(db.args("owner_console_register"), {
    p_token_hash: await hashed(TOKEN),
    p_challenge_hash: await hashed(fromBase64url(nonce)!),
    p_credential_id: hex(key.id),
    p_public_key: hex(key.publicKey),
    p_sign_count: 3,
    p_transports: ["nfc", "usb"],
    p_backed_up: false,
    p_label: "iPhone ١",
    p_ip: "unknown",
  });
});

Deno.test("a registration that does not verify is not stored", async () => {
  const key = await Authenticator.create();
  const short = await Authenticator.create(8);
  const cases: [string, Authenticator, Tweaks][] = [
    ["another origin", key, { origin: "https://example.com" }],
    ["another RP ID", key, { rpId: "example.com" }],
    ["no user verification", key, { flags: FLAGS.up | FLAGS.at }],
    ["no user presence", key, { flags: FLAGS.uv | FLAGS.at }],
    ["a sign-in used to register", key, { type: "webauthn.get" }],
    ["cross origin", key, { crossOrigin: true }],
    ["a credential id the table refuses", short, {}],
  ];
  for (const [name, authenticator, tweaks] of cases) {
    const db = fake();
    const out = await send(db.deps, "register", {
      label: "Key",
      response: await authenticator.register(challenge(), tweaks),
    }, session());
    assertEquals(out.res.status, 400, name);
    assertEquals(out.json, { ok: false, error: "invalid" });
    assertEquals(db.after(), [], name);
  }
});

Deno.test("a passkey name is 1 to 60 visible characters", async () => {
  const key = await Authenticator.create();
  const bad = [
    "",
    "   ",
    "x".repeat(61),
    "x".repeat(10_000),
    "a\nb",
    "a\u0000b",
    "a‮b",
    "a​b",
    "a⁦b",
    "a\u2028b",
    "\ud800",
  ];
  for (const label of bad) {
    const db = fake();
    const out = await send(db.deps, "register", {
      label,
      response: await key.register(challenge()),
    }, session());
    assertEquals(out.res.status, 400, JSON.stringify(label.slice(0, 10)));
    assertEquals(db.after(), []);
  }
  for (const label of ["x".repeat(60), "🔑".repeat(60), "'; drop table x;--"]) {
    const db = fake();
    const out = await send(db.deps, "register", {
      label,
      response: await key.register(challenge()),
    }, session());
    assertEquals(out.res.status, 200);
    assertEquals(db.args("owner_console_register").p_label, label);
  }
});

// ---------------------------------------------------------------------------
// Confirmations

Deno.test("confirm options exist only for the known actions and exact parameters", async () => {
  const key = await Authenticator.create();
  const answers = {
    owner_console_confirm_challenge: () => ({
      status: "ok",
      allow: [{ id: toHex(key.id), transports: ["internal", "moon"] }],
    }),
  };
  const id = "11111111-1111-4111-8111-111111111111";
  for (
    const [action, params] of [
      ["add_passkey", {}],
      ["revoke_passkey", { passkey_id: id }],
      ["sign_out_everywhere", {}],
    ] as const
  ) {
    const db = fake({ answers });
    const out = await send(
      db.deps,
      "confirm_options",
      { action, params },
      session(),
    );
    assertEquals(out.res.status, 200);
    assertEquals(out.json.options.userVerification, "required");
    assertEquals(out.json.options.allowCredentials, [{
      id: toBase64url(key.id),
      transports: ["internal"],
      type: "public-key",
    }]);
    const call = db.args("owner_console_confirm_challenge");
    assertEquals(call.p_action, action);
    assertEquals(call.p_params, params);
  }
  const bad: [unknown, unknown][] = [
    ["gym_delete", {}],
    ["constructor", {}],
    ["__proto__", {}],
    [1, {}],
    ["add_passkey", { x: 1 }],
    ["add_passkey", null],
    ["add_passkey", []],
    ["sign_out_everywhere", { passkey_id: id }],
    ["revoke_passkey", {}],
    ["revoke_passkey", { passkey_id: id, x: 1 }],
    ["revoke_passkey", { passkey_id: "AAAAAAAA-1111-4111-8111-111111111111" }],
    ["revoke_passkey", { passkey_id: 1 }],
  ];
  for (const [action, params] of bad) {
    const db = fake({ answers });
    const out = await send(
      db.deps,
      "confirm_options",
      { action, params },
      session(),
    );
    assertEquals(out.res.status, 400, JSON.stringify([action, params]));
    assertEquals(db.calls, []);
  }
});

const PASSKEY_ID = "11111111-1111-4111-8111-111111111111";
const PLACE = {
  kind: "gym",
  name: "Sample Gym",
  email: "owner@example.com",
  trial_days: 14,
};
const CONFIRMED: [string, string, Record<string, unknown>, string][] = [
  [
    "add_passkey_options",
    "owner_console_add_passkey",
    {},
    "confirm",
  ],
  [
    "revoke_passkey",
    "owner_console_revoke_passkey",
    { passkey_id: PASSKEY_ID },
    "confirm",
  ],
  [
    "sign_out_everywhere",
    "owner_console_sign_out_everywhere",
    {},
    "confirm",
  ],
  ["add_place", "owner_console_add_place", PLACE, "confirm"],
  [
    "resend_invite",
    "owner_console_resend_invite",
    { gym_id: PASSKEY_ID, email: null },
    "confirm",
  ],
];

Deno.test("a bad confirmation changes nothing", async () => {
  const key = await Authenticator.create();
  for (const [route, fn, extra] of CONFIRMED) {
    for (const tweaks of [{ wrongKey: true }, { flags: FLAGS.up }]) {
      const db = fake({ passkeys: [key] });
      const nonce = challenge();
      const out = await send(db.deps, route, {
        ...extra,
        confirm: await key.get(nonce, tweaks),
      }, session());
      assertEquals(out.res.status, 403, route);
      assertEquals(out.json, { ok: false, error: "not_confirmed" });
      assert(!db.names().includes(fn));
      assertEquals(db.args("owner_console_failure"), {
        p_kind: "session",
        p_ip: "unknown",
        p_challenge_hash: await hashed(fromBase64url(nonce)!),
        p_token_hash: await hashed(TOKEN),
      });
    }
  }
});

Deno.test("a good confirmation calls the action with the signed challenge", async () => {
  const key = await Authenticator.create();
  for (const [route, fn, extra] of CONFIRMED) {
    const db = fake({
      passkeys: [key],
      answers: {
        owner_console_add_passkey: () => ({ status: "ok", exclude: [] }),
      },
    });
    const nonce = challenge();
    const out = await send(db.deps, route, {
      ...extra,
      confirm: await key.get(nonce, { counter: 2 }),
    }, session());
    assertEquals(out.res.status, 200, route);
    const call = db.args(fn);
    assertEquals(call.p_token_hash, await hashed(TOKEN));
    assertEquals(call.p_confirm_hash, await hashed(fromBase64url(nonce)!));
    assertEquals(call.p_credential_id, hex(key.id));
    assertEquals(call.p_sign_count, 2);
    if (route === "revoke_passkey") {
      assertEquals(call.p_passkey_id, PASSKEY_ID);
    }
    if (route === "add_passkey_options") {
      assertEquals(
        call.p_challenge_hash,
        await hashed(fromBase64url(out.json.options.challenge)!),
      );
    }
  }
});

// The same vectors are asserted in owner_console_add_gym.test.sql, so both
// sides hash the same text.
const FORMS = {
  gym: "dfd02fbfcb6bd10213f97db0bfc4133db199ac419f31612d03d8356654ade09d",
  coach: "e0f512a36e1892ae23ea83ce9ba55b6cfee7474acd7b020b36024f7864e3613f",
  email: "58af5e37173a5e4ce1ad6646466ac55b447e3c4a9716e858da2e6b1e1925df8f",
  same: "cab35d30eee0daac4a2fa08368e9e6c6d2e6ea431a03ce3a9ccd562da18699b8",
};

Deno.test("the add and resend confirmations hand the database a hash, never the email", async () => {
  const answers = {
    owner_console_confirm_challenge: () => ({ status: "ok", allow: [] }),
  };
  const cases: [string, unknown, unknown][] = [
    [
      "add_place",
      { ...PLACE, name: "  Sample Gym\t", email: " Owner@Example.COM " },
      { kind: "gym", form: FORMS.gym },
    ],
    [
      "add_place",
      {
        kind: "coach",
        name: "مدرب تجريبي",
        email: "coach@example.com",
        trial_days: 30,
      },
      { kind: "coach", form: FORMS.coach },
    ],
    [
      "resend_invite",
      { gym_id: PASSKEY_ID, email: " New@Example.com" },
      { gym_id: PASSKEY_ID, form: FORMS.email },
    ],
    [
      "resend_invite",
      { gym_id: PASSKEY_ID, email: null },
      { gym_id: PASSKEY_ID, form: FORMS.same },
    ],
  ];
  for (const [action, params, expected] of cases) {
    const db = fake({ answers });
    const out = await send(
      db.deps,
      "confirm_options",
      { action, params },
      session(),
    );
    assertEquals(out.res.status, 200, action);
    assertEquals(
      db.args("owner_console_confirm_challenge").p_params,
      expected,
    );
  }
  const bad: [string, unknown][] = [
    ["add_place", {}],
    ["add_place", null],
    ["add_place", { ...PLACE, x: 1 }],
    ["add_place", { ...PLACE, kind: "desk" }],
    ["add_place", { ...PLACE, email: 1 }],
    ["add_place", { ...PLACE, trial_days: "14" }],
    ["resend_invite", { gym_id: PASSKEY_ID }],
    ["resend_invite", { gym_id: "1 or 1=1", email: null }],
    ["resend_invite", { gym_id: PASSKEY_ID, email: ["a@b.co"] }],
  ];
  for (const [action, params] of bad) {
    const db = fake({ answers });
    const out = await send(
      db.deps,
      "confirm_options",
      { action, params },
      session(),
    );
    assertEquals(out.res.status, 400, JSON.stringify([action, params]));
    assertEquals(db.calls, []);
  }
});

Deno.test("adding and resending pass on the trimmed fields, and map every refusal", async () => {
  const key = await Authenticator.create();
  const cases: [string, string, Record<string, unknown>, object][] = [
    [
      "add_place",
      "owner_console_add_place",
      { ...PLACE, name: " Sample Gym ", email: " Owner@Example.com " },
      {
        p_kind: "gym",
        p_name: "Sample Gym",
        p_email: "owner@example.com",
        p_trial_days: 14,
      },
    ],
    [
      "resend_invite",
      "owner_console_resend_invite",
      { gym_id: PASSKEY_ID, email: " New@Example.com " },
      { p_gym: PASSKEY_ID, p_email: "new@example.com" },
    ],
  ];
  const refusals: [string, number][] = [
    ["terms_not_ready", 409],
    ["invalid_place", 400],
    ["already_coach", 409],
    ["place_exists", 409],
    ["no_invite", 409],
    ["gym_not_found", 404],
    ["throttled", 429],
    ["not_confirmed", 403],
    ["blocked", 403],
  ];
  for (const [route, fn, body, expected] of cases) {
    const nonce = challenge();
    const data = { gym_id: PASSKEY_ID, expires_at: "2027-01-01T00:00:00Z" };
    const db = fake({
      passkeys: [key],
      answers: { [fn]: () => ({ status: "ok", ...data }) },
    });
    const out = await send(db.deps, route, {
      ...body,
      confirm: await key.get(nonce, { counter: 2 }),
    }, session());
    assertEquals(out.json, { ok: true, ...data }, route);
    const {
      p_ip: _,
      p_token_hash: _t,
      p_confirm_hash: _c,
      p_credential_id: _k,
      p_sign_count: _n,
      ...args
    } = db.args(fn);
    assertEquals(args, expected, route);
    // Only the console's security events send an email.
    assert(!db.names().includes("owner_console_mail_claim"), route);
    for (const [status, code] of refusals) {
      const refused = fake({
        passkeys: [key],
        answers: { [fn]: () => ({ status, gym_id: "secret-row" }) },
      });
      const answer = await send(refused.deps, route, {
        ...body,
        confirm: await key.get(challenge(), { counter: 2 }),
      }, session());
      assertEquals(answer.res.status, code, `${route} ${status}`);
      assertEquals(answer.json, { ok: false, error: status });
      assert(!answer.text.includes("secret-row"), status);
      assert(!answer.logs.join().includes("@"), status);
    }
  }
});

Deno.test("security shows nothing unless the database says ok", async () => {
  const statuses = ["second_passkey", "blocked", "no_session", "refused", ""];
  for (const status of statuses) {
    const db = fake({
      answers: {
        owner_console_security: () => ({ status, passkeys: ["secret-row"] }),
      },
    });
    const out = await send(db.deps, "security", {}, session());
    assert(out.res.status !== 200, status);
    assertEquals(out.json.ok, false);
    assert(!out.text.includes("secret-row"), status);
  }
});

Deno.test("audit passes its page on and shows nothing unless ok", async () => {
  const data = { rows: [], more: false, chain: null };
  const db = fake({
    answers: { owner_console_audit: () => ({ status: "ok", ...data }) },
  });
  const pages: [number | null, boolean][] = [
    [null, false],
    [1, true],
    [Number.MAX_SAFE_INTEGER, false],
  ];
  for (const [before, problems] of pages) {
    db.calls.length = 0;
    const out = await send(db.deps, "audit", { before, problems }, session());
    assertEquals(out.json, { ok: true, ...data });
    const { p_ip: _, ...args } = db.args("owner_console_audit");
    assertEquals(args, {
      p_token_hash: await hashed(TOKEN),
      p_before: before,
      p_problems: problems,
    });
  }
  const statuses = ["second_passkey", "blocked", "no_session", "refused", ""];
  for (const status of statuses) {
    const refused = fake({
      answers: {
        owner_console_audit: () => ({ status, rows: ["secret-row"] }),
      },
    });
    const out = await send(
      refused.deps,
      "audit",
      { before: null, problems: false },
      session(),
    );
    assert(out.res.status !== 200, status);
    assertEquals(out.json.ok, false);
    assert(!out.text.includes("secret-row"), status);
  }
});

Deno.test("the gym routes pass on only their own fields, and show nothing unless ok", async () => {
  const id = "22222222-2222-4222-8222-222222222222";
  const cases: [string, Record<string, unknown>, string, object][] = [
    ["gyms", {}, "owner_console_gyms", {}],
    ["gym", { gym_id: id }, "owner_console_gym", { p_gym: id }],
    [
      "save_note",
      { gym_id: id, body: "ملاحظة\n<b>", version: 3 },
      "owner_console_save_note",
      { p_gym: id, p_body: "ملاحظة\n<b>", p_version: 3 },
    ],
  ];
  for (const [route, body, name, extra] of cases) {
    const data = { name: "Sample", note: null };
    const db = fake({
      answers: { [name]: () => ({ status: "ok", ...data }) },
    });
    const out = await send(db.deps, route, body, session());
    assertEquals(out.json, { ok: true, ...data }, route);
    const { p_ip: _, ...args } = db.args(name);
    assertEquals(args, { p_token_hash: await hashed(TOKEN), ...extra }, route);
    const statuses = [
      "second_passkey",
      "blocked",
      "no_session",
      "gym_not_found",
      "note_changed",
      "invalid_note",
      "throttled",
      "",
    ];
    for (const status of statuses) {
      const refused = fake({
        answers: { [name]: () => ({ status, name: "secret-row" }) },
      });
      const answer = await send(refused.deps, route, body, session());
      assert(answer.res.status !== 200, `${route} ${status}`);
      assertEquals(answer.json.ok, false);
      assert(!answer.text.includes("secret-row"), `${route} ${status}`);
    }
  }
});

Deno.test("a note of 4,000 escaped Arabic characters fits its route alone", async () => {
  const id = "22222222-2222-4222-8222-222222222222";
  const raw = `{"gym_id":"${id}","version":0,"body":"${
    "\\u0646".repeat(4000)
  }"}`;
  assert(raw.length > 16 * 1024);
  const db = fake();
  const out = await send(db.deps, "save_note", {}, { ...session(), raw });
  assertEquals(out.res.status, 200);
  assertEquals(db.args("owner_console_save_note").p_body, "ن".repeat(4000));
  const other = await send(db.deps, "gym", {}, {
    ...session(),
    raw: `{"gym_id":"${id}"${" ".repeat(16 * 1024)}}`,
  });
  assertEquals(other.res.status, 400);
});

Deno.test("sign out and security pass through", async () => {
  const data = { passkeys: [], sessions: [], log: [], blocked: false };
  const db = fake({
    answers: {
      owner_console_security: () => ({ status: "ok", ...data }),
    },
  });
  const out = await send(db.deps, "security", {}, session());
  assertEquals(out.json, { ok: true, ...data });
  const bye = await send(db.deps, "sign_out", {}, session());
  assertEquals(bye.json, { ok: true });
  assertEquals(
    db.args("owner_console_sign_out").p_token_hash,
    await hashed(TOKEN),
  );
});

// ---------------------------------------------------------------------------
// Emails

const rows = [
  {
    id: 1,
    email: RECIPIENT,
    kind: "sign_in",
    data: { label: "Key 1" },
    created_at: "2026-12-27T10:00:00+00:00",
  },
  {
    id: 2,
    email: RECIPIENT,
    kind: "daily",
    data: { last_id: 4 },
    created_at: "2026-12-27T10:00:00+00:00",
  },
];

Deno.test("admin_mail needs the whole token, else it does not exist", async () => {
  const cases: [string | undefined, string | null, string][] = [
    [undefined, ADMIN, "POST"],
    ["", "", "POST"],
    ["short", "short", "POST"],
    ["A".repeat(31), "A".repeat(31), "POST"],
    [ADMIN, null, "POST"],
    [ADMIN, "", "POST"],
    [ADMIN, "A".repeat(39), "POST"],
    [ADMIN, "A".repeat(39) + "B", "POST"],
    [ADMIN, ADMIN, "GET"],
    [ADMIN, ADMIN, "OPTIONS"],
  ];
  for (const [adminToken, given, method] of cases) {
    const db = fake({ adminToken, mailReady: true });
    const headers: Record<string, string> = {};
    if (given !== null) headers["x-desk-admin"] = given;
    const out = await send(db.deps, "admin_mail", {}, {
      headers,
      method,
      origin: null,
    });
    assertEquals(out.res.status, 404);
    assertEquals(out.json, { ok: false, error: "not_found" });
    assertEquals(db.calls, []);
  }
});

Deno.test("admin_mail prepares, sends and counts", async () => {
  let n = 0;
  const db = fake({
    adminToken: ADMIN,
    mailReady: true,
    answers: { owner_console_mail_claim: () => rows },
    send: () => Promise.resolve(n++ === 0 ? null : "http_503"),
  });
  const out = await send(db.deps, "admin_mail", {}, {
    origin: null,
    headers: { "x-desk-admin": ADMIN },
  });
  assertEquals(out.res.status, 200);
  assertEquals(out.json, { ok: true, sent: 1, failed: 1, mail: "ready" });
  assertEquals(out.res.headers.get("access-control-allow-origin"), null);
  assertEquals(db.names(), [
    "owner_console_mail_prepare",
    "owner_console_mail_claim",
    "owner_console_mail_done",
    "owner_console_mail_done",
  ]);
  assertEquals(db.calls[2].args, { p_id: 1, p_error: null });
  assertEquals(db.calls[3].args, { p_id: 2, p_error: "http_503" });
  assertEquals(db.mails[0].to, RECIPIENT);
  assertEquals(out.logs, ["mail_failed", "ok"]);
});

Deno.test("admin_mail claims nothing when mail is not set up, and reports errors", async () => {
  const off = fake({ adminToken: ADMIN });
  const init = { origin: null, headers: { "x-desk-admin": ADMIN } };
  const out = await send(off.deps, "admin_mail", {}, init);
  assertEquals(out.json, {
    ok: true,
    sent: 0,
    failed: 0,
    mail: "not_configured",
  });
  assertEquals(off.names(), ["owner_console_mail_prepare"]);
  const broken = fake({
    adminToken: ADMIN,
    mailReady: true,
    answers: {
      owner_console_mail_claim: () => {
        throw new Error("x");
      },
    },
  });
  assertEquals(
    (await send(broken.deps, "admin_mail", {}, init)).res.status,
    500,
  );
});

Deno.test("admin_mail still sends the alerts when the daily email fails", async () => {
  const db = fake({
    adminToken: ADMIN,
    mailReady: true,
    answers: {
      owner_console_mail_prepare: () => {
        throw new Error("x");
      },
      owner_console_mail_claim: () => rows,
    },
  });
  const out = await send(db.deps, "admin_mail", {}, {
    origin: null,
    headers: { "x-desk-admin": ADMIN },
  });
  assertEquals(db.mails.length, 2);
  assertEquals(db.names().filter((n) => n.endsWith("mail_done")).length, 2);
  assertEquals(out.res.status, 500);
  assertEquals(out.json, { ok: false, error: "error" });
});

Deno.test("sign-in queues the mail without waiting, and a failure changes nothing", async () => {
  const key = await Authenticator.create();
  const failures: Parameters<typeof fake>[0][] = [
    { send: () => Promise.resolve("timeout") },
    { send: () => Promise.reject(new Error(RECIPIENT)) },
    {
      answers: {
        owner_console_mail_claim: () => {
          throw new Error(RECIPIENT);
        },
      },
    },
    {
      answers: {
        owner_console_mail_claim: () => rows,
        owner_console_mail_done: () => {
          throw new Error("x");
        },
      },
    },
  ];
  for (const failing of failures) {
    const db = fake({
      passkeys: [key],
      mailReady: true,
      ...failing,
      answers: {
        owner_console_mail_claim: () => rows,
        ...failing!.answers,
      },
    });
    const response = await key.get(challenge());
    const original = console.log;
    const later: string[] = [];
    console.log = (word: string) => later.push(word);
    let out;
    try {
      out = await send(db.deps, "sign_in", { response });
      await Promise.all(db.work);
    } finally {
      console.log = original;
    }
    assertEquals(out.res.status, 200);
    assertEquals(out.json.ok, true);
    assertEquals(db.work.length, 1);
    for (const word of [...out.logs, ...later]) {
      assert(WORDS.includes(word), word);
    }
  }
});

Deno.test("which routes send mail, and only when mail is set up", async () => {
  const key = await Authenticator.create();
  const proof = () => key.get(challenge());
  const cases: [string, unknown, boolean][] = [
    ["redeem", { code: "0".repeat(32) }, true],
    ["sign_in", { response: await proof() }, true],
    [
      "register",
      { label: "k", response: await key.register(challenge()) },
      true,
    ],
    [
      "revoke_passkey",
      { passkey_id: PASSKEY_ID, confirm: await proof() },
      true,
    ],
    ["sign_out_everywhere", { confirm: await proof() }, true],
    ["sign_out", {}, false],
    ["security", {}, false],
    ["audit", { before: null, problems: false }, false],
    ["gyms", {}, false],
    ["gym", { gym_id: PASSKEY_ID }, false],
    ["save_note", { gym_id: PASSKEY_ID, body: "x", version: 0 }, false],
    ["sign_in_options", {}, false],
  ];
  for (const [route, body, mails] of cases) {
    for (const mailReady of [true, false]) {
      const db = fake({ passkeys: [key], mailReady });
      await send(db.deps, route, body, session());
      await Promise.all(db.work);
      assertEquals(
        db.names().includes("owner_console_mail_claim"),
        mails && mailReady,
        route,
      );
    }
  }
});
