import { assert, assertEquals, assertNotEquals } from "@std/assert";
import {
  GENESIS,
  opHash,
  payloadHash,
  sha256Hex,
} from "../_shared/desk/hash.ts";
import {
  type ApplyResult,
  type Deps,
  type DeskAuth,
  DeskGoneError,
  type DoorCheckResult,
  type DoorRotateResult,
  handleDesk,
  type LinkCodeResult,
  type PairResult,
  type PullResult,
  type RequestResult,
  type StatusResult,
  type UpdateFeed,
} from "./handler.ts";

const NOW = Date.parse("2026-12-09T12:00:00Z");
const KEY = "K".repeat(43);
const DESK = "0194a1b2-0000-7000-8000-0000000000d1";
const GYM = "0194a1b2-0000-7000-8000-0000000000a1";
const TX = "0194a1b2-0000-7000-8000-000000000001";
const U = (n: number) =>
  `0194a1b2-0000-7000-8000-${n.toString(16).padStart(12, "0")}`;
const ORIGIN = "http://tauri.localhost";

const ACTIVE: DeskAuth = {
  desk_id: DESK,
  gym_id: GYM,
  status: "active",
  retired_at: null,
};

const NOW_FOR_GYM = Date.parse("2026-12-21T12:00:00Z");
const GP = (n: number) => `gym-pictures/${U(n)}`;

type Opts = {
  auth?: DeskAuth | null;
  rateOk?: boolean;
  cloudUntil?: string | null;
  pair?: PairResult;
  apply?: () => Promise<ApplyResult>;
  latest?: string | null;
  signed?: string | null;
  throwIn?: string;
  adminToken?: string;
  drain?: () => Promise<unknown>;
  announce?: () => Promise<unknown>;
  waitUntil?: boolean;
  snapshots?: { gym: string; paths: string[] }[];
  photos?: { gym: string; files: { name: string; createdAt: number }[] }[];
  livePhotos?: Record<string, string[]>;
  bodyFolders?: string[];
  bodyFiles?: Record<string, string[]>;
  bodyPeople?: string[];
  liveBodyPhotos?: Record<string, string[]>;
  gymLive?: string[];
  gymCloud?: { publicId: string; createdAt: number }[] | null;
  link?: LinkCodeResult;
  doorCheck?: DoorCheckResult;
  doorRotate?: DoorRotateResult;
  feed?: UpdateFeed;
  request?: RequestResult;
  members?: () => Promise<unknown>;
  coachJoins?: () => Promise<unknown>;
  checkinReminders?: () => Promise<unknown>;
  coachMessages?: () => Promise<unknown>;
  reports?: () => Promise<unknown>;
};

function setup(opts: Opts = {}) {
  const calls = {
    pair: [] as {
      code: string;
      deviceName: string;
      ip: string;
      keyHash: string;
    }[],
    auth: [] as string[],
    rate: [] as string[],
    status: [] as string[],
    apply: [] as { deskId: string; batch: Record<string, unknown> }[],
    pull: [] as unknown[],
    upload: [] as { bucket: string; path: string }[],
    signed: [] as { bucket: string; path: string; seconds: number }[],
    removed: [] as string[][],
    removedPhotos: [] as string[][],
    removedBody: [] as string[][],
    gymDestroyed: [] as string[],
    livePhotoGyms: [] as string[],
    link: [] as { deskId: string; customerId: string }[],
    doorCheck: [] as { deskId: string; code: string }[],
    doorRotate: [] as string[],
    decide: [] as {
      deskId: string;
      staffId: string;
      requestId: string;
      decision: string;
      text: string | null;
    }[],
    failedReq: [] as { deskId: string; requestId: string; code: string }[],
    members: 0,
    coachJoins: 0,
    checkinReminders: 0,
    coachMessages: 0,
    reports: 0,
    record: [] as { deskId: string; version: string }[],
    feed: 0,
    drained: 0,
    announced: 0,
    waited: [] as Promise<unknown>[],
  };
  const boom = (name: string) => {
    if (opts.throwIn === name) throw new Error("secret detail: " + KEY);
  };
  const deps: Deps = {
    now: () => NOW,
    randomBytes: (n) => new Uint8Array(n).fill(7),
    pair: (input) => {
      boom("pair");
      calls.pair.push(input);
      return Promise.resolve(
        opts.pair ?? {
          result: "ok",
          desk_id: DESK,
          gym_id: GYM,
          gym_name: "Gym One",
          keys: [{ key_id: U(9), key: "a2V5" }],
          has_snapshot: true,
        },
      );
    },
    auth: (hash) => {
      boom("auth");
      calls.auth.push(hash);
      return Promise.resolve(opts.auth === undefined ? ACTIVE : opts.auth);
    },
    rateCheck: (id) => {
      calls.rate.push(id);
      return Promise.resolve(opts.rateOk ?? true);
    },
    status: (id) => {
      calls.status.push(id);
      const s: StatusResult = {
        desk_state: "active",
        license: "perpetual",
        cloud_until: opts.cloudUntil ?? null,
        needs_full_upload: false,
        keys: [{ key_id: U(9), key: "a2V5" }],
        server_time: NOW,
        unseen_alerts: 2,
      };
      return Promise.resolve(s);
    },
    apply: (deskId, batch) => {
      boom("apply");
      calls.apply.push({ deskId, batch: batch as Record<string, unknown> });
      return (opts.apply ?? (() =>
        Promise.resolve({
          chain_seq: 2,
          results: [{ tx_id: TX, status: "applied" }],
          extra: [],
        })))();
    },
    pull: (_id, input) => {
      calls.pull.push(input);
      const r: PullResult = {
        rows: [{ table: "customers", row: { id: "c" } }],
        through: 9,
      };
      return Promise.resolve(r);
    },
    linkCode: (deskId, customerId) => {
      boom("linkCode");
      calls.link.push({ deskId, customerId });
      return Promise.resolve(
        opts.link ?? {
          result: "ok",
          code: "K7QX2M",
          expires_at: "2026-12-10T12:00:00Z",
        },
      );
    },
    doorCodeCheck: (deskId, code) => {
      boom("doorCodeCheck");
      calls.doorCheck.push({ deskId, code });
      return Promise.resolve(opts.doorCheck ?? { result: "ok" });
    },
    doorCodeRotate: (deskId) => {
      boom("doorCodeRotate");
      calls.doorRotate.push(deskId);
      return Promise.resolve(
        opts.doorRotate ?? {
          result: "ok",
          code: "K7QX2MK7QX2MK7QX",
          rotated_at: "2026-12-09T12:00:00Z",
        },
      );
    },
    requestDecide: (deskId, input) => {
      boom("requestDecide");
      calls.decide.push({ deskId, ...input });
      return Promise.resolve(opts.request ?? { ok: true });
    },
    requestFailed: (deskId, input) => {
      boom("requestFailed");
      calls.failedReq.push({ deskId, ...input });
      return Promise.resolve(opts.request ?? { ok: true });
    },
    drainMemberRequests: opts.members === undefined ? undefined : () => {
      calls.members++;
      return opts.members!();
    },
    drainCoachJoins: opts.coachJoins === undefined ? undefined : () => {
      calls.coachJoins++;
      return opts.coachJoins!();
    },
    drainCheckinReminders: opts.checkinReminders === undefined
      ? undefined
      : () => {
        calls.checkinReminders++;
        return opts.checkinReminders!();
      },
    drainCoachMessages: opts.coachMessages === undefined ? undefined : () => {
      calls.coachMessages++;
      return opts.coachMessages!();
    },
    contentReports: opts.reports === undefined ? undefined : () => {
      calls.reports++;
      return opts.reports!();
    },
    updateFeed: () => {
      boom("updateFeed");
      calls.feed++;
      return Promise.resolve(opts.feed ?? { paused: false, releases: [] });
    },
    recordUpdateCheck: (deskId, version) => {
      calls.record.push({ deskId, version });
      return Promise.resolve();
    },
    signedUploadUrl: (bucket, path) => {
      calls.upload.push({ bucket, path });
      return Promise.resolve(
        opts.signed === undefined ? "https://up.example/x" : opts.signed,
      );
    },
    signedUrl: (bucket, path, seconds) => {
      calls.signed.push({ bucket, path, seconds });
      return Promise.resolve(
        opts.signed === undefined ? "https://get.example/x" : opts.signed,
      );
    },
    latestSnapshot: () =>
      Promise.resolve(
        opts.latest === undefined ? `${GYM}/${DESK}/5.bin` : opts.latest,
      ),
    adminToken: () => opts.adminToken,
    drainAnnouncements: opts.announce === undefined ? undefined : () => {
      calls.announced++;
      return opts.announce!();
    },
    drainPush: opts.drain === undefined ? undefined : () => {
      calls.drained++;
      return opts.drain!();
    },
    waitUntil: opts.waitUntil
      ? (work) => {
        calls.waited.push(work);
      }
      : undefined,
    listSnapshots: () => Promise.resolve(opts.snapshots ?? []),
    removeSnapshots: (paths) => {
      calls.removed.push(paths);
      return Promise.resolve();
    },
    listPhotos: () => Promise.resolve(opts.photos ?? []),
    livePhotoIds: (gymId) => {
      calls.livePhotoGyms.push(gymId);
      return Promise.resolve(new Set(opts.livePhotos?.[gymId] ?? []));
    },
    removePhotos: (paths) => {
      calls.removedPhotos.push(paths);
      return Promise.resolve();
    },
    bodySweep: {
      listTop: (offset) =>
        Promise.resolve(
          offset > 0 ? [] : (opts.bodyFolders ?? []).map((name) => ({
            name,
            isFolder: true,
          })),
        ),
      listFolder: (folder, offset) =>
        Promise.resolve(
          offset > 0 ? [] : (opts.bodyFiles?.[folder] ?? []).map((name) => ({
            name,
            isFolder: false,
            // Long past the day a new file is left alone.
            createdAt: 0,
          })),
        ),
      livePhotoIds: (person) =>
        Promise.resolve(new Set(opts.liveBodyPhotos?.[person] ?? [])),
      existingPeople: (ids) =>
        Promise.resolve(
          new Set(ids.filter((id) => (opts.bodyPeople ?? []).includes(id))),
        ),
      remove: (paths) => {
        calls.removedBody.push(paths);
        return Promise.resolve();
      },
    },
    gymPictureSweep: {
      livePublicIds: () => Promise.resolve(opts.gymLive ?? []),
      cloudinary: opts.gymCloud === null ? null : {
        list: () =>
          Promise.resolve({ items: opts.gymCloud ?? [], nextCursor: null }),
        destroy: (publicId) => {
          calls.gymDestroyed.push(publicId);
          return Promise.resolve();
        },
      },
      now: () => NOW_FOR_GYM,
    },
  };
  return { deps, calls };
}

function request(
  route: string,
  body: unknown,
  headers: Record<string, string> = {},
  method = "POST",
) {
  return new Request(`https://x.supabase.co/functions/v1/desk_api/${route}`, {
    method,
    headers: { "content-type": "application/json", ...headers },
    body: method === "POST"
      ? (typeof body === "string" ? body : JSON.stringify(body))
      : undefined,
  });
}

const withKey = (extra: Record<string, string> = {}) => ({
  "x-desk-key": KEY,
  ...extra,
});

