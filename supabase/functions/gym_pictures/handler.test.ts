import { assert, assertEquals, assertNotEquals } from "@std/assert";
import {
  type Check,
  type Deps,
  handleGymPictures,
  MAX_FILE_BYTES,
} from "./handler.ts";
import {
  bytesOf,
  GPS_TEXT,
  HTML,
  indexOfText,
  makeJpeg,
  makeWebp,
  PNG,
  SVG,
} from "./fixtures.ts";

const GYM = "d0000000-0000-4000-8000-00000000000a";
const NEW_ID = "f3000000-0000-4000-8000-000000000001";
const URL_BASE = "https://x.supabase.co/functions/v1/gym_pictures";
const DASH = "https://azmm-dash.pages.dev";

type Calls = {
  canUpload: string[];
  added: Parameters<Deps["addPicture"]>[0][];
  deleted: string[];
  uploaded: { id: string; gymId: string; bytes: Uint8Array; type: string }[];
  destroyed: string[];
};

function setup(over: Partial<Deps> = {}) {
  const calls: Calls = {
    canUpload: [],
    added: [],
    deleted: [],
    uploaded: [],
    destroyed: [],
  };
  const deps: Deps = {
    configured: true,
    canUpload: (gymId) => {
      calls.canUpload.push(gymId);
      return Promise.resolve("ok" as Check);
    },
    addPicture: (args) => {
      calls.added.push(args);
      return Promise.resolve("ok" as Check);
    },
    deletePicture: (id) => {
      calls.deleted.push(id);
      return Promise.resolve({ ok: true, publicId: `gym-pictures/${id}` });
    },
    cloudinaryUpload: (args) => {
      calls.uploaded.push(args);
      return Promise.resolve();
    },
    cloudinaryDestroy: (publicId) => {
      calls.destroyed.push(publicId);
      return Promise.resolve();
    },
    newId: () => NEW_ID,
    ...over,
  };
  return { deps, calls };
}

function uploadRequest(
  file: Uint8Array | null,
  fields: Record<string, string> = { gym_id: GYM },
  headers: Record<string, string> = {},
): Request {
  const form = new FormData();
  for (const [k, v] of Object.entries(fields)) form.set(k, v);
  if (file !== null) {
    form.set(
      "file",
      new Blob([file as BlobPart], { type: "image/jpeg" }),
      "a.jpg",
    );
  }
  return new Request(`${URL_BASE}/upload`, {
    method: "POST",
    body: form,
    headers,
  });
}

function deleteRequest(body: unknown, raw = false): Request {
  return new Request(`${URL_BASE}/delete`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: raw ? String(body) : JSON.stringify(body),
  });
}

async function run(req: Request, over: Partial<Deps> = {}) {
  const { deps, calls } = setup(over);
  const res = await handleGymPictures(req, deps);
  const json = res.headers.get("content-type")?.includes("json")
    ? await res.json()
    : null;
  return { res, json, calls };
}

Deno.test("upload: a JPEG is stripped, stored, recorded and answered", async () => {
  const input = makeJpeg(800, 600);
  const { res, json, calls } = await run(uploadRequest(input));
  assertEquals(res.status, 200);
  assertEquals(json, {
    id: NEW_ID,
    public_id: `gym-pictures/${NEW_ID}`,
    width: 800,
    height: 600,
  });
  assertEquals(calls.canUpload, [GYM]);
  assertEquals(calls.uploaded.length, 1);
  assertEquals(calls.uploaded[0].id, NEW_ID);
  assertEquals(calls.uploaded[0].gymId, GYM);
  assertEquals(calls.uploaded[0].type, "jpeg");
  // what Cloudinary gets has no GPS
  assert(indexOfText(input, GPS_TEXT) > 0);
  assertEquals(indexOfText(calls.uploaded[0].bytes, GPS_TEXT), -1);
  assertEquals(calls.added, [{
    id: NEW_ID,
    gymId: GYM,
    width: 800,
    height: 600,
    bytes: calls.uploaded[0].bytes.length,
  }]);
  assertEquals(calls.destroyed, []);
});

Deno.test("upload: a WebP works, at the 1600 px limit", async () => {
  const { res, json, calls } = await run(uploadRequest(makeWebp(1600, 1600)));
  assertEquals(res.status, 200);
  assertEquals(json.width, 1600);
  assertEquals(calls.uploaded[0].type, "webp");
  assertEquals(indexOfText(calls.uploaded[0].bytes, "EXIF"), -1);
});

