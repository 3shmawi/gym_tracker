import { assertEquals, assertRejects } from "@std/assert";
import {
  type BodySweepStore,
  LEFTOVER_MIN_AGE_MS,
  sweepBodyPhotos,
  type SweepEntry,
} from "./body_sweep.ts";

const U = (n: number) =>
  `0194a1b2-0000-7000-8000-${n.toString(16).padStart(12, "0")}`;

function fakeStore(
  tree: Record<string, string[]>,
  people: string[],
  extraTop: SweepEntry[] = [],
  opts: {
    /** Photo ids with a live row, per person. */
    live?: Record<string, string[]>;
    /** createdAt of a file by name; a name not here has none. */
    createdAt?: Record<string, number | null>;
  } = {},
) {
  const calls = {
    lookups: [] as string[][],
    removed: [] as string[][],
    listed: [] as string[],
    live: [] as string[],
  };
  const store: BodySweepStore = {
    listTop: (offset, limit) => {
      const all: SweepEntry[] = [
        ...Object.keys(tree).map((name) => ({ name, isFolder: true })),
        ...extraTop,
      ];
      return Promise.resolve(all.slice(offset, offset + limit));
    },
    listFolder: (folder, offset, limit) => {
      calls.listed.push(folder);
      const files = (tree[folder] ?? []).map((name) => ({
        name,
        isFolder: false,
        createdAt: opts.createdAt?.[name],
      }));
      return Promise.resolve(files.slice(offset, offset + limit));
    },
    existingPeople: (ids) => {
      calls.lookups.push(ids);
      return Promise.resolve(new Set(ids.filter((id) => people.includes(id))));
    },
    livePhotoIds: (person) => {
      calls.live.push(person);
      return Promise.resolve(new Set(opts.live?.[person] ?? []));
    },
    remove: (paths) => {
      calls.removed.push(paths);
      return Promise.resolve();
    },
  };
  return { store, calls };
}

Deno.test("an empty bucket: nothing checked, nothing removed", async () => {
  const { store, calls } = fakeStore({}, []);
  assertEquals(await sweepBodyPhotos(store), {
    folders_checked: 0,
    orphans: 0,
    files_removed: 0,
    leftovers_removed: 0,
  });
  assertEquals(calls.removed, []);
});

Deno.test("only the folders of people without a row are emptied", async () => {
  const { store, calls } = fakeStore(
    {
      [U(1)]: [`${U(11)}.jpg`, `${U(12)}.jpg`],
      [U(2)]: [`${U(21)}.jpg`],
    },
    [U(1)],
  );
  const result = await sweepBodyPhotos(store);
  assertEquals(result, {
    folders_checked: 2,
    orphans: 1,
    files_removed: 1,
    leftovers_removed: 0,
  });
  assertEquals(calls.removed, [[`${U(2)}/${U(21)}.jpg`]]);
  // The other folder is listed too, but its files have no known age.
  assertEquals(calls.listed, [U(2), U(1)]);
});

Deno.test("names that are not UUID folders are never touched", async () => {
  const { store, calls } = fakeStore(
    { "not-a-uuid": [`${U(1)}.jpg`], [U(3)]: [] },
    [],
    [{ name: "stray.jpg", isFolder: false }, {
      name: U(4),
      isFolder: false,
    }],
  );
  const result = await sweepBodyPhotos(store);
  assertEquals(result, {
    folders_checked: 1,
    orphans: 1,
    files_removed: 0,
    leftovers_removed: 0,
  });
  assertEquals(calls.removed, []);
  assertEquals(calls.listed, [U(3)]);
});

Deno.test("inside an orphan folder only <uuid>.jpg files go", async () => {
  const { store, calls } = fakeStore(
    {
      [U(5)]: [
        `${U(51)}.jpg`,
        "notes.txt",
        `${U(52)}.png`,
        "../x.jpg",
        `${U(53)}.JPG`,
      ],
    },
    [],
  );
  const result = await sweepBodyPhotos(store);
  assertEquals(result.files_removed, 1);
  assertEquals(calls.removed, [[`${U(5)}/${U(51)}.jpg`]]);
});

Deno.test("lookups and removals go in chunks of 100", async () => {
  const tree: Record<string, string[]> = {};
  for (let i = 0; i < 230; i++) tree[U(1000 + i)] = [];
  const { store, calls } = fakeStore(tree, []);
  const files = Array.from({ length: 250 }, (_, i) => `${U(9000 + i)}.jpg`);
  tree[U(1000)] = files;
  const result = await sweepBodyPhotos(store);
  assertEquals(result.folders_checked, 230);
  assertEquals(result.orphans, 230);
  assertEquals(result.files_removed, 250);
  assertEquals(calls.lookups.map((l) => l.length), [100, 100, 30]);
  assertEquals(calls.removed.map((l) => l.length), [100, 100, 50]);
});