async function call(
  route: string,
  body: unknown,
  opts: Opts = {},
  headers: Record<string, string> = withKey(),
) {
  const { deps, calls } = setup(opts);
  const res = await handleDesk(request(route, body, headers), deps);
  const json = res.status === 204 ? null : await res.json();
  return { res, json, calls };
}

/** A real chained tx, so the hashes check out. */
async function chainedTx(
  seq: number,
  prev: string,
  over: Record<string, unknown> = {},
) {
  const row = {
    id: U(100 + seq),
    created_at: NOW,
    staff_id: U(1),
    tx_id: TX,
    check_in_id: U(5),
    reason: "wrong person",
  };
  const hash = await opHash(prev, {
    tx_id: TX,
    seq,
    table: "check_in_voids",
    action: "insert",
    row,
  });
  return {
    tx_id: TX,
    resend: false,
    ops: [{
      seq,
      prev_hash: prev,
      hash,
      table: "check_in_voids",
      action: "insert",
      row,
    }],
    ...over,
  };
}

const pushBody = (txs: unknown[], over: Record<string, unknown> = {}) => ({
  desk_id: DESK,
  client_time: NOW,
  local_restore: null,
  txs,
  ...over,
});

// ---- pair ----------------------------------------------------------------

Deno.test("pair: ok returns the key once and the keyring", async () => {
  const { res, json, calls } = await call(
    "pair",
    { code: "abcd-efgh", device_name: " Front PC " },
    {},
    {},
  );
  assertEquals(res.status, 200);
  assertEquals(json.ok, true);
  assertEquals(json.desk_id, DESK);
  assertEquals(json.gym, { id: GYM, name: "Gym One" });
  assertEquals(json.keys, [{ key_id: U(9), key: "a2V5" }]);
  assertEquals(json.has_snapshot, true);
  assertEquals(json.desk_key.length, 43);
  assert(/^[A-Za-z0-9_-]{43}$/.test(json.desk_key));
  // the database gets the normalized code and a hash of the key, never the key
  assertEquals(calls.pair.length, 1);
  assertEquals(calls.pair[0].code, "ABCDEFGH");
  assertEquals(calls.pair[0].deviceName, "Front PC");
  assertEquals(calls.pair[0].keyHash, await sha256Hex(json.desk_key));
  assertNotEquals(calls.pair[0].keyHash, json.desk_key);
  assertEquals(calls.auth.length, 0);
});

Deno.test("pair: a key_hash is passed on and no key is returned", async () => {
  const keyHash = "ab".repeat(32);
  const { res, json, calls } = await call(
    "pair",
    { code: "ABCDEFGH", device_name: "PC", key_hash: keyHash },
    {},
    {},
  );
  assertEquals(res.status, 200);
  assertEquals(json.ok, true);
  assertEquals(json.desk_id, DESK);
  assert(!("desk_key" in json));
  assertEquals(calls.pair.length, 1);
  assertEquals(calls.pair[0].keyHash, keyHash);
});

Deno.test("pair: a malformed key_hash is a 400 and never reaches the database", async () => {
  for (
    const key_hash of [
      "AB".repeat(32),
      "ab".repeat(31),
      "ab".repeat(33),
      "zz".repeat(32),
      "",
      5,
      null,
    ]
  ) {
    const { res, json, calls } = await call(
      "pair",
      { code: "ABCDEFGH", device_name: "PC", key_hash },
      {},
      {},
    );
    assertEquals(res.status, 400);
    assertEquals(json, { ok: false, error: "bad_request" });
    assertEquals(calls.pair.length, 0);
  }
});

Deno.test("pair: results map to HTTP statuses", async () => {
  const table: [string, number, string][] = [
    ["code_unknown", 404, "code_unknown"],
    ["code_expired", 410, "code_expired"],
    ["code_used", 410, "code_used"],
    ["key_in_use", 409, "key_in_use"],
    ["throttled", 429, "throttled"],
    ["bad_request", 400, "bad_request"],
    ["something_else", 500, "error"],
  ];
  for (const [result, status, error] of table) {
    const { res, json } = await call(
      "pair",
      { code: "ABCDEFGH", device_name: "PC" },
      { pair: { result } },
      {},
    );
    assertEquals(res.status, status, result);
    assertEquals(json, { ok: false, error }, result);
    if (result === "throttled") {
      assertEquals(res.headers.get("retry-after"), "600");
    }
    assert(!("desk_key" in json));
  }
});

Deno.test("pair: bad bodies never reach the database", async () => {
  for (
    const body of [
      {},
      { code: "ABC", device_name: "PC" },
      { code: "ABCDEFGH", device_name: "" },
      { code: "ABCDEFGH", device_name: "x".repeat(81) },
      { code: 12345678, device_name: "PC" },
      [],
      "x",
    ]
  ) {
    const { res, json, calls } = await call("pair", body, {}, {});
    assertEquals(res.status, 400);
    assertEquals(json, { ok: false, error: "bad_request" });
    assertEquals(calls.pair.length, 0);
  }
  const { res, json } = await call("pair", "{not json", {}, {});
  assertEquals(res.status, 400);
  assertEquals(json.error, "bad_request");
});

Deno.test("pair: the client address is passed on", async () => {
  const { deps, calls } = setup();
  await handleDesk(
    request("pair", { code: "ABCDEFGH", device_name: "PC" }, {
      "cf-connecting-ip": "5.6.7.8",
    }),
    deps,
  );
  assertEquals(calls.pair[0].ip, "5.6.7.8");
});

Deno.test("pair: a body over 4 KB is 413", async () => {
  const { res, json, calls } = await call(
    "pair",
    { code: "ABCDEFGH", device_name: "x".repeat(5000) },
    {},
    {},
  );
  assertEquals(res.status, 413);
  assertEquals(json.error, "too_large");
  assertEquals(calls.pair.length, 0);
});

Deno.test("pair: a database failure is a plain 500 without details", async () => {
  const { res, json } = await call(
    "pair",
    { code: "ABCDEFGH", device_name: "PC" },
    { throwIn: "pair" },
    {},
  );
  assertEquals(res.status, 500);
  assertEquals(json, { ok: false, error: "error" });
});

// ---- auth and desk states --------------------------------------------------------------

Deno.test("auth: missing, malformed or unknown keys are 401 desk_key_invalid", async () => {
  for (
    const route of [
      "push",
      "pull",
      "status",
      "snapshot_get_url",
      "photo_get_url",
      "link_code",
      "door_code_check",
      "door_code_rotate",
      "request_decide",
      "request_failed",
    ]
  ) {
    for (
      const headers of [
        {} as Record<string, string>,
        { "x-desk-key": "short" },
        { "x-desk-key": "K".repeat(44) },
      ]
    ) {
      const { res, json, calls } = await call(route, {}, {}, headers);
      assertEquals(res.status, 401, route);
      assertEquals(json, { ok: false, error: "desk_key_invalid" });
      assertEquals(calls.auth.length, 0);
    }
    const unknown = await call(route, {}, { auth: null });
    assertEquals(unknown.res.status, 401, route);
    assertEquals(unknown.json.error, "desk_key_invalid");
  }
});

Deno.test("auth: the database gets SHA-256 of the key text", async () => {
  const { calls } = await call("status", {});
  assertEquals(calls.auth, [await sha256Hex(KEY)]);
});

Deno.test("auth: revoked, or retired more than 30 days, is 401 desk_revoked", async () => {
  const revoked: DeskAuth = { ...ACTIVE, status: "revoked" };
  const old: DeskAuth = {
    ...ACTIVE,
    status: "retired",
    retired_at: new Date(NOW - 31 * 86_400_000).toISOString(),
  };
  const noDate: DeskAuth = { ...ACTIVE, status: "retired", retired_at: null };
  for (const auth of [revoked, old, noDate]) {
    for (
      const route of [
        "push",
        "pull",
        "status",
        "snapshot_put_url",
        "photo_get_url",
        "link_code",
        "door_code_check",
        "door_code_rotate",
        "request_decide",
        "request_failed",
      ]
    ) {
      const { res, json } = await call(route, {}, { auth });
      assertEquals(res.status, 401, `${auth.status} ${route}`);
      assertEquals(json.error, "desk_revoked");
    }
  }
});

Deno.test("state table: a retired desk may push and ask for its status only", async () => {
  const retired: DeskAuth = {
    ...ACTIVE,
    status: "retired",
    retired_at: new Date(NOW - 86_400_000).toISOString(),
  };
  const push = await call("push", pushBody([await chainedTx(1, GENESIS)]), {
    auth: retired,
  });
  assertEquals(push.res.status, 200);
  assertEquals((await call("status", {}, { auth: retired })).res.status, 200);
  for (
    const [route, body] of [
      ["pull", { after_server_seq: 0 }],
      ["snapshot_put_url", { bytes: 10 }],
      ["snapshot_get_url", {}],
      ["photo_put_url", { photo_id: U(3) }],
      ["photo_get_url", { photo_id: U(3) }],
      ["link_code", { customer_id: U(3) }],
      ["door_code_check", { code: DOOR }],
      ["door_code_rotate", {}],
      [
        "request_decide",
        { request_id: U(5), staff_id: U(6), decision: "accept" },
      ],
      ["request_failed", { request_id: U(5), code: "not_active" }],
    ] as [string, unknown][]
  ) {
    const { res, json } = await call(route, body, { auth: retired });
    assertEquals(res.status, 403, route);
    assertEquals(json, { ok: false, error: "not_active" });
  }
});

Deno.test("the body's desk_id must be the key's desk", async () => {
  const other = U(0xbad);
  const push = await call("push", pushBody([], { desk_id: other }));
  assertEquals(push.res.status, 401);
  assertEquals(push.json.error, "desk_key_invalid");
  assertEquals(push.calls.apply.length, 0);
  const pull = await call("pull", { after_server_seq: 0, desk_id: other });
  assertEquals(pull.res.status, 401);
  const status = await call("status", { desk_id: other });
  assertEquals(status.res.status, 401);
  assertEquals(
    (await call("push", pushBody([], { desk_id: DESK.toUpperCase() }))).res
      .status,
    200,
  );
});

// ---- push ---------------------------------------------------------------------------

Deno.test("push: the server recomputes hashes and sends the batch to the database", async () => {
  const tx = await chainedTx(1, GENESIS);
  const { res, json, calls } = await call("push", pushBody([tx]));
  assertEquals(res.status, 200);
  assertEquals(json.ok, true);
  assertEquals(json.server_time, NOW);
  assertEquals(json.chain_seq, 2);
  assertEquals(json.results, [{ tx_id: TX, status: "applied" }]);

  assertEquals(calls.rate, [DESK]);
  assertEquals(calls.apply.length, 1);
  assertEquals(calls.apply[0].deskId, DESK);
  const batch = calls.apply[0].batch as {
    client_time: number;
    local_restore: unknown;
    txs: {
      tx_id: string;
      resend: boolean;
      payload_hash: string;
      invalid_code: unknown;
      ops: Record<string, unknown>[];
    }[];
  };
  assertEquals(batch.client_time, NOW);
  assertEquals(batch.local_restore, null);
  assertEquals(
    batch.txs[0].payload_hash,
    await payloadHash({ tx_id: TX, ops: tx.ops }),
  );
  assertEquals(batch.txs[0].invalid_code, null);
  assertEquals(batch.txs[0].ops[0].hash_ok, true);
  assertEquals(batch.txs[0].resend, false);
});

