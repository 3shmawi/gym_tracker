// Tests of ../_shared/cloudinary.ts (the destroy guard above all) and of the
// upload call built here.
import { assert, assertEquals, assertRejects } from "@std/assert";
import {
  assertShelfId,
  cloudinaryConfig,
  destroyShelfPicture,
  listShelfPictures,
  SHELF_ID,
} from "../_shared/cloudinary.ts";
import { uploadShelfPicture } from "./cloudinary.ts";

const CFG = { cloudName: "democloud", apiKey: "12345", apiSecret: "s3cr3t" };
const ID = "f3000000-0000-4000-8000-000000000001";

function fakeFetch(
  respond: (url: string, init: RequestInit) => Response,
) {
  const calls: { url: string; init: RequestInit }[] = [];
  const fn = ((input: string | URL | Request, init?: RequestInit) => {
    const url = String(input);
    calls.push({ url, init: init ?? {} });
    return Promise.resolve(respond(url, init ?? {}));
  }) as typeof fetch;
  return { fn, calls };
}

Deno.test("SHELF_ID: exactly gym-pictures/<lower-case uuid>", () => {
  assert(SHELF_ID.test(`gym-pictures/${ID}`));
  for (
    const bad of [
      `gym-pictures/${ID.toUpperCase()}`,
      `gym-pictures/${ID}/`,
      `gym-pictures/${ID}.png`,
      `gym-pictures/${ID}\n`,
      ` gym-pictures/${ID}`,
      `gym-pictures/12345678-1234-1234-1234-12345678901`,
      `gym-pictures/gym-id/${ID}`,
      `exercises/ek-0001-tension`,
      `exercises/${ID}`,
      "gym-pictures/",
      "gym-pictures",
      "",
      `../gym-pictures/${ID}`,
    ]
  ) assertEquals(SHELF_ID.test(bad), false, bad);
});

Deno.test("destroy guard: the library and anything else is refused before any request", async () => {
  const { fn, calls } = fakeFetch(() => Response.json({ result: "ok" }));
  for (
    const bad of [
      "exercises/ek-0001-tension",
      "exercises/ek-0001-tension.png",
      "gym-pictures/",
      "gym-pictures/*",
      `gym-pictures/${ID}/../../exercises/x`,
      "",
      "sample",
    ]
  ) {
    await assertRejects(() => destroyShelfPicture(CFG, bad, fn), Error);
  }
  assertEquals(calls.length, 0);
  assertEquals(
    (() => {
      try {
        assertShelfId("exercises/x");
        return "no throw";
      } catch {
        return "throws";
      }
    })(),
    "throws",
  );
});

Deno.test("destroy: Basic Auth, invalidate=true, only the shelf id; 'not found' counts as done", async () => {
  const { fn, calls } = fakeFetch(() => Response.json({ result: "ok" }));
  await destroyShelfPicture(CFG, `gym-pictures/${ID}`, fn);
  assertEquals(
    calls[0].url,
    "https://api.cloudinary.com/v1_1/democloud/image/destroy",
  );
  assertEquals(calls[0].init.method, "POST");
  assertEquals(
    (calls[0].init.headers as Record<string, string>).authorization,
    "Basic " + btoa("12345:s3cr3t"),
  );
  const body = calls[0].init.body as URLSearchParams;
  assertEquals(body.get("public_id"), `gym-pictures/${ID}`);
  assertEquals(body.get("invalidate"), "true");

  const gone = fakeFetch(() => Response.json({ result: "not found" }));
  await destroyShelfPicture(CFG, `gym-pictures/${ID}`, gone.fn);
});

Deno.test("destroy: an error status or an odd answer throws", async () => {
  for (
    const res of [
      () => new Response("no", { status: 500 }),
      () => Response.json({ result: "error" }),
      () => new Response("not json"),
    ]
  ) {
    await assertRejects(() =>
      destroyShelfPicture(CFG, `gym-pictures/${ID}`, fakeFetch(res).fn)
    );
  }
});