Deno.test("the answer never carries an id or a path", async () => {
  const { store } = fakeStore({ [U(6)]: [`${U(61)}.jpg`] }, []);
  const text = JSON.stringify(await sweepBodyPhotos(store));
  assertEquals(text.includes("0194a1b2"), false);
  assertEquals(text.includes(".jpg"), false);
});

Deno.test("a storage failure surfaces (the route turns it into a plain 500)", async () => {
  const { store } = fakeStore({ [U(7)]: [`${U(71)}.jpg`] }, []);
  store.remove = () => Promise.reject(new Error("secret"));
  await assertRejects(() => sweepBodyPhotos(store));
});

const NOW = Date.parse("2026-12-29T12:00:00Z");
const OLD = NOW - LEFTOVER_MIN_AGE_MS - 1;

/** A folder of a person who is still here, with files of the given ages. */
function leftovers(
  ages: Record<string, number | null>,
  live: string[] = [],
  extra: string[] = [],
) {
  return fakeStore(
    { [U(8)]: [...Object.keys(ages), ...extra] },
    [U(8)],
    [],
    { createdAt: ages, live: { [U(8)]: live } },
  );
}

Deno.test("a live row keeps its file however old; a file without a row goes", async () => {
  const { store, calls } = leftovers(
    { [`${U(81)}.jpg`]: 0, [`${U(82)}.jpg`]: OLD },
    [U(81)],
  );
  const result = await sweepBodyPhotos(store, NOW);
  assertEquals(result, {
    folders_checked: 1,
    orphans: 0,
    files_removed: 0,
    leftovers_removed: 1,
  });
  assertEquals(calls.live, [U(8)]);
  assertEquals(calls.removed, [[`${U(8)}/${U(82)}.jpg`]]);
});

Deno.test("younger than a day, exactly a day or of unknown age: the file stays", async () => {
  const { store, calls } = leftovers(
    {
      [`${U(81)}.jpg`]: NOW,
      [`${U(82)}.jpg`]: NOW - LEFTOVER_MIN_AGE_MS + 1,
      [`${U(83)}.jpg`]: NOW - LEFTOVER_MIN_AGE_MS,
      [`${U(84)}.jpg`]: NOW + LEFTOVER_MIN_AGE_MS,
      [`${U(85)}.jpg`]: null,
      [`${U(86)}.jpg`]: NaN,
    },
    [],
    [`${U(87)}.jpg`],
  );
  const result = await sweepBodyPhotos(store, NOW);
  assertEquals(result.leftovers_removed, 0);
  assertEquals(calls.removed, []);
  // No file is old enough, so the rows are not even read.
  assertEquals(calls.live, []);
});

Deno.test("when the rows can't be read, nothing of that folder is removed", async () => {
  const { store, calls } = leftovers({ [`${U(81)}.jpg`]: OLD });
  store.livePhotoIds = () => Promise.reject(new Error("secret"));
  await assertRejects(() => sweepBodyPhotos(store, NOW));
  assertEquals(calls.removed, []);
});

Deno.test("leftovers go in chunks of 100", async () => {
  const ages: Record<string, number> = {};
  for (let i = 0; i < 250; i++) ages[`${U(9000 + i)}.jpg`] = OLD;
  const { store, calls } = leftovers(ages);
  const result = await sweepBodyPhotos(store, NOW);
  assertEquals(result.leftovers_removed, 250);
  assertEquals(calls.removed.map((l) => l.length), [100, 100, 50]);
});

Deno.test("an old file not named <uuid>.jpg is never touched", async () => {
  const { store, calls } = leftovers({
    "notes.txt": OLD,
    [`${U(81)}.png`]: OLD,
    [`${U(82)}.JPG`]: OLD,
    "../x.jpg": OLD,
  });
  assertEquals((await sweepBodyPhotos(store, NOW)).leftovers_removed, 0);
  assertEquals(calls.removed, []);
  assertEquals(calls.live, []);
});

Deno.test("removing leftovers answers no id and no path either", async () => {
  const { store } = leftovers({ [`${U(81)}.jpg`]: OLD });
  const result = await sweepBodyPhotos(store, NOW);
  assertEquals(result.leftovers_removed, 1);
  const text = JSON.stringify(result);
  assertEquals(text.includes("0194a1b2"), false);
  assertEquals(text.includes(".jpg"), false);
});
