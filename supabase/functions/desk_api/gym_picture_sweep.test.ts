import { assertEquals, assertRejects } from "@std/assert";
import {
  type CloudinaryShelf,
  type GymPictureSweepStore,
  SWEEP_GRACE_MS,
  SWEEP_MAX_DESTROY,
  SWEEP_MAX_PAGES,
  sweepGymPictures,
} from "./gym_picture_sweep.ts";

const NOW = Date.parse("2026-12-21T12:00:00Z");
const OLD = NOW - 2 * SWEEP_GRACE_MS;
const id = (n: number) =>
  `gym-pictures/0194a1b2-0000-7000-8000-${n.toString(16).padStart(12, "0")}`;

type Item = { publicId: string; createdAt: number };

function fake(opts: {
  live?: string[];
  pages?: Item[][];
  failOn?: string[];
  cloud?: boolean;
}) {
  const calls = { cursors: [] as (string | null)[], destroyed: [] as string[] };
  const pages = opts.pages ?? [[]];
  const cloudinary: CloudinaryShelf = {
    list(cursor) {
      calls.cursors.push(cursor);
      const n = cursor === null ? 0 : Number(cursor);
      return Promise.resolve({
        items: pages[n] ?? [],
        nextCursor: n + 1 < pages.length ? String(n + 1) : null,
      });
    },
    destroy(publicId) {
      calls.destroyed.push(publicId);
      return opts.failOn?.includes(publicId)
        ? Promise.reject(new Error("fail"))
        : Promise.resolve();
    },
  };
  const store: GymPictureSweepStore = {
    livePublicIds: () => Promise.resolve(opts.live ?? []),
    cloudinary: opts.cloud === false ? null : cloudinary,
    now: () => NOW,
  };
  return { store, calls };
}

Deno.test("an empty cloud: nothing listed, nothing destroyed", async () => {
  const { store, calls } = fake({ live: [id(1)] });
  assertEquals(await sweepGymPictures(store), {
    live: 1,
    listed: 0,
    orphans: 0,
    destroyed: 0,
    failed: 0,
  });
  assertEquals(calls.destroyed, []);
});

Deno.test("only old assets with no row are destroyed", async () => {
  const { store, calls } = fake({
    live: [id(1)],
    pages: [[
      { publicId: id(1), createdAt: OLD },
      { publicId: id(2), createdAt: OLD },
      { publicId: id(3), createdAt: NOW - SWEEP_GRACE_MS + 1 },
      { publicId: id(4), createdAt: NOW - SWEEP_GRACE_MS - 1 },
    ]],
  });
  const result = await sweepGymPictures(store);
  assertEquals(result, {
    live: 1,
    listed: 4,
    orphans: 2,
    destroyed: 2,
    failed: 0,
  });
  assertEquals(calls.destroyed, [id(2), id(4)]);
});

Deno.test("the guard: an id that is not a shelf id is never destroyed", async () => {
  const { store, calls } = fake({
    pages: [[
      { publicId: "exercises/ek-0001-tension", createdAt: OLD },
      { publicId: "gym-pictures/not-a-uuid", createdAt: OLD },
      { publicId: "gym-pictures/", createdAt: OLD },
      { publicId: id(9).toUpperCase(), createdAt: OLD },
      { publicId: id(5), createdAt: OLD },
    ]],
  });
  const result = await sweepGymPictures(store);
  assertEquals(calls.destroyed, [id(5)]);
  assertEquals((result as { destroyed: number }).destroyed, 1);
});

Deno.test("a live id that is not a shelf id changes nothing", async () => {
  const { store, calls } = fake({
    live: ["exercises/ek-0001-tension", id(1)],
    pages: [[{ publicId: id(1), createdAt: OLD }]],
  });
  const result = await sweepGymPictures(store);
  assertEquals((result as { live: number }).live, 1);
  assertEquals(calls.destroyed, []);
});

Deno.test("paging follows the cursor to the end", async () => {
  const { store, calls } = fake({
    pages: [
      [{ publicId: id(1), createdAt: OLD }],
      [{ publicId: id(2), createdAt: OLD }],
      [{ publicId: id(3), createdAt: OLD }],
    ],
  });
  const result = await sweepGymPictures(store);
  assertEquals(calls.cursors, [null, "1", "2"]);
  assertEquals((result as { listed: number }).listed, 3);
  assertEquals(calls.destroyed, [id(1), id(2), id(3)]);
});

Deno.test("at most 500 are destroyed per run", async () => {
  const items: Item[] = [];
  for (let n = 1; n <= 700; n++) {
    items.push({ publicId: id(n), createdAt: OLD });
  }
  const { store, calls } = fake({
    pages: [items.slice(0, 500), items.slice(500)],
  });
  const result = await sweepGymPictures(store) as {
    orphans: number;
    destroyed: number;
  };
  assertEquals(result.destroyed, SWEEP_MAX_DESTROY);
  assertEquals(calls.destroyed.length, SWEEP_MAX_DESTROY);
  // it stops listing once it has enough
  assertEquals(calls.cursors, [null]);
});

Deno.test("the number of pages is capped", async () => {
  const pages: Item[][] = [];
  for (let n = 0; n < SWEEP_MAX_PAGES + 10; n++) pages.push([]);
  const { store, calls } = fake({ pages });
  await sweepGymPictures(store);
  assertEquals(calls.cursors.length, SWEEP_MAX_PAGES);
});

Deno.test("a failed destroy is counted and the others go on", async () => {
  const { store, calls } = fake({
    pages: [[
      { publicId: id(1), createdAt: OLD },
      { publicId: id(2), createdAt: OLD },
    ]],
    failOn: [id(1)],
  });
  const result = await sweepGymPictures(store);
  assertEquals(result, {
    live: 0,
    listed: 2,
    orphans: 2,
    destroyed: 1,
    failed: 1,
  });
  assertEquals(calls.destroyed, [id(1), id(2)]);
});

Deno.test("without Cloudinary only the database part runs", async () => {
  const { store, calls } = fake({ live: [id(1), id(2)], cloud: false });
  assertEquals(await sweepGymPictures(store), {
    live: 2,
    skipped: "cloudinary_off",
  });
  assertEquals(calls.cursors, []);
});

Deno.test("a database or listing failure stops the sweep before any destroy", async () => {
  const a = fake({});
  a.store.livePublicIds = () => Promise.reject(new Error("db"));
  await assertRejects(() => sweepGymPictures(a.store));
  assertEquals(a.calls.destroyed, []);

  const b = fake({ pages: [[{ publicId: id(1), createdAt: OLD }]] });
  b.store.cloudinary!.list = () => Promise.reject(new Error("api"));
  await assertRejects(() => sweepGymPictures(b.store));
  assertEquals(b.calls.destroyed, []);
});