Deno.test("upload: 1601 px on either side is refused before anything is checked or stored", async () => {
  for (
    const file of [makeJpeg(1601, 100), makeJpeg(100, 1601), makeWebp(1601, 10)]
  ) {
    const { res, json, calls } = await run(uploadRequest(file));
    assertEquals(res.status, 415);
    assertEquals(json, { error: "unsupported_type" });
    assertEquals(calls.canUpload, []);
    assertEquals(calls.uploaded, []);
  }
});

Deno.test("upload: SVG, HTML, PNG, text and an empty-looking file are 415, whatever the name says", async () => {
  for (const file of [SVG, HTML, PNG, bytesOf([1, 2, 3, 4, 5])]) {
    const { res, json, calls } = await run(uploadRequest(file));
    assertEquals(res.status, 415);
    assertEquals(json, { error: "unsupported_type" });
    assertEquals(calls.uploaded, []);
    assertEquals(calls.added, []);
  }
});

Deno.test("upload: a damaged picture (cut short) is 415", async () => {
  const cut = makeJpeg(100, 100).subarray(0, 20);
  assertEquals((await run(uploadRequest(cut))).res.status, 415);
});

Deno.test("upload: exactly 2 MB passes the size check, one byte more is 413", async () => {
  // a JPEG padded with a trailing comment-free tail up to the limit
  const base = makeJpeg(100, 100, { metadata: false });
  const exact = new Uint8Array(MAX_FILE_BYTES);
  exact.set(base);
  const ok = await run(uploadRequest(exact));
  assertEquals(ok.res.status, 200);

  const over = new Uint8Array(MAX_FILE_BYTES + 1);
  over.set(base);
  const { res, json, calls } = await run(uploadRequest(over));
  assertEquals(res.status, 413);
  assertEquals(json, { error: "too_large" });
  assertEquals(calls.canUpload, []);
});

Deno.test("upload: a body far over the limit is refused unread", async () => {
  const req = uploadRequest(makeJpeg(10, 10), { gym_id: GYM }, {});
  const big = new Request(req.url, {
    method: "POST",
    headers: {
      "content-type": req.headers.get("content-type")!,
      "content-length": String(50 * 1024 * 1024),
    },
    body: new Uint8Array(10),
  });
  const { res, json } = await run(big);
  assertEquals(res.status, 413);
  assertEquals(json, { error: "too_large" });
});

Deno.test("upload: hostile or missing gym_id is 400 and nothing runs", async () => {
  const hostile = [
    "",
    "not-a-uuid",
    GYM.toUpperCase(),
    `${GYM}; drop table gyms`,
    `${GYM}/../x`,
    "' or 1=1 --",
    `${GYM}\n`,
    "x".repeat(5000),
  ];
  for (const gym of hostile) {
    const { res, json, calls } = await run(
      uploadRequest(makeJpeg(10, 10), { gym_id: gym }),
    );
    assertEquals(res.status, 400, JSON.stringify(gym));
    assertEquals(json, { error: "bad_request" });
    assertEquals(calls.canUpload, []);
  }
  const missing = await run(uploadRequest(makeJpeg(10, 10), {}));
  assertEquals(missing.res.status, 400);
});

Deno.test("upload: a missing file, two files, two gym ids or a text 'file' is 400", async () => {
  assertEquals((await run(uploadRequest(null))).res.status, 400);

  const two = new FormData();
  two.set("gym_id", GYM);
  two.append("file", new Blob([makeJpeg(10, 10) as BlobPart]), "a.jpg");
  two.append("file", new Blob([makeJpeg(10, 10) as BlobPart]), "b.jpg");
  assertEquals(
    (await run(
      new Request(`${URL_BASE}/upload`, { method: "POST", body: two }),
    ))
      .res.status,
    400,
  );

  const gyms = new FormData();
  gyms.append("gym_id", GYM);
  gyms.append("gym_id", GYM);
  gyms.set("file", new Blob([makeJpeg(10, 10) as BlobPart]), "a.jpg");
  assertEquals(
    (await run(
      new Request(`${URL_BASE}/upload`, { method: "POST", body: gyms }),
    ))
      .res.status,
    400,
  );

  const text = new FormData();
  text.set("gym_id", GYM);
  text.set("file", "just text");
  assertEquals(
    (await run(
      new Request(`${URL_BASE}/upload`, { method: "POST", body: text }),
    ))
      .res.status,
    400,
  );

  const empty = await run(uploadRequest(new Uint8Array(0)));
  assertEquals(empty.res.status, 400);
});

Deno.test("upload: not multipart is 400; a broken multipart body is 400", async () => {
  const json = await run(
    new Request(`${URL_BASE}/upload`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: "{}",
    }),
  );
  assertEquals(json.res.status, 400);
  const broken = await run(
    new Request(`${URL_BASE}/upload`, {
      method: "POST",
      headers: { "content-type": "multipart/form-data; boundary=abc" },
      body: '--abc\r\nContent-Disposition: form-data; name="gym_id"\r\n\r\n',
    }),
  );
  assertEquals(broken.res.status, 400);
});