Deno.test("push: a wrong hash is flagged, not refused", async () => {
  const tx = await chainedTx(1, GENESIS);
  tx.ops[0].hash = "f".repeat(64);
  const { res, calls } = await call("push", pushBody([tx]));
  assertEquals(res.status, 200);
  const ops =
    (calls.apply[0].batch.txs as { ops: { hash_ok: boolean }[] }[])[0].ops;
  assertEquals(ops[0].hash_ok, false);
});

Deno.test("push: a row that breaks the rules gets an invalid_code", async () => {
  const tx = await chainedTx(1, GENESIS);
  (tx.ops[0].row as Record<string, unknown>).reason = "x".repeat(201);
  const { calls } = await call("push", pushBody([tx]));
  const sent = (calls.apply[0].batch.txs as { invalid_code: string }[])[0];
  assertEquals(sent.invalid_code, "text_too_long");
});

Deno.test("push: local_restore and resend are passed on; extra releases are merged as applied", async () => {
  const tx = await chainedTx(1, GENESIS, { resend: true });
  const { json, calls } = await call(
    "push",
    pushBody([tx], { local_restore: { at: 5, copy_seq: 3 } }),
    {
      apply: () =>
        Promise.resolve({
          chain_seq: 1,
          results: [{ tx_id: TX, status: "applied" }, {
            tx_id: "b",
            status: "blocked",
            blocked_by: "a",
          }],
          extra: ["c1", "c2"],
        }),
    },
  );
  assertEquals(calls.apply[0].batch.local_restore, { at: 5, copy_seq: 3 });
  assertEquals(
    (calls.apply[0].batch.txs as { resend: boolean }[])[0].resend,
    true,
  );
  assertEquals(json.results, [
    { tx_id: TX, status: "applied" },
    { tx_id: "b", status: "blocked", blocked_by: "a" },
    { tx_id: "c1", status: "applied" },
    { tx_id: "c2", status: "applied" },
  ]);
});

Deno.test("push: rate limited -> 429 with Retry-After", async () => {
  const { res, json, calls } = await call("push", pushBody([]), {
    rateOk: false,
  });
  assertEquals(res.status, 429);
  assertEquals(json, { ok: false, error: "rate_limited" });
  assertEquals(res.headers.get("retry-after"), "60");
  assertEquals(calls.apply.length, 0);
});

Deno.test("push: Cloud expired -> 402; open-ended or future Cloud passes", async () => {
  const expired = await call("push", pushBody([]), {
    cloudUntil: "2026-12-01T00:00:00Z",
  });
  assertEquals(expired.res.status, 402);
  assertEquals(expired.json, { ok: false, error: "cloud_expired" });
  assertEquals(expired.calls.apply.length, 0);
  assertEquals(
    (await call("push", pushBody([]), { cloudUntil: "2027-01-01T00:00:00Z" }))
      .res.status,
    200,
  );
  assertEquals(
    (await call("push", pushBody([]), { cloudUntil: null })).res.status,
    200,
  );
});

Deno.test("push: bad requests and sizes", async () => {
  for (
    const body of [
      {},
      { ...pushBody([]), txs: "x" },
      pushBody([{ tx_id: "t", ops: [] }]),
      {
        ...pushBody([]),
        client_time: "now",
      },
    ]
  ) {
    const { res, json, calls } = await call("push", body);
    assertEquals(res.status, 400);
    assertEquals(json.error, "bad_request");
    assertEquals(calls.apply.length, 0);
  }
  const big = await call(
    "push",
    pushBody([], { pad: "x".repeat(1024 * 1024 + 10) }),
  );
  assertEquals(big.res.status, 413);
  assertEquals(big.json.error, "too_large");
  // a number JSON can hold but JCS cannot hash
  const tx = await chainedTx(1, GENESIS);
  const text = JSON.stringify(pushBody([tx])).replace(
    '"created_at":' + NOW,
    '"created_at":1e999',
  );
  const res = await handleDesk(request("push", text, withKey()), setup().deps);
  assertEquals(res.status, 400);
});

Deno.test("push: the desk being refused mid-way is 401 desk_revoked", async () => {
  const { res, json } = await call(
    "push",
    pushBody([await chainedTx(1, GENESIS)]),
    {
      apply: () => Promise.reject(new DeskGoneError()),
    },
  );
  assertEquals(res.status, 401);
  assertEquals(json.error, "desk_revoked");
});

Deno.test("push: a database failure is a plain 500 and leaks nothing", async () => {
  const { res, json } = await call(
    "push",
    pushBody([await chainedTx(1, GENESIS)]),
    { throwIn: "apply" },
  );
  assertEquals(res.status, 500);
  assertEquals(json, { ok: false, error: "error" });
  assert(!JSON.stringify(json).includes(KEY));
});

// ---- pull, status ---------------------------------------------------------------------

Deno.test("pull: passes the cursor and returns rows and through", async () => {
  const { res, json, calls } = await call("pull", {
    after_server_seq: 5,
    include_own: true,
    limit: 50,
  });
  assertEquals(res.status, 200);
  assertEquals(json.through, 9);
  assertEquals(json.rows.length, 1);
  assertEquals(calls.pull, [{
    deskId: null,
    after: 5,
    includeOwn: true,
    limit: 50,
  }]);
  for (
    const bad of [{}, { after_server_seq: -1 }, {
      after_server_seq: 0,
      limit: 5000,
    }]
  ) {
    assertEquals((await call("pull", bad)).res.status, 400);
  }
});

Deno.test("status: returns the state and the keyring", async () => {
  const { res, json } = await call("status", {});
  assertEquals(res.status, 200);
  assertEquals(json.desk_state, "active");
  assertEquals(json.license, "perpetual");
  assertEquals(json.keys, [{ key_id: U(9), key: "a2V5" }]);
  assertEquals(json.unseen_alerts, 2);
  assertEquals(json.server_time, NOW);
  assertEquals((await call("status", [])).res.status, 400);
});

// ---- snapshots and photos -----------------------------------------------------------------

Deno.test("snapshot_put_url: a signed upload URL under the gym and desk", async () => {
  const { res, json, calls } = await call("snapshot_put_url", { bytes: 1000 });
  assertEquals(res.status, 200);
  assertEquals(json.url, "https://up.example/x");
  assertEquals(json.path, `${GYM}/${DESK}/${NOW}.bin`);
  assertEquals(calls.upload, [{
    bucket: "desk-snapshots",
    path: `${GYM}/${DESK}/${NOW}.bin`,
  }]);
  assertEquals(
    (await call("snapshot_put_url", { bytes: 60 * 1024 * 1024 })).res.status,
    400,
  );
  assertEquals((await call("snapshot_put_url", { bytes: 0 })).res.status, 400);
  assertEquals(
    (await call("snapshot_put_url", { bytes: 10 }, {
      cloudUntil: "2026-01-01T00:00:00Z",
    })).res.status,
    402,
  );
  assertEquals(
    (await call("snapshot_put_url", { bytes: 10 }, { signed: null })).res
      .status,
    500,
  );
});

Deno.test("snapshot_get_url: the newest snapshot, or 404 none", async () => {
  const { res, json, calls } = await call("snapshot_get_url", {});
  assertEquals(res.status, 200);
  assertEquals(json.url, "https://get.example/x");
  assertEquals(json.path, `${GYM}/${DESK}/5.bin`);
  assertEquals(calls.signed, [{
    bucket: "desk-snapshots",
    path: `${GYM}/${DESK}/5.bin`,
    seconds: 600,
  }]);
  const none = await call("snapshot_get_url", {}, { latest: null });
  assertEquals(none.res.status, 404);
  assertEquals(none.json, { ok: false, error: "none" });
});

Deno.test("photos: paths are the gym and a UUID", async () => {
  const photo = U(0x77);
  const put = await call("photo_put_url", { photo_id: photo });
  assertEquals(put.res.status, 200);
  assertEquals(put.calls.upload, [{
    bucket: "desk-photos",
    path: `${GYM}/${photo}.jpg`,
  }]);
  const get = await call("photo_get_url", { photo_id: photo });
  assertEquals(get.res.status, 200);
  assertEquals(get.calls.signed[0].path, `${GYM}/${photo}.jpg`);
  assertEquals(
    (await call("photo_get_url", { photo_id: photo }, { signed: null })).res
      .status,
    404,
  );
  for (
    const bad of [{}, { photo_id: "../x" }, { photo_id: `${photo}/../../y` }, {
      photo_id: 5,
    }]
  ) {
    assertEquals((await call("photo_put_url", bad)).res.status, 400);
    assertEquals((await call("photo_get_url", bad)).res.status, 400);
  }
  assertEquals(
    (await call("photo_put_url", { photo_id: photo }, {
      cloudUntil: "2026-01-01T00:00:00Z",
    })).res.status,
    402,
  );
});

// ---- link_code ----------------------------------------------------------------------------

Deno.test("link_code: the active desk gets a code for a customer", async () => {
  const { res, json, calls } = await call("link_code", {
    customer_id: U(0x42),
  });
  assertEquals(res.status, 200);
  assertEquals(json, {
    ok: true,
    code: "K7QX2M",
    expires_at: "2026-12-10T12:00:00Z",
  });
  assertEquals(calls.link, [{ deskId: DESK, customerId: U(0x42) }]);
  assertEquals(res.headers.get("cache-control"), "no-store");
});

Deno.test("link_code: the database answers map to HTTP codes", async () => {
  for (
    const [result, status, error] of [
      ["not_active", 403, "not_active"],
      ["unknown_customer", 404, "unknown_customer"],
      ["throttled", 429, "throttled"],
      ["whatever", 500, "error"],
    ] as [string, number, string][]
  ) {
    const { res, json } = await call("link_code", { customer_id: U(1) }, {
      link: { result },
    });
    assertEquals(res.status, status, result);
    assertEquals(json, { ok: false, error });
    assert(!JSON.stringify(json).includes('code":"'), result);
  }
  const throttled = await call("link_code", { customer_id: U(1) }, {
    link: { result: "throttled" },
  });
  assertEquals(throttled.res.headers.get("retry-after"), "600");
  // an ok answer without a code is a server error, never a half answer
  const half = await call("link_code", { customer_id: U(1) }, {
    link: { result: "ok" },
  });
  assertEquals(half.res.status, 500);
});

Deno.test("link_code: hostile bodies are 400 and reach nothing", async () => {
  for (
    const bad of [
      {},
      { customer_id: 5 },
      { customer_id: "" },
      { customer_id: "x".repeat(65) },
      { customer_id: "' or 1=1 --" },
      { customer_id: `${U(1)}\u202E` },
      { customer_id: U(1), desk_id: "nope" },
      [],
      "text",
      null,
    ]
  ) {
    const { res, calls } = await call("link_code", bad);
    assertEquals(res.status, 400, JSON.stringify(bad));
    assertEquals(calls.link.length, 0);
  }
  const other = await call("link_code", {
    customer_id: U(1),
    desk_id: U(0xbad),
  });
  assertEquals(other.res.status, 401);
  assertEquals(other.calls.link.length, 0);
});

