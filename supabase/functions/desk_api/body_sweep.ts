// Weekly sweep of the `body-photos` bucket (docs/designs/body_progress.md
// §3.4, belt and braces): a folder `<person_id>/` whose person no longer has a
// `public.people` row is an orphan (the account was deleted, or an upload
// raced an erase), and its files are removed through the Storage API. Pure
// logic: the storage and database calls are in index.ts.
//
// Only folders named like a UUID are looked at, and only files named
// `<uuid>.jpg` inside an orphan folder are removed. The answer carries counts
// only: never a folder name, a file name or an id.

export const SWEEP_PAGE = 100;
export const SWEEP_MAX_PAGES = 50;
/** How many ids one `in` query may carry. */
const LOOKUP_CHUNK = 100;

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const PHOTO_FILE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$/;

export type SweepEntry = { name: string; isFolder: boolean };

export type BodySweepStore = {
  /** One page of the bucket's top level (names sorted ascending). */
  listTop(offset: number, limit: number): Promise<SweepEntry[]>;
  /** One page of the files of one folder (names sorted ascending). */
  listFolder(
    folder: string,
    offset: number,
    limit: number,
  ): Promise<SweepEntry[]>;
  /** Which of these person ids (lower-case UUIDs) have a `people` row. */
  existingPeople(ids: string[]): Promise<Set<string>>;
  /** Removes objects through the Storage API (at most 100 paths). */
  remove(paths: string[]): Promise<void>;
};

export type SweepResult = {
  folders_checked: number;
  orphans: number;
  files_removed: number;
};

export async function sweepBodyPhotos(
  store: BodySweepStore,
): Promise<SweepResult> {
  const folders: string[] = [];
  for (let page = 0; page < SWEEP_MAX_PAGES; page++) {
    const entries = await store.listTop(page * SWEEP_PAGE, SWEEP_PAGE);
    for (const entry of entries) {
      if (entry.isFolder && UUID.test(entry.name)) folders.push(entry.name);
    }
    if (entries.length < SWEEP_PAGE) break;
  }

  const existing = new Set<string>();
  for (let i = 0; i < folders.length; i += LOOKUP_CHUNK) {
    const found = await store.existingPeople(
      folders.slice(i, i + LOOKUP_CHUNK),
    );
    for (const id of found) existing.add(id.toLowerCase());
  }
  const orphans = folders.filter((id) => !existing.has(id));

  let removed = 0;
  for (const folder of orphans) {
    const doomed: string[] = [];
    for (let page = 0; page < SWEEP_MAX_PAGES; page++) {
      const entries = await store.listFolder(
        folder,
        page * SWEEP_PAGE,
        SWEEP_PAGE,
      );
      for (const entry of entries) {
        if (!entry.isFolder && PHOTO_FILE.test(entry.name)) {
          doomed.push(`${folder}/${entry.name}`);
        }
      }
      if (entries.length < SWEEP_PAGE) break;
    }
    for (let i = 0; i < doomed.length; i += SWEEP_PAGE) {
      await store.remove(doomed.slice(i, i + SWEEP_PAGE));
    }
    removed += doomed.length;
  }
  return {
    folders_checked: folders.length,
    orphans: orphans.length,
    files_removed: removed,
  };
}