Deno.test("upload: the database's answer maps to 403, 409 and 429, and nothing is stored", async () => {
  const cases: [Check, number, string][] = [
    ["forbidden", 403, "forbidden"],
    ["shelf_full", 409, "shelf_full"],
    ["too_many_uploads", 429, "too_many_uploads"],
  ];
  for (const [check, status, code] of cases) {
    const { res, json, calls } = await run(uploadRequest(makeJpeg(10, 10)), {
      canUpload: () => Promise.resolve(check),
    });
    assertEquals(res.status, status);
    assertEquals(json, { error: code });
    assertEquals(calls.uploaded, []);
    assertEquals(calls.added, []);
  }
});

Deno.test("upload: a failing permission check is a plain 500", async () => {
  const { res, json } = await run(uploadRequest(makeJpeg(10, 10)), {
    canUpload: () => Promise.reject(new Error("db down secret-token")),
  });
  assertEquals(res.status, 500);
  assertEquals(json, { error: "error" });
});

Deno.test("upload: missing Cloudinary secrets are 503 uploads_off", async () => {
  const { res, json, calls } = await run(uploadRequest(makeJpeg(10, 10)), {
    configured: false,
  });
  assertEquals(res.status, 503);
  assertEquals(json, { error: "uploads_off" });
  assertEquals(calls.canUpload, []);
});

Deno.test("upload: a Cloudinary failure is 502 and no row is written", async () => {
  const { res, json, calls } = await run(uploadRequest(makeJpeg(10, 10)), {
    cloudinaryUpload: () => Promise.reject(new Error("cloudinary 500")),
  });
  assertEquals(res.status, 502);
  assertEquals(json, { error: "upload_failed" });
  assertEquals(calls.added, []);
});

Deno.test("upload: a failed row write destroys the Cloudinary file first, then answers", async () => {
  const cases: [Check | "throw", number, string][] = [
    ["shelf_full", 409, "shelf_full"],
    ["too_many_uploads", 429, "too_many_uploads"],
    ["forbidden", 403, "forbidden"],
    ["throw", 502, "upload_failed"],
  ];
  for (const [outcome, status, code] of cases) {
    const { res, json, calls } = await run(uploadRequest(makeJpeg(10, 10)), {
      addPicture: () =>
        outcome === "throw"
          ? Promise.reject(new Error("db"))
          : Promise.resolve(outcome),
    });
    assertEquals(res.status, status);
    assertEquals(json, { error: code });
    assertEquals(calls.destroyed, [`gym-pictures/${NEW_ID}`]);
  }
});

Deno.test("upload: if the destroy after a failed row write fails too, the answer is unchanged", async () => {
  const { res, json } = await run(uploadRequest(makeJpeg(10, 10)), {
    addPicture: () => Promise.resolve("shelf_full"),
    cloudinaryDestroy: () => Promise.reject(new Error("gone")),
  });
  assertEquals(res.status, 409);
  assertEquals(json, { error: "shelf_full" });
});

Deno.test("methods: GET is 405 on both routes, unknown routes are 404", async () => {
  for (const route of ["upload", "delete"]) {
    const { res, json } = await run(
      new Request(`${URL_BASE}/${route}`, { method: "GET" }),
    );
    assertEquals(res.status, 405);
    assertEquals(json, { error: "method_not_allowed" });
    assertEquals(res.headers.get("allow"), "POST, OPTIONS");
  }
  const other = await run(new Request(`${URL_BASE}/other`, { method: "POST" }));
  assertEquals(other.res.status, 404);
  const root = await run(new Request(URL_BASE, { method: "POST" }));
  assertEquals(root.res.status, 404);
});

Deno.test("CORS: preflight for the dashboard, refusal for another origin, headers on answers", async () => {
  const ok = await run(
    new Request(`${URL_BASE}/upload`, {
      method: "OPTIONS",
      headers: { origin: DASH },
    }),
  );
  assertEquals(ok.res.status, 204);
  assertEquals(ok.res.headers.get("access-control-allow-origin"), DASH);
  assert(
    ok.res.headers.get("access-control-allow-headers")!.includes(
      "authorization",
    ),
  );

  const evil = await run(
    new Request(`${URL_BASE}/upload`, {
      method: "OPTIONS",
      headers: { origin: "https://evil.example" },
    }),
  );
  assertEquals(evil.res.status, 403);
  assertEquals(evil.res.headers.get("access-control-allow-origin"), null);

  const answer = await run(
    uploadRequest(makeJpeg(10, 10), { gym_id: GYM }, { origin: DASH }),
  );
  assertEquals(answer.res.status, 200);
  assertEquals(answer.res.headers.get("access-control-allow-origin"), DASH);
  const refused = await run(
    uploadRequest(SVG, { gym_id: GYM }, { origin: DASH }),
  );
  assertEquals(refused.res.headers.get("access-control-allow-origin"), DASH);
  const other = await run(
    uploadRequest(makeJpeg(10, 10), { gym_id: GYM }, {
      origin: "https://evil.example",
    }),
  );
  assertEquals(other.res.headers.get("access-control-allow-origin"), null);
});