Deno.test("link_code: a refused desk is 401, a failure never echoes", async () => {
  const gone = await call("link_code", { customer_id: U(1) }, {
    auth: { ...ACTIVE, status: "revoked" },
  });
  assertEquals(gone.res.status, 401);
  const boomed = await call("link_code", { customer_id: U(1) }, {
    throwIn: "linkCode",
  });
  assertEquals(boomed.res.status, 500);
  assertEquals(boomed.json, { ok: false, error: "error" });
  assert(!JSON.stringify(boomed.json).includes(KEY));
});

// ---- door_code_check and door_code_rotate ---------------------------------------------------

const DOOR = "K7QX2MK7QX2MK7QX";

Deno.test("door_code_check: the desk's code is checked, never logged", async () => {
  const logs: string[] = [];
  const original = console.log;
  console.log = (...args: unknown[]) => logs.push(args.join(" "));
  try {
    const { res, json, calls } = await call("door_code_check", {
      code: ` ${DOOR.toLowerCase()} `,
    });
    assertEquals(res.status, 200);
    assertEquals(json, { ok: true, match: true });
    assertEquals(calls.doorCheck, [{ deskId: DESK, code: DOOR }]);
    assertEquals(res.headers.get("cache-control"), "no-store");
  } finally {
    console.log = original;
  }
  assertEquals(logs, ["door_code_check"]);
  assert(!logs.join("").includes(DOOR));
});

Deno.test("door_code_check: the database answers map to HTTP codes", async () => {
  for (
    const [result, status, body] of [
      ["ok", 200, { ok: true, match: true }],
      ["mismatch", 200, { ok: true, match: false }],
      ["none", 200, { ok: true, match: false, none: true }],
      ["not_active", 403, { ok: false, error: "not_active" }],
      ["throttled", 429, { ok: false, error: "throttled" }],
      ["whatever", 500, { ok: false, error: "error" }],
    ] as [string, number, unknown][]
  ) {
    const { res, json } = await call("door_code_check", { code: DOOR }, {
      doorCheck: { result },
    });
    assertEquals(res.status, status, result);
    assertEquals(json, body, result);
  }
  const throttled = await call("door_code_check", { code: DOOR }, {
    doorCheck: { result: "throttled" },
  });
  assertEquals(throttled.res.headers.get("retry-after"), "600");
});

Deno.test("door_code_check: hostile bodies are 400 and reach nothing", async () => {
  for (
    const bad of [
      {},
      { code: 5 },
      { code: "" },
      { code: "x".repeat(65) },
      { code: DOOR.slice(1) },
      { code: "' or 1=1 --" },
      { code: `${DOOR.slice(1)}\u202E` },
      { code: `azm-checkin:${DOOR}` },
      { code: DOOR, desk_id: "nope" },
      [],
      "text",
      null,
    ]
  ) {
    const { res, calls } = await call("door_code_check", bad);
    assertEquals(res.status, 400, JSON.stringify(bad));
    assertEquals(calls.doorCheck.length, 0);
  }
  const other = await call("door_code_check", {
    code: DOOR,
    desk_id: U(0xbad),
  });
  assertEquals(other.res.status, 401);
  assertEquals(other.calls.doorCheck.length, 0);
});

Deno.test("door_code_check: a refused desk is 401, a failure never echoes", async () => {
  const gone = await call("door_code_check", { code: DOOR }, {
    auth: { ...ACTIVE, status: "revoked" },
  });
  assertEquals(gone.res.status, 401);
  const boomed = await call("door_code_check", { code: DOOR }, {
    throwIn: "doorCodeCheck",
  });
  assertEquals(boomed.res.status, 500);
  assertEquals(boomed.json, { ok: false, error: "error" });
  assert(!JSON.stringify(boomed.json).includes(KEY));
});

Deno.test("door_code_rotate: the new code is in the answer, never in the log", async () => {
  const logs: string[] = [];
  const original = console.log;
  console.log = (...args: unknown[]) => logs.push(args.join(" "));
  try {
    const { res, json, calls } = await call("door_code_rotate", {});
    assertEquals(res.status, 200);
    assertEquals(json, {
      ok: true,
      code: "K7QX2MK7QX2MK7QX",
      rotated_at: "2026-12-09T12:00:00Z",
    });
    assertEquals(calls.doorRotate, [DESK]);
    assertEquals(res.headers.get("cache-control"), "no-store");
  } finally {
    console.log = original;
  }
  assertEquals(logs, ["door_code_rotate"]);
});

Deno.test("door_code_rotate: the database answers map to HTTP codes", async () => {
  for (
    const [result, status, error] of [
      ["not_active", 403, "not_active"],
      ["whatever", 500, "error"],
    ] as [string, number, string][]
  ) {
    const { res, json } = await call("door_code_rotate", {}, {
      doorRotate: { result },
    });
    assertEquals(res.status, status, result);
    assertEquals(json, { ok: false, error });
  }
  // an ok answer without a code is a server error, never a half answer
  const half = await call("door_code_rotate", {}, {
    doorRotate: { result: "ok" },
  });
  assertEquals(half.res.status, 500);
});

Deno.test("door_code_rotate: hostile bodies are 400, another desk is 401", async () => {
  for (const bad of [[], "text", null, { desk_id: 5 }, { desk_id: "nope" }]) {
    const { res, calls } = await call("door_code_rotate", bad);
    assertEquals(res.status, 400, JSON.stringify(bad));
    assertEquals(calls.doorRotate.length, 0);
  }
  const other = await call("door_code_rotate", { desk_id: U(0xbad) });
  assertEquals(other.res.status, 401);
  assertEquals(other.calls.doorRotate.length, 0);
  const boomed = await call("door_code_rotate", {}, {
    throwIn: "doorCodeRotate",
  });
  assertEquals(boomed.res.status, 500);
  assertEquals(boomed.json, { ok: false, error: "error" });
});

// ---- request_decide and request_failed -------------------------------------------------

const DECIDE = { request_id: U(0x51), staff_id: U(0x52), decision: "accept" };

Deno.test("request_decide: the active desk's decision reaches the database with the staff id", async () => {
  const { res, json, calls } = await call("request_decide", {
    ...DECIDE,
    decision: "decline",
    text: "No transfer found",
  });
  assertEquals(res.status, 200);
  assertEquals(json, { ok: true });
  assertEquals(calls.decide, [{
    deskId: DESK,
    staffId: U(0x52),
    requestId: U(0x51),
    decision: "decline",
    text: "No transfer found",
  }]);
  assertEquals(res.headers.get("cache-control"), "no-store");
  const checking = await call("request_decide", {
    ...DECIDE,
    decision: "checking",
    text: null,
  });
  assertEquals(checking.calls.decide[0].text, null);
  const plain = await call("request_decide", DECIDE);
  assertEquals(plain.calls.decide[0].decision, "accept");
  assertEquals(plain.calls.decide[0].text, null);
});

Deno.test("request_decide: ids are lower-cased, the desk id may be named if it is the key's own", async () => {
  const upper = await call("request_decide", {
    ...DECIDE,
    request_id: U(0xab).toUpperCase(),
    staff_id: U(0xcd).toUpperCase(),
    desk_id: DESK,
  });
  assertEquals(upper.res.status, 200);
  assertEquals(upper.calls.decide[0].requestId, U(0xab));
  assertEquals(upper.calls.decide[0].staffId, U(0xcd));
});

Deno.test("request_decide: the database answers map to HTTP codes", async () => {
  for (
    const [error, status] of [
      ["already_decided", 409],
      ["not_open", 409],
      ["not_found", 404],
      ["bad_text", 400],
      ["whatever", 500],
    ] as [string, number][]
  ) {
    const { res, json } = await call("request_decide", DECIDE, {
      request: { ok: false, error },
    });
    assertEquals(res.status, status, error);
    assertEquals(json, {
      ok: false,
      error: status === 500 ? "error" : error,
    });
  }
  // an answer with no verdict at all is never a success
  const none = await call("request_decide", DECIDE, {
    request: {} as RequestResult,
  });
  assertEquals(none.res.status, 500);
});

Deno.test("request_decide: hostile bodies are 400 and reach nothing", async () => {
  for (
    const bad of [
      {},
      [],
      "text",
      null,
      { ...DECIDE, request_id: "nope" },
      { ...DECIDE, request_id: 5 },
      { ...DECIDE, request_id: `${U(1)}\u202E` },
      { ...DECIDE, request_id: "' or 1=1 --" },
      { ...DECIDE, staff_id: "nope" },
      { ...DECIDE, staff_id: undefined },
      { ...DECIDE, decision: "approve" },
      { ...DECIDE, decision: "ACCEPT" },
      { ...DECIDE, decision: ["accept"] },
      { ...DECIDE, decision: undefined },
      { ...DECIDE, text: 5 },
      { ...DECIDE, text: { a: 1 } },
      { ...DECIDE, text: "x".repeat(1001) },
      { ...DECIDE, desk_id: "nope" },
      { ...DECIDE, extra: 1 },
      { ...DECIDE, gym_id: GYM },
    ]
  ) {
    const { res, calls } = await call("request_decide", bad);
    assertEquals(res.status, 400, JSON.stringify(bad));
    assertEquals(calls.decide.length, 0);
  }
  const other = await call("request_decide", { ...DECIDE, desk_id: U(0xbad) });
  assertEquals(other.res.status, 401);
  assertEquals(other.calls.decide.length, 0);
  const huge = await call("request_decide", {
    ...DECIDE,
    text: "x".repeat(5000),
  });
  assertEquals(huge.res.status, 413);
  assertEquals(huge.calls.decide.length, 0);
  // hostile text is only a string: the database cleans it
  const hostile = await call("request_decide", {
    ...DECIDE,
    decision: "decline",
    text: "'; drop table member_requests; --<b>",
  });
  assertEquals(hostile.res.status, 200);
});

Deno.test("request_decide: a refused desk is 401, a failure never echoes, the member push runs after", async () => {
  const gone = await call("request_decide", DECIDE, {
    auth: { ...ACTIVE, status: "revoked" },
  });
  assertEquals(gone.res.status, 401);
  assertEquals(gone.calls.decide.length, 0);
  const boomed = await call("request_decide", DECIDE, {
    throwIn: "requestDecide",
  });
  assertEquals(boomed.res.status, 500);
  assertEquals(boomed.json, { ok: false, error: "error" });
  assert(!JSON.stringify(boomed.json).includes(KEY));
  // the push of the decision goes out; a failing push never changes the answer
  const pushed = await call("request_decide", DECIDE, {
    members: () => Promise.resolve({ requests: 1 }),
    waitUntil: true,
  });
  assertEquals(pushed.res.status, 200);
  assertEquals(pushed.calls.members, 1);
  const failing = await call("request_decide", DECIDE, {
    members: () => Promise.reject(new Error("secret " + KEY)),
    waitUntil: true,
  });
  assertEquals(failing.res.status, 200);
  await Promise.all(failing.calls.waited);
  // a lost race sends nothing
  const lost = await call("request_decide", DECIDE, {
    request: { ok: false, error: "already_decided" },
    members: () => Promise.resolve({}),
  });
  assertEquals(lost.calls.members, 0);
});

Deno.test("request_failed: the active desk reports a code the database knows", async () => {
  for (
    const code of [
      "price_changed",
      "package_unavailable",
      "renewed_meanwhile",
      "not_active",
      "freeze_limit",
      "customer_gone",
    ]
  ) {
    const { res, json, calls } = await call("request_failed", {
      request_id: U(0x51),
      code,
    });
    assertEquals(res.status, 200, code);
    assertEquals(json, { ok: true });
    assertEquals(calls.failedReq, [{
      deskId: DESK,
      requestId: U(0x51),
      code,
    }]);
  }
});

