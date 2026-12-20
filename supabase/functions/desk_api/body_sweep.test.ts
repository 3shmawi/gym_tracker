import { assertEquals, assertRejects } from "@std/assert";
import {
  type BodySweepStore,
  sweepBodyPhotos,
  type SweepEntry,
} from "./body_sweep.ts";

const U = (n: number) =>
  `0194a1b2-0000-7000-8000-${n.toString(16).padStart(12, "0")}`;

function fakeStore(
  tree: Record<string, string[]>,
  people: string[],
  extraTop: SweepEntry[] = [],
) {
  const calls = {
    lookups: [] as string[][],
    removed: [] as string[][],
    listed: [] as string[],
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
      }));
      return Promise.resolve(files.slice(offset, offset + limit));
    },
    existingPeople: (ids) => {
      calls.lookups.push(ids);
      return Promise.resolve(new Set(ids.filter((id) => people.includes(id))));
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
  assertEquals(result, { folders_checked: 2, orphans: 1, files_removed: 1 });
  assertEquals(calls.removed, [[`${U(2)}/${U(21)}.jpg`]]);
  assertEquals(calls.listed, [U(2)]);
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
  assertEquals(result, { folders_checked: 1, orphans: 1, files_removed: 0 });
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