Deno.test("delete: removes the row, then the Cloudinary file", async () => {
  const { res, json, calls } = await run(deleteRequest({ id: NEW_ID }));
  assertEquals(res.status, 200);
  assertEquals(json, { ok: true });
  assertEquals(calls.deleted, [NEW_ID]);
  assertEquals(calls.destroyed, [`gym-pictures/${NEW_ID}`]);
});

Deno.test("delete: forbidden and not found come from the database", async () => {
  const forbidden = await run(deleteRequest({ id: NEW_ID }), {
    deletePicture: () => Promise.resolve({ ok: false, reason: "forbidden" }),
  });
  assertEquals(forbidden.res.status, 403);
  assertEquals(forbidden.json, { error: "forbidden" });
  assertEquals(forbidden.calls.destroyed, []);
  const missing = await run(deleteRequest({ id: NEW_ID }), {
    deletePicture: () => Promise.resolve({ ok: false, reason: "not_found" }),
  });
  assertEquals(missing.res.status, 404);
  assertEquals(missing.json, { error: "not_found" });
});

Deno.test("delete: a failed destroy is left to the sweep; the answer is still 200", async () => {
  const { res, json } = await run(deleteRequest({ id: NEW_ID }), {
    cloudinaryDestroy: () => Promise.reject(new Error("cloudinary down")),
  });
  assertEquals(res.status, 200);
  assertEquals(json, { ok: true });
});

Deno.test("delete: with uploads off the row is still deleted and nothing is destroyed", async () => {
  const { res, calls } = await run(deleteRequest({ id: NEW_ID }), {
    configured: false,
  });
  assertEquals(res.status, 200);
  assertEquals(calls.deleted, [NEW_ID]);
  assertEquals(calls.destroyed, []);
});

Deno.test("delete: never destroys a public id that is not a shelf id", async () => {
  const { res, calls } = await run(deleteRequest({ id: NEW_ID }), {
    deletePicture: () =>
      Promise.resolve({ ok: true, publicId: "exercises/ek-0001-tension" }),
  });
  assertEquals(res.status, 200);
  assertEquals(calls.destroyed, []);
});

Deno.test("delete: a bad body is 400 and nothing runs", async () => {
  const bodies: unknown[] = [
    {},
    { id: "nope" },
    { id: NEW_ID.toUpperCase() },
    { id: NEW_ID, extra: 1 },
    { id: 5 },
    { id: ["a"] },
    [NEW_ID],
    null,
    "x",
  ];
  for (const body of bodies) {
    const { res, json, calls } = await run(deleteRequest(body));
    assertEquals(res.status, 400, JSON.stringify(body));
    assertEquals(json, { error: "bad_request" });
    assertEquals(calls.deleted, []);
  }
  assertEquals((await run(deleteRequest("{not json", true))).res.status, 400);
  const big = await run(deleteRequest({ id: NEW_ID, pad: "x".repeat(2000) }));
  assertEquals(big.res.status, 413);
  const wrongType = await run(
    new Request(`${URL_BASE}/delete`, {
      method: "POST",
      headers: { "content-type": "text/plain" },
      body: JSON.stringify({ id: NEW_ID }),
    }),
  );
  assertEquals(wrongType.res.status, 400);
});

Deno.test("logs: route, status and byte size only", async () => {
  const lines: string[] = [];
  const original = console.log;
  console.log = (...args: unknown[]) => lines.push(args.join(" "));
  try {
    await run(uploadRequest(makeJpeg(800, 600)));
    await run(deleteRequest({ id: NEW_ID }));
  } finally {
    console.log = original;
  }
  assertEquals(lines.length, 2);
  for (const line of lines) {
    const parsed = JSON.parse(line);
    assertEquals(Object.keys(parsed).sort(), [
      "bytes",
      "event",
      "route",
      "status",
    ]);
    assert(!line.includes(GYM));
    assert(!line.includes(NEW_ID));
  }
  assertNotEquals(JSON.parse(lines[0]).bytes, 0);
});