Deno.test("request_failed: hostile bodies are 400, the database answers map to HTTP codes", async () => {
  const body = { request_id: U(0x51), code: "not_active" };
  for (
    const bad of [
      {},
      [],
      null,
      "text",
      { ...body, request_id: "nope" },
      { ...body, request_id: 5 },
      { ...body, code: "price changed" },
      { ...body, code: "PRICE_CHANGED" },
      { ...body, code: "other" },
      { ...body, code: 5 },
      { ...body, code: undefined },
      { ...body, desk_id: "nope" },
      { ...body, extra: "x" },
      { ...body, staff_id: U(1) },
    ]
  ) {
    const { res, calls } = await call("request_failed", bad);
    assertEquals(res.status, 400, JSON.stringify(bad));
    assertEquals(calls.failedReq.length, 0);
  }
  const other = await call("request_failed", { ...body, desk_id: U(0xbad) });
  assertEquals(other.res.status, 401);
  for (
    const [error, status] of [
      ["not_open", 409],
      ["not_found", 404],
      ["bad_text", 400],
      ["whatever", 500],
    ] as [string, number][]
  ) {
    const r = await call("request_failed", body, {
      request: { ok: false, error },
    });
    assertEquals(r.res.status, status, error);
  }
  const boomed = await call("request_failed", body, {
    throwIn: "requestFailed",
  });
  assertEquals(boomed.res.status, 500);
  assertEquals(boomed.json, { ok: false, error: "error" });
});

Deno.test("admin_push also sends the member push, and a failure there changes nothing", async () => {
  const ok = await call(
    "admin_push",
    {},
    {
      adminToken: "T".repeat(40),
      drain: () => Promise.resolve({ sent: 1 }),
      members: () => Promise.resolve({ requests: 2, sent: 2 }),
    },
    { "x-desk-admin": "T".repeat(40) },
  );
  assertEquals(ok.res.status, 200);
  assertEquals(ok.json.members, { requests: 2, sent: 2 });
  assertEquals(ok.json.sent, 1);
  const failing = await call(
    "admin_push",
    {},
    {
      adminToken: "T".repeat(40),
      drain: () => Promise.resolve({ sent: 1 }),
      members: () => Promise.reject(new Error("secret " + KEY)),
    },
    { "x-desk-admin": "T".repeat(40) },
  );
  assertEquals(failing.res.status, 200);
  assertEquals(failing.json.members, undefined);
  assert(!JSON.stringify(failing.json).includes(KEY));
});

Deno.test("admin_push also sends the coach join push, and a failure there changes nothing", async () => {
  const ok = await call(
    "admin_push",
    {},
    {
      adminToken: "T".repeat(40),
      drain: () => Promise.resolve({ sent: 1 }),
      coachJoins: () => Promise.resolve({ joins: 1, sent: 2 }),
    },
    { "x-desk-admin": "T".repeat(40) },
  );
  assertEquals(ok.res.status, 200);
  assertEquals(ok.calls.coachJoins, 1);
  assertEquals(ok.json.coachJoins, { joins: 1, sent: 2 });
  assertEquals(ok.json.sent, 1);
  const only = await call(
    "admin_push",
    {},
    {
      adminToken: "T".repeat(40),
      coachJoins: () => Promise.resolve({ joins: 0 }),
    },
    { "x-desk-admin": "T".repeat(40) },
  );
  assertEquals(only.res.status, 200);
  assertEquals(only.json.skipped, "not_configured");
  assertEquals(only.json.coachJoins, { joins: 0 });
  const failing = await call(
    "admin_push",
    {},
    {
      adminToken: "T".repeat(40),
      drain: () => Promise.resolve({ sent: 1 }),
      coachJoins: () => Promise.reject(new Error("secret " + KEY)),
    },
    { "x-desk-admin": "T".repeat(40) },
  );
  assertEquals(failing.res.status, 200);
  assertEquals(failing.json.coachJoins, undefined);
  assert(!JSON.stringify(failing.json).includes(KEY));
});

Deno.test("admin_push also sends the check-in reminders, and a failure there changes nothing", async () => {
  const ok = await call(
    "admin_push",
    {},
    {
      adminToken: "T".repeat(40),
      drain: () => Promise.resolve({ sent: 1 }),
      checkinReminders: () => Promise.resolve({ reminders: 1, sent: 2 }),
    },
    { "x-desk-admin": "T".repeat(40) },
  );
  assertEquals(ok.res.status, 200);
  assertEquals(ok.calls.checkinReminders, 1);
  assertEquals(ok.json.checkinReminders, { reminders: 1, sent: 2 });
  assertEquals(ok.json.sent, 1);
  const only = await call(
    "admin_push",
    {},
    {
      adminToken: "T".repeat(40),
      checkinReminders: () => Promise.resolve({ reminders: 0 }),
    },
    { "x-desk-admin": "T".repeat(40) },
  );
  assertEquals(only.res.status, 200);
  assertEquals(only.json.skipped, "not_configured");
  assertEquals(only.json.checkinReminders, { reminders: 0 });
  const failing = await call(
    "admin_push",
    {},
    {
      adminToken: "T".repeat(40),
      drain: () => Promise.resolve({ sent: 1 }),
      checkinReminders: () => Promise.reject(new Error("secret " + KEY)),
    },
    { "x-desk-admin": "T".repeat(40) },
  );
  assertEquals(failing.res.status, 200);
  assertEquals(failing.json.checkinReminders, undefined);
  assert(!JSON.stringify(failing.json).includes(KEY));
});

Deno.test("admin_push also sends the coach message pushes, and a failure there changes nothing", async () => {
  const ok = await call(
    "admin_push",
    {},
    {
      adminToken: "T".repeat(40),
      drain: () => Promise.resolve({ sent: 1 }),
      checkinReminders: () => Promise.resolve({ reminders: 1 }),
      coachMessages: () => Promise.resolve({ threads: 1, sent: 2 }),
    },
    { "x-desk-admin": "T".repeat(40) },
  );
  assertEquals(ok.res.status, 200);
  assertEquals(ok.calls.coachMessages, 1);
  assertEquals(ok.json.coachMessages, { threads: 1, sent: 2 });
  assertEquals(ok.json.checkinReminders, { reminders: 1 });
  assertEquals(ok.json.sent, 1);
  const only = await call(
    "admin_push",
    {},
    {
      adminToken: "T".repeat(40),
      coachMessages: () => Promise.resolve({ threads: 0 }),
    },
    { "x-desk-admin": "T".repeat(40) },
  );
  assertEquals(only.res.status, 200);
  assertEquals(only.json.skipped, "not_configured");
  assertEquals(only.json.coachMessages, { threads: 0 });
  const failing = await call(
    "admin_push",
    {},
    {
      adminToken: "T".repeat(40),
      drain: () => Promise.resolve({ sent: 1 }),
      coachMessages: () => Promise.reject(new Error("secret " + KEY)),
    },
    { "x-desk-admin": "T".repeat(40) },
  );
  assertEquals(failing.res.status, 200);
  assertEquals(failing.json.coachMessages, undefined);
  assertEquals(failing.json.sent, 1);
  assert(!JSON.stringify(failing.json).includes(KEY));
});

// ---- HTTP details ----------------------------------------------------------------------

Deno.test("only POST (and OPTIONS); unknown routes are 404", async () => {
  const { deps } = setup();
  for (const method of ["GET", "PUT", "DELETE", "PATCH"]) {
    const res = await handleDesk(request("push", {}, withKey(), method), deps);
    assertEquals(res.status, 405, method);
    assertEquals(res.headers.get("allow"), "POST, OPTIONS");
  }
  const none = await handleDesk(request("nope", {}, withKey()), deps);
  assertEquals(none.status, 404);
  const root = await handleDesk(
    new Request("https://x.supabase.co/functions/v1/desk_api", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: "{}",
    }),
    deps,
  );
  assertEquals(root.status, 404);
  const text = await handleDesk(
    request("push", {}, { ...withKey(), "content-type": "text/plain" }),
    deps,
  );
  assertEquals(text.status, 415);
});

Deno.test("CORS: only the Tauri origins; preflight answers", async () => {
  const { deps } = setup();
  for (const origin of ["http://tauri.localhost", "tauri://localhost"]) {
    const pre = await handleDesk(
      new Request("https://x.supabase.co/functions/v1/desk_api/push", {
        method: "OPTIONS",
        headers: { origin, "access-control-request-method": "POST" },
      }),
      deps,
    );
    assertEquals(pre.status, 204);
    assertEquals(pre.headers.get("access-control-allow-origin"), origin);
    assertEquals(
      pre.headers.get("access-control-allow-headers"),
      "content-type, x-desk-key",
    );
    assertEquals(
      pre.headers.get("access-control-allow-methods"),
      "POST, OPTIONS",
    );
    assertEquals(pre.headers.get("vary"), "origin");
  }
  for (
    const origin of [
      "https://evil.example",
      "http://tauri.localhost.evil.example",
      "null",
      "",
    ]
  ) {
    const pre = await handleDesk(
      new Request("https://x.supabase.co/functions/v1/desk_api/push", {
        method: "OPTIONS",
        headers: { origin },
      }),
      deps,
    );
    assertEquals(pre.status, 403, origin);
    assertEquals(pre.headers.get("access-control-allow-origin"), null);
  }
  const noOrigin = await handleDesk(
    new Request("https://x.supabase.co/functions/v1/desk_api/push", {
      method: "OPTIONS",
    }),
    deps,
  );
  assertEquals(noOrigin.status, 403);

  // real responses carry the header for an allowed origin only
  const ok = await handleDesk(
    request("status", {}, withKey({ origin: ORIGIN })),
    deps,
  );
  assertEquals(ok.headers.get("access-control-allow-origin"), ORIGIN);
  const err = await handleDesk(request("status", {}, { origin: ORIGIN }), deps);
  assertEquals(err.status, 401);
  assertEquals(err.headers.get("access-control-allow-origin"), ORIGIN);
  const evil = await handleDesk(
    request("status", {}, withKey({ origin: "https://evil.example" })),
    deps,
  );
  assertEquals(evil.headers.get("access-control-allow-origin"), null);
});

Deno.test("responses are not cached and never carry the key or the code", async () => {
  const logs: string[] = [];
  const original = console.log;
  console.log = (...args: unknown[]) => logs.push(args.join(" "));
  try {
    const bodies: string[] = [];
    for (
      const [route, body, headers] of [
        ["pair", { code: "ABCDEFGH", device_name: "PC" }, {}],
        ["push", pushBody([await chainedTx(1, GENESIS)]), withKey()],
        ["status", {}, withKey()],
        ["pull", { after_server_seq: 0 }, withKey()],
        ["push", pushBody([]), { "x-desk-key": "bad" }],
      ] as [string, unknown, Record<string, string>][]
    ) {
      const { deps } = setup();
      const res = await handleDesk(request(route, body, headers), deps);
      assertEquals(res.headers.get("cache-control"), "no-store");
      assertEquals(res.headers.get("x-content-type-options"), "nosniff");
      bodies.push(await res.text());
    }
    const { deps } = setup({ throwIn: "apply" });
    await handleDesk(
      request("push", pushBody([await chainedTx(1, GENESIS)]), withKey()),
      deps,
    );
    const all = bodies.join("\n") + logs.join("\n");
    assert(!all.includes(KEY), "the desk key is never echoed or logged");
    assert(
      !all.includes("ABCDEFGH"),
      "the pairing code is never echoed or logged",
    );
    assert(!logs.some((l) => l.length > 40), "logs are single words");
  } finally {
    console.log = original;
  }
});