Deno.test("upload: fixed fields only, Basic Auth, the stripped bytes", async () => {
  const gym = "d0000000-0000-4000-8000-00000000000a";
  const { fn, calls } = fakeFetch(() =>
    Response.json({ public_id: `gym-pictures/${ID}`, secret_field: 1 })
  );
  await uploadShelfPicture(
    CFG,
    { id: ID, gymId: gym, bytes: new Uint8Array([1, 2, 3]), type: "jpeg" },
    fn,
  );
  assertEquals(
    calls[0].url,
    "https://api.cloudinary.com/v1_1/democloud/image/upload",
  );
  assertEquals(
    (calls[0].init.headers as Record<string, string>).authorization,
    "Basic " + btoa("12345:s3cr3t"),
  );
  const form = calls[0].init.body as FormData;
  assertEquals(
    [...form.keys()].sort(),
    [
      "allowed_formats",
      "asset_folder",
      "file",
      "overwrite",
      "public_id",
      "transformation",
    ],
  );
  assertEquals(form.get("public_id"), `gym-pictures/${ID}`);
  assertEquals(form.get("asset_folder"), `gym-pictures/${gym}`);
  assertEquals(form.get("allowed_formats"), "jpg,webp");
  assertEquals(form.get("transformation"), "c_limit,w_1600,h_1600,q_auto:good");
  assertEquals(form.get("overwrite"), "false");
  const file = form.get("file") as File;
  assertEquals(file.type, "image/jpeg");
  assertEquals([...new Uint8Array(await file.arrayBuffer())], [1, 2, 3]);
});

Deno.test("upload: an error status, or a different public id back, throws", async () => {
  const args = {
    id: ID,
    gymId: "d0000000-0000-4000-8000-00000000000a",
    bytes: new Uint8Array([1]),
    type: "webp" as const,
  };
  await assertRejects(() =>
    uploadShelfPicture(
      CFG,
      args,
      fakeFetch(() => new Response("x", { status: 400 })).fn,
    )
  );
  await assertRejects(() =>
    uploadShelfPicture(
      CFG,
      args,
      fakeFetch(() => Response.json({ public_id: "other" })).fn,
    )
  );
});

Deno.test("config: all three secrets or nothing", () => {
  const env: Record<string, string> = {
    CLOUDINARY_CLOUD_NAME: "democloud",
    CLOUDINARY_UPLOAD_API_KEY: "123",
    CLOUDINARY_UPLOAD_API_SECRET: "abc",
  };
  assertEquals(cloudinaryConfig((k) => env[k]), {
    cloudName: "democloud",
    apiKey: "123",
    apiSecret: "abc",
  });
  for (const missing of Object.keys(env)) {
    const partial = { ...env };
    delete partial[missing];
    assertEquals(cloudinaryConfig((k) => partial[k]), null);
    assertEquals(
      cloudinaryConfig((k) => ({ ...env, [missing]: "  " })[k]),
      null,
    );
  }
  assertEquals(
    cloudinaryConfig((k) => ({ ...env, CLOUDINARY_CLOUD_NAME: "a/b?x" })[k]),
    null,
  );
});

Deno.test("list: one page of shelf pictures, other ids ignored, cursor passed on", async () => {
  const { fn, calls } = fakeFetch(() =>
    Response.json({
      resources: [
        { public_id: `gym-pictures/${ID}`, created_at: "2026-12-01T10:00:00Z" },
        {
          public_id: "gym-pictures/not-a-uuid",
          created_at: "2026-12-01T10:00:00Z",
        },
        {
          public_id: "exercises/ek-0001-tension",
          created_at: "2026-12-01T10:00:00Z",
        },
      ],
      next_cursor: "abc",
    })
  );
  const page = await listShelfPictures(CFG, "prev", fn);
  assertEquals(page.items, [{
    publicId: `gym-pictures/${ID}`,
    createdAt: Date.parse("2026-12-01T10:00:00Z"),
  }]);
  assertEquals(page.nextCursor, "abc");
  const url = new URL(calls[0].url);
  assertEquals(url.pathname, "/v1_1/democloud/resources/image/upload");
  assertEquals(url.searchParams.get("prefix"), "gym-pictures/");
  assertEquals(url.searchParams.get("max_results"), "500");
  assertEquals(url.searchParams.get("next_cursor"), "prev");

  const last = await listShelfPictures(
    CFG,
    null,
    fakeFetch(() => Response.json({ resources: [] })).fn,
  );
  assertEquals(last, { items: [], nextCursor: null });
  await assertRejects(() =>
    listShelfPictures(
      CFG,
      null,
      fakeFetch(() => new Response("x", { status: 401 })).fn,
    )
  );
});