// ---- admin_retention -----------------------------------------------------------------------

const ADMIN = "a".repeat(40);
const adminHeaders = (token = ADMIN) => ({ "x-desk-admin": token });
const snap = (gym: string, iso: string, desk = "d1") =>
  `${gym}/${desk}/${Date.parse(iso)}.bin`;

Deno.test("admin_retention: the route does not exist without a long enough token", async () => {
  for (const adminToken of [undefined, "", "short", "a".repeat(31)]) {
    const { res, json, calls } = await call(
      "admin_retention",
      {},
      { adminToken },
      adminHeaders("a".repeat(31)),
    );
    assertEquals(res.status, 404);
    assertEquals(json, { ok: false, error: "not_found" });
    assertEquals(calls.removed, []);
  }
});

Deno.test("admin_retention: a wrong or missing token is 401 with the same body", async () => {
  const wrong = await call("admin_retention", {}, { adminToken: ADMIN }, {
    "x-desk-admin": "b".repeat(40),
  });
  const missing = await call("admin_retention", {}, { adminToken: ADMIN }, {});
  const deskKey = await call("admin_retention", {}, { adminToken: ADMIN }, {
    "x-desk-key": KEY,
  });
  for (const r of [wrong, missing, deskKey]) {
    assertEquals(r.res.status, 401);
    assertEquals(r.json, { ok: false, error: "unauthorized" });
    assertEquals(r.calls.removed, []);
  }
});

Deno.test("admin_retention: a request with an Origin is refused, even with the token", async () => {
  const { res, json, calls } = await call(
    "admin_retention",
    {},
    { adminToken: ADMIN },
    { ...adminHeaders(), origin: ORIGIN },
  );
  assertEquals(res.status, 403);
  assertEquals(json, { ok: false, error: "forbidden_origin" });
  assertEquals(calls.removed, []);
  // No CORS headers either.
  assertEquals(res.headers.get("access-control-allow-origin"), null);
});

Deno.test("admin_retention: deletes what the rule drops, per gym, in chunks of 100", async () => {
  const keepGym = "gym-keep";
  const oldGym = "gym-old";
  // 150 old files in one day: 149 go (the newest of the day stays).
  const many = Array.from(
    { length: 150 },
    (_, i) =>
      `${oldGym}/d1/${Date.parse("2026-05-01T00:00:00Z") + i * 1000}.bin`,
  );
  const { res, json, calls } = await call(
    "admin_retention",
    {},
    {
      adminToken: ADMIN,
      snapshots: [
        { gym: keepGym, paths: [snap(keepGym, "2026-12-09T03:00:00Z")] },
        { gym: oldGym, paths: [...many, `${oldGym}/d1/notes.txt`] },
      ],
    },
    adminHeaders(),
  );
  assertEquals(res.status, 200);
  assertEquals(json, { ok: true, gyms: 2, deleted: 149, photos_deleted: 0 });
  assertEquals(calls.removed.map((c) => c.length), [100, 49]);
  const removed = calls.removed.flat();
  assertEquals(removed.includes(many[149]), false); // the newest stays
  assertEquals(removed.includes(`${oldGym}/d1/notes.txt`), false);
  // Counts only: nothing identifying in the answer.
  assertEquals(JSON.stringify(json).includes(oldGym), false);
});

Deno.test("admin_retention: never deletes a path outside the gym's own folder", async () => {
  const { json, calls } = await call(
    "admin_retention",
    {},
    {
      adminToken: ADMIN,
      snapshots: [{
        gym: "g1",
        paths: [
          snap("g2", "2020-01-01T03:00:00Z"),
          snap("g2", "2020-01-01T05:00:00Z"),
          snap("g1", "2020-01-01T05:00:00Z"),
        ],
      }],
    },
    adminHeaders(),
  );
  assertEquals(json, { ok: true, gyms: 1, deleted: 0, photos_deleted: 0 });
  assertEquals(calls.removed, []);
});

Deno.test("admin_retention: needs a JSON body of {} and POST", async () => {
  const opts = { adminToken: ADMIN };
  assertEquals(
    (await call("admin_retention", { x: 1 }, opts, adminHeaders())).res.status,
    400,
  );
  assertEquals(
    (await call("admin_retention", "not json", opts, adminHeaders())).res
      .status,
    400,
  );
  const { deps } = setup(opts);
  const get = await handleDesk(
    request("admin_retention", {}, adminHeaders(), "GET"),
    deps,
  );
  assertEquals(get.status, 405);
  const text = await handleDesk(
    new Request("https://x.supabase.co/functions/v1/desk_api/admin_retention", {
      method: "POST",
      headers: { "content-type": "text/plain", ...adminHeaders() },
      body: "{}",
    }),
    deps,
  );
  assertEquals(text.status, 415);
});

Deno.test("admin_retention: a storage failure is a plain 500 without details", async () => {
  const { deps } = setup({ adminToken: ADMIN });
  deps.listSnapshots = () => Promise.reject(new Error("secret " + ADMIN));
  const res = await handleDesk(
    request("admin_retention", {}, adminHeaders()),
    deps,
  );
  assertEquals(res.status, 500);
  assertEquals(await res.json(), { ok: false, error: "error" });
});

// ---- admin_retention: photos --------------------------------------------------------------

const P = (n: number) =>
  `0190a1b2-c3d4-7e5f-8a9b-${String(n).padStart(12, "0")}`;
const HOUR = 3_600_000;
const photo = (n: number, ageHours: number) => ({
  name: `${P(n)}.jpg`,
  createdAt: NOW - ageHours * HOUR,
});
const deletedCount = (json: unknown) =>
  (json as { photos_deleted: number }).photos_deleted;

Deno.test("admin_retention photos: an orphan older than 24 h is deleted, a younger one kept", async () => {
  const { json, calls } = await call("admin_retention", {}, {
    adminToken: ADMIN,
    photos: [{ gym: "g1", files: [photo(1, 25), photo(2, 23), photo(3, 24)] }],
  }, adminHeaders());
  assertEquals(deletedCount(json), 1);
  assertEquals(calls.removedPhotos, [[`g1/${P(1)}.jpg`]]);
});

Deno.test("admin_retention photos: a photo a live customer points to is kept", async () => {
  const { json, calls } = await call("admin_retention", {}, {
    adminToken: ADMIN,
    photos: [{ gym: "g1", files: [photo(1, 100), photo(2, 100)] }],
    livePhotos: { g1: [P(1)] },
  }, adminHeaders());
  assertEquals(deletedCount(json), 1);
  assertEquals(calls.removedPhotos, [[`g1/${P(2)}.jpg`]]);
});

Deno.test("admin_retention photos: the photo of an anonymized customer is deleted", async () => {
  // livePhotoIds leaves out anonymized customers, so their photo is not live.
  const { calls } = await call("admin_retention", {}, {
    adminToken: ADMIN,
    photos: [{ gym: "g1", files: [photo(5, 48)] }],
    livePhotos: { g1: [] },
  }, adminHeaders());
  assertEquals(calls.removedPhotos, [[`g1/${P(5)}.jpg`]]);
});

Deno.test("admin_retention photos: another gym's ids never count", async () => {
  const { calls } = await call("admin_retention", {}, {
    adminToken: ADMIN,
    photos: [{ gym: "g1", files: [photo(1, 100)] }],
    livePhotos: { g2: [P(1)] },
  }, adminHeaders());
  assertEquals(calls.livePhotoGyms, ["g1"]);
  assertEquals(calls.removedPhotos, [[`g1/${P(1)}.jpg`]]);
});

Deno.test("admin_retention photos: odd names are ignored, paths stay in the gym folder", async () => {
  const old = NOW - 100 * HOUR;
  const { json, calls } = await call("admin_retention", {}, {
    adminToken: ADMIN,
    photos: [{
      gym: "g1",
      files: [
        { name: "notes.txt", createdAt: old },
        { name: `../g2/${P(1)}.jpg`, createdAt: old },
        { name: `${P(1).toUpperCase()}.jpg`, createdAt: old },
        { name: `${P(1)}.png`, createdAt: old },
      ],
    }],
  }, adminHeaders());
  assertEquals(deletedCount(json), 0);
  assertEquals(calls.removedPhotos, []);
});

Deno.test("admin_retention photos: deleted in chunks of 100, counts only in the answer", async () => {
  const files = Array.from({ length: 150 }, (_, i) => photo(i + 1, 48));
  const { json, calls } = await call("admin_retention", {}, {
    adminToken: ADMIN,
    photos: [{ gym: "gym-secret", files }],
  }, adminHeaders());
  assertEquals(deletedCount(json), 150);
  assertEquals(calls.removedPhotos.map((c) => c.length), [100, 50]);
  assertEquals(JSON.stringify(json).includes("gym-secret"), false);
});

// ---- update ----------------------------------------------------------------

const SIG = "s".repeat(120);
const rel = (
  version: string,
  over: Partial<UpdateFeed["releases"][number]> = {},
): UpdateFeed["releases"][number] => ({
  version,
  url:
    `https://github.com/3shmawi/gym_tracker/releases/download/desk-v${version}/azm-desk_${version}_x64-setup.exe`,
  signature: SIG,
  published_at: "2026-12-10T10:00:00Z",
  blocked: false,
  rollback_to: null,
  ...over,
});
const ask = (current: string, feed: UpdateFeed, opts: Opts = {}) =>
  call("update", { current, target: "windows", arch: "x86_64" }, {
    feed,
    ...opts,
  });

Deno.test("update: needs the desk key, like every other route", async () => {
  const body = { current: "1.0.0", target: "windows", arch: "x86_64" };
  for (
    const headers of [{} as Record<string, string>, { "x-desk-key": "short" }]
  ) {
    const { res, json, calls } = await call("update", body, {}, headers);
    assertEquals(res.status, 401);
    assertEquals(json.error, "desk_key_invalid");
    assertEquals(calls.record.length, 0);
  }
  const unknown = await call("update", body, { auth: null });
  assertEquals(unknown.res.status, 401);
  const revoked = await call("update", body, {
    auth: { ...ACTIVE, status: "revoked" },
  });
  assertEquals(revoked.res.status, 401);
  assertEquals(revoked.json.error, "desk_revoked");
  assertEquals(revoked.calls.feed, 0);
});

Deno.test("update: a retired desk gets the usual not_active", async () => {
  const { res, json } = await ask("1.0.0", { paused: false, releases: [] }, {
    auth: {
      ...ACTIVE,
      status: "retired",
      retired_at: new Date(NOW - 86_400_000).toISOString(),
    },
  });
  assertEquals(res.status, 403);
  assertEquals(json.error, "not_active");
});

Deno.test("update: bad bodies are 400 and record nothing", async () => {
  const feed = { paused: false, releases: [rel("2.0.0")] };
  for (
    const body of [
      {},
      [],
      "x",
      { current: "1.0", target: "windows", arch: "x86_64" },
      { current: "1.0.0-beta", target: "windows", arch: "x86_64" },
      { current: "v1.0.0", target: "windows", arch: "x86_64" },
      { current: "1.0.0", target: "linux", arch: "x86_64" },
      { current: "1.0.0", target: "windows", arch: "arm64" },
      { current: "1.0.0", target: "windows" },
      { current: 1, target: "windows", arch: "x86_64" },
      { current: "1.0.0".padEnd(40, "0"), target: "windows", arch: "x86_64" },
      { current: "1.0.0; drop table x", target: "windows", arch: "x86_64" },
    ]
  ) {
    const { res, json, calls } = await call("update", body, { feed });
    assertEquals(res.status, 400, JSON.stringify(body));
    assertEquals(json, { ok: false, error: "bad_request" });
    assertEquals(calls.record.length, 0);
    assertEquals(calls.feed, 0);
  }
  const broken = await call("update", "{not json");
  assertEquals(broken.res.status, 400);
});

Deno.test("update: records the version, answers the newest release", async () => {
  const { res, json, calls } = await ask("1.0.0", {
    paused: false,
    releases: [rel("1.0.0"), rel("1.2.0"), rel("1.10.0"), rel("1.9.9")],
  });
  assertEquals(res.status, 200);
  assertEquals(json.ok, true);
  assertEquals(json.update, {
    version: "1.10.0",
    url:
      "https://github.com/3shmawi/gym_tracker/releases/download/desk-v1.10.0/azm-desk_1.10.0_x64-setup.exe",
    signature: SIG,
    pub_date: "2026-12-10T10:00:00Z",
    rollback: false,
  });
  assertEquals(calls.record, [{ deskId: DESK, version: "1.0.0" }]);
});

Deno.test("update: nothing newer is null", async () => {
  for (const current of ["1.2.0", "1.3.0"]) {
    const { res, json } = await ask(current, {
      paused: false,
      releases: [rel("1.0.0"), rel("1.2.0")],
    });
    assertEquals(res.status, 200);
    assertEquals(json, { ok: true, update: null, paused: false });
  }
  const empty = await ask("1.0.0", { paused: false, releases: [] });
  assertEquals(empty.json, { ok: true, update: null, paused: false });
});

Deno.test("update: paused answers null but still records the check", async () => {
  const { res, json, calls } = await ask("1.0.0", {
    paused: true,
    releases: [rel("9.0.0")],
  });
  assertEquals(res.status, 200);
  assertEquals(json, { ok: true, update: null, paused: true });
  assertEquals(calls.record.length, 1);
});

Deno.test("update: a blocked release is never offered", async () => {
  const { json } = await ask("1.0.0", {
    paused: false,
    releases: [rel("1.0.0"), rel("1.1.0"), rel("1.2.0", { blocked: true })],
  });
  assertEquals(json.update.version, "1.1.0");
  const all = await ask("1.0.0", {
    paused: false,
    releases: [rel("1.0.0"), rel("1.1.0", { blocked: true })],
  });
  assertEquals(all.json, { ok: true, update: null, paused: false });
});

Deno.test("update: a desk on a blocked release gets its rollback_to", async () => {
  const feed = {
    paused: false,
    releases: [
      rel("1.0.0"),
      rel("1.1.0", { blocked: true, rollback_to: "1.0.0" }),
    ],
  };
  const { json } = await ask("1.1.0", feed);
  assertEquals(json.update.version, "1.0.0");
  assertEquals(json.update.rollback, true);
  assertEquals(json.update.signature, SIG);
  // a desk on another release is not sent back
  const other = await ask("1.0.0", feed);
  assertEquals(other.json, { ok: true, update: null, paused: false });
});

Deno.test("update: a blocked rollback_to is ignored, a newer fix is offered", async () => {
  const feed = {
    paused: false,
    releases: [
      rel("1.0.0", { blocked: true }),
      rel("1.1.0", { blocked: true, rollback_to: "1.0.0" }),
      rel("1.2.0"),
    ],
  };
  const { json } = await ask("1.1.0", feed);
  assertEquals(json.update.version, "1.2.0");
  assertEquals(json.update.rollback, false);
  const stuck = await ask("1.1.0", {
    paused: false,
    releases: feed.releases.slice(0, 2),
  });
  assertEquals(stuck.json, { ok: true, update: null, paused: false });
});

Deno.test("update: a blocked release without rollback_to stays until a fix", async () => {
  const { json } = await ask("1.1.0", {
    paused: false,
    releases: [rel("1.0.0"), rel("1.1.0", { blocked: true })],
  });
  assertEquals(json.update, null);
});

Deno.test("update: pause wins over a rollback", async () => {
  const { json } = await ask("1.1.0", {
    paused: true,
    releases: [
      rel("1.0.0"),
      rel("1.1.0", { blocked: true, rollback_to: "1.0.0" }),
    ],
  });
  assertEquals(json.update, null);
});

Deno.test("update: an expired Cloud still gets updates", async () => {
  const { res, json, calls } = await ask(
    "1.0.0",
    { paused: false, releases: [rel("1.1.0")] },
    { cloudUntil: "2020-01-01T00:00:00Z" },
  );
  assertEquals(res.status, 200);
  assertEquals(json.update.version, "1.1.0");
  assertEquals(calls.status.length, 0);
});

Deno.test("update: no CORS headers on success, none for a webview origin", async () => {
  const { deps } = setup({ feed: { paused: false, releases: [rel("1.1.0")] } });
  const res = await handleDesk(
    request("update", { current: "1.0.0", target: "windows", arch: "x86_64" }, {
      ...withKey(),
    }),
    deps,
  );
  assertEquals(res.status, 200);
  assertEquals(res.headers.get("access-control-allow-origin"), null);
  await res.body?.cancel();
});

Deno.test("update: only POST", async () => {
  const { deps } = setup();
  const res = await handleDesk(request("update", null, withKey(), "GET"), deps);
  assertEquals(res.status, 405);
  await res.body?.cancel();
});

Deno.test("update: a database failure is a plain 500 without details", async () => {
  const { res, json } = await ask("1.0.0", { paused: false, releases: [] }, {
    throwIn: "updateFeed",
  });
  assertEquals(res.status, 500);
  assertEquals(json, { ok: false, error: "error" });
  assert(!JSON.stringify(json).includes(KEY));
});

// ---- Web Push (W7) ----------------------------------------------------------------------------

Deno.test("push: after a successful batch the alerts are sent, and the answer is the same", async () => {
  const tx = await chainedTx(1, GENESIS);
  const plain = await call("push", pushBody([tx]));
  const { res, json, calls } = await call("push", pushBody([tx]), {
    drain: () => Promise.resolve({ sent: 1 }),
  });
  assertEquals(calls.drained, 1);
  assertEquals(res.status, 200);
  assertEquals(json, plain.json);
});

Deno.test("push: a drain that throws never changes the desk's answer", async () => {
  const tx = await chainedTx(1, GENESIS);
  const plain = await call("push", pushBody([tx]));
  const { res, json } = await call("push", pushBody([tx]), {
    drain: () => Promise.reject(new Error("secret detail: " + KEY)),
  });
  assertEquals(res.status, 200);
  assertEquals(json, plain.json);
  assert(!JSON.stringify(json).includes(KEY));
});

Deno.test("push: with waitUntil the drain outlives the response and is not awaited", async () => {
  const tx = await chainedTx(1, GENESIS);
  let release: () => void = () => {};
  const gate = new Promise<void>((resolve) => release = resolve);
  const { res, calls } = await call("push", pushBody([tx]), {
    waitUntil: true,
    drain: () => gate,
  });
  assertEquals(res.status, 200);
  assertEquals(calls.waited.length, 1);
  release();
  await calls.waited[0];
});

Deno.test("push: nothing is drained when the batch is refused or the body is bad", async () => {
  const { res, calls } = await call("push", { nope: 1 }, {
    drain: () => Promise.resolve({}),
  });
  assertEquals(res.status, 400);
  assertEquals(calls.drained, 0);
  const failed = await call("push", pushBody([await chainedTx(1, GENESIS)]), {
    drain: () => Promise.resolve({}),
    throwIn: "apply",
  });
  assertEquals(failed.res.status, 500);
  assertEquals(failed.calls.drained, 0);
});

Deno.test("admin_push: needs the token; no CORS; an Origin is refused", async () => {
  const opts = {
    adminToken: ADMIN,
    drain: () => Promise.resolve({ sent: 2, gone: 0, failed: 0, skipped: 0 }),
  };
  for (const adminToken of [undefined, "short"]) {
    const r = await call(
      "admin_push",
      {},
      { ...opts, adminToken },
      adminHeaders(),
    );
    assertEquals(r.res.status, 404);
    assertEquals(r.calls.drained, 0);
  }
  for (
    const headers of [
      {} as Record<string, string>,
      adminHeaders("b".repeat(40)),
      { "x-desk-key": KEY },
    ]
  ) {
    const r = await call("admin_push", {}, opts, headers);
    assertEquals(r.res.status, 401);
    assertEquals(r.json, { ok: false, error: "unauthorized" });
    assertEquals(r.calls.drained, 0);
  }
  const origin = await call("admin_push", {}, opts, {
    ...adminHeaders(),
    origin: ORIGIN,
  });
  assertEquals(origin.res.status, 403);
  assertEquals(origin.calls.drained, 0);

  const ok = await call("admin_push", {}, opts, adminHeaders());
  assertEquals(ok.res.status, 200);
  assertEquals(ok.json, { ok: true, sent: 2, gone: 0, failed: 0, skipped: 0 });
  assertEquals(ok.res.headers.get("access-control-allow-origin"), null);
  assertEquals(ok.calls.drained, 1);
});

Deno.test("admin_push: a body other than {} or a GET is refused; a throwing drain is a plain 500", async () => {
  const opts = { adminToken: ADMIN, drain: () => Promise.resolve({}) };
  assertEquals(
    (await call("admin_push", { x: 1 }, opts, adminHeaders())).res.status,
    400,
  );
  const { deps } = setup(opts);
  assertEquals(
    (await handleDesk(request("admin_push", {}, adminHeaders(), "GET"), deps))
      .status,
    405,
  );
  const bad = await call("admin_push", {}, {
    adminToken: ADMIN,
    drain: () => Promise.reject(new Error("secret " + KEY)),
  }, adminHeaders());
  assertEquals(bad.res.status, 500);
  assertEquals(bad.json, { ok: false, error: "error" });
});

Deno.test("admin_push: without Web Push wired in it says so", async () => {
  const r = await call("admin_push", {}, { adminToken: ADMIN }, adminHeaders());
  assertEquals(r.json, { ok: true, skipped: "not_configured" });
});

Deno.test("admin_push: also sends the gym news that is waiting (counts only)", async () => {
  const r = await call("admin_push", {}, {
    adminToken: ADMIN,
    drain: () => Promise.resolve({ sent: 2, gone: 0, failed: 0, skipped: 0 }),
    announce: () =>
      Promise.resolve({ announcements: 1, sent: 7, dead: 1, failed: 0 }),
  }, adminHeaders());
  assertEquals(r.res.status, 200);
  assertEquals(r.json, {
    ok: true,
    sent: 2,
    gone: 0,
    failed: 0,
    skipped: 0,
    announcements: { announcements: 1, sent: 7, dead: 1, failed: 0 },
  });
  assertEquals(r.calls.drained, 1);
  assertEquals(r.calls.announced, 1);
});

Deno.test("admin_push: gym news alone works, and a failing news drain never stops the alerts", async () => {
  const only = await call("admin_push", {}, {
    adminToken: ADMIN,
    announce: () => Promise.resolve({ skipped: "not_configured" }),
  }, adminHeaders());
  assertEquals(only.json, {
    ok: true,
    skipped: "not_configured",
    announcements: { skipped: "not_configured" },
  });
  const failing = await call("admin_push", {}, {
    adminToken: ADMIN,
    drain: () => Promise.resolve({ sent: 1, gone: 0, failed: 0, skipped: 0 }),
    announce: () => Promise.reject(new Error("secret " + KEY)),
  }, adminHeaders());
  assertEquals(failing.res.status, 200);
  assertEquals(failing.json, {
    ok: true,
    sent: 1,
    gone: 0,
    failed: 0,
    skipped: 0,
  });
  assert(!JSON.stringify(failing.json).includes(KEY));
});

Deno.test("push: the gym news is not drained after a desk batch", async () => {
  const tx = await chainedTx(1, GENESIS);
  const { calls } = await call("push", pushBody([tx]), {
    drain: () => Promise.resolve({ sent: 1 }),
    announce: () => Promise.resolve({}),
  });
  assertEquals(calls.drained, 1);
  assertEquals(calls.announced, 0);
});

// ---- admin_reports -------------------------------------------------------------------------

const REPORTS = {
  open: 3,
  new: 2,
  oldest_open_at: "2026-12-19T10:00:00Z",
  reasons: { spam: 1, abuse: 1, sexual: 0, danger: 0, other: 1 },
};

Deno.test("admin_reports: the route does not exist without a long enough token", async () => {
  for (const adminToken of [undefined, "", "short", "a".repeat(31)]) {
    const { res, json, calls } = await call(
      "admin_reports",
      {},
      { adminToken, reports: () => Promise.resolve(REPORTS) },
      adminHeaders("a".repeat(31)),
    );
    assertEquals(res.status, 404);
    assertEquals(json, { ok: false, error: "not_found" });
    assertEquals(calls.reports, 0);
  }
});

Deno.test("admin_reports: a wrong or missing token is 401 with the same body as admin_retention", async () => {
  const opts = { adminToken: ADMIN, reports: () => Promise.resolve(REPORTS) };
  const wrong = await call(
    "admin_reports",
    {},
    opts,
    adminHeaders("b".repeat(40)),
  );
  const missing = await call("admin_reports", {}, opts, {});
  const retention = await call(
    "admin_retention",
    {},
    { adminToken: ADMIN },
    {},
  );
  assertEquals(wrong.res.status, 401);
  assertEquals(missing.res.status, 401);
  assertEquals(wrong.json, retention.json);
  assertEquals(missing.json, retention.json);
  assertEquals(wrong.calls.reports, 0);
  assertEquals(missing.calls.reports, 0);
});

Deno.test("admin_reports: a good call passes the numbers through", async () => {
  const { res, json, calls } = await call(
    "admin_reports",
    {},
    { adminToken: ADMIN, reports: () => Promise.resolve(REPORTS) },
    adminHeaders(),
  );
  assertEquals(res.status, 200);
  assertEquals(json, { ok: true, ...REPORTS });
  assertEquals(calls.reports, 1);
});

Deno.test("admin_reports: not configured is skipped; a body other than {} is 400", async () => {
  const skipped = await call(
    "admin_reports",
    {},
    { adminToken: ADMIN },
    adminHeaders(),
  );
  assertEquals(skipped.res.status, 200);
  assertEquals(skipped.json, { ok: true, skipped: "not_configured" });
  const bad = await call(
    "admin_reports",
    { x: 1 },
    { adminToken: ADMIN, reports: () => Promise.resolve(REPORTS) },
    adminHeaders(),
  );
  assertEquals(bad.res.status, 400);
});

Deno.test("admin_reports: a failure is a plain 500 without details", async () => {
  const { res, json } = await call(
    "admin_reports",
    {},
    {
      adminToken: ADMIN,
      reports: () => Promise.reject(new Error("secret detail")),
    },
    adminHeaders(),
  );
  assertEquals(res.status, 500);
  assertEquals(JSON.stringify(json).includes("secret"), false);
});

// ---- admin_body_photo_sweep ----------------------------------------------------------------

Deno.test("admin_body_photo_sweep: the route does not exist without a long enough token", async () => {
  for (const adminToken of [undefined, "", "short", "a".repeat(31)]) {
    const { res, json, calls } = await call(
      "admin_body_photo_sweep",
      {},
      { adminToken },
      adminHeaders("a".repeat(31)),
    );
    assertEquals(res.status, 404);
    assertEquals(json, { ok: false, error: "not_found" });
    assertEquals(calls.removedBody, []);
  }
});

Deno.test("admin_body_photo_sweep: a wrong or missing token is 401, an Origin is 403", async () => {
  const opts = { adminToken: ADMIN, bodyFolders: [U(1)] };
  const wrong = await call("admin_body_photo_sweep", {}, opts, {
    "x-desk-admin": "b".repeat(40),
  });
  const missing = await call("admin_body_photo_sweep", {}, opts, {});
  assertEquals(wrong.res.status, 401);
  assertEquals(missing.res.status, 401);
  assertEquals(wrong.json, missing.json);
  const browser = await call("admin_body_photo_sweep", {}, opts, {
    ...adminHeaders(),
    origin: ORIGIN,
  });
  assertEquals(browser.res.status, 403);
  assertEquals(browser.calls.removedBody, []);
});

Deno.test("admin_body_photo_sweep: removes orphans and leftovers and answers counts only", async () => {
  const { res, json, calls } = await call(
    "admin_body_photo_sweep",
    {},
    {
      adminToken: ADMIN,
      bodyFolders: [U(1), U(2)],
      bodyFiles: {
        [U(1)]: [`${U(11)}.jpg`, `${U(12)}.jpg`],
        [U(2)]: [`${U(21)}.jpg`],
      },
      bodyPeople: [U(1)],
      liveBodyPhotos: { [U(1)]: [U(11)] },
    },
    adminHeaders(),
  );
  assertEquals(res.status, 200);
  assertEquals(json, {
    ok: true,
    folders_checked: 2,
    orphans: 1,
    files_removed: 1,
    leftovers_removed: 1,
  });
  assertEquals(calls.removedBody, [
    [`${U(2)}/${U(21)}.jpg`],
    [`${U(1)}/${U(12)}.jpg`],
  ]);
  assertEquals(calls.removed, []);
  assertEquals(calls.removedPhotos, []);
});

Deno.test("admin_body_photo_sweep: needs a JSON body of {} and POST", async () => {
  const opts = { adminToken: ADMIN };
  assertEquals(
    (await call("admin_body_photo_sweep", { x: 1 }, opts, adminHeaders())).res
      .status,
    400,
  );
  const { deps } = setup(opts);
  const get = await handleDesk(
    request("admin_body_photo_sweep", {}, adminHeaders(), "GET"),
    deps,
  );
  assertEquals(get.status, 405);
});

Deno.test("admin_body_photo_sweep: a storage failure is a plain 500 without details", async () => {
  const { deps } = setup({ adminToken: ADMIN });
  deps.bodySweep.listTop = () => Promise.reject(new Error("secret " + ADMIN));
  const res = await handleDesk(
    request("admin_body_photo_sweep", {}, adminHeaders()),
    deps,
  );
  assertEquals(res.status, 500);
  assertEquals(await res.json(), { ok: false, error: "error" });
});

// ---- admin_gym_picture_sweep ----------------------------------------------------------------

Deno.test("admin_gym_picture_sweep: the route does not exist without a long enough token", async () => {
  for (const adminToken of [undefined, "", "short", "a".repeat(31)]) {
    const { res, json, calls } = await call(
      "admin_gym_picture_sweep",
      {},
      { adminToken },
      adminHeaders("a".repeat(31)),
    );
    assertEquals(res.status, 404);
    assertEquals(json, { ok: false, error: "not_found" });
    assertEquals(calls.gymDestroyed, []);
  }
});

Deno.test("admin_gym_picture_sweep: a wrong or missing token is 401, an Origin is 403", async () => {
  const opts = {
    adminToken: ADMIN,
    gymCloud: [{ publicId: GP(1), createdAt: 0 }],
  };
  const wrong = await call("admin_gym_picture_sweep", {}, opts, {
    "x-desk-admin": "b".repeat(40),
  });
  const missing = await call("admin_gym_picture_sweep", {}, opts, {});
  assertEquals(wrong.res.status, 401);
  assertEquals(missing.res.status, 401);
  const browser = await call("admin_gym_picture_sweep", {}, opts, {
    ...adminHeaders(),
    origin: ORIGIN,
  });
  assertEquals(browser.res.status, 403);
  assertEquals(browser.calls.gymDestroyed, []);
});

Deno.test("admin_gym_picture_sweep: destroys old files with no row and answers counts only", async () => {
  const old = NOW_FOR_GYM - 3 * 24 * 60 * 60 * 1000;
  const { res, json, calls } = await call(
    "admin_gym_picture_sweep",
    {},
    {
      adminToken: ADMIN,
      gymLive: [GP(1)],
      gymCloud: [
        { publicId: GP(1), createdAt: old }, // has a row
        { publicId: GP(2), createdAt: old }, // orphan
        { publicId: GP(3), createdAt: NOW_FOR_GYM - 1000 }, // too new
      ],
    },
    adminHeaders(),
  );
  assertEquals(res.status, 200);
  assertEquals(json, {
    ok: true,
    live: 1,
    listed: 3,
    orphans: 1,
    destroyed: 1,
    failed: 0,
  });
  assertEquals(calls.gymDestroyed, [GP(2)]);
  assertEquals(calls.removedBody, []);
  assertEquals(calls.removed, []);
});

Deno.test("admin_gym_picture_sweep: without the Cloudinary secrets it answers skipped, not an error", async () => {
  const { res, json, calls } = await call(
    "admin_gym_picture_sweep",
    {},
    { adminToken: ADMIN, gymLive: [GP(1), GP(2)], gymCloud: null },
    adminHeaders(),
  );
  assertEquals(res.status, 200);
  assertEquals(json, { ok: true, live: 2, skipped: "cloudinary_off" });
  assertEquals(calls.gymDestroyed, []);
});

Deno.test("admin_gym_picture_sweep: needs a JSON body of {} and POST", async () => {
  const opts = { adminToken: ADMIN };
  assertEquals(
    (await call("admin_gym_picture_sweep", { x: 1 }, opts, adminHeaders())).res
      .status,
    400,
  );
  const { deps } = setup(opts);
  const get = await handleDesk(
    request("admin_gym_picture_sweep", {}, adminHeaders(), "GET"),
    deps,
  );
  assertEquals(get.status, 405);
});

Deno.test("admin_gym_picture_sweep: a failure is a plain 500 without details", async () => {
  const { deps } = setup({ adminToken: ADMIN });
  deps.gymPictureSweep!.livePublicIds = () =>
    Promise.reject(new Error("secret " + ADMIN));
  const res = await handleDesk(
    request("admin_gym_picture_sweep", {}, adminHeaders()),
    deps,
  );
  assertEquals(res.status, 500);
  assertEquals(await res.json(), { ok: false, error: "error" });
});
