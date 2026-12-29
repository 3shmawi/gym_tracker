// Daily sweep of the `body-photos` bucket (docs/designs/body_progress.md §3.4,
// docs/designs/body_consent.md §4.4), through the Storage API:
//  * a folder `<person_id>/` whose person no longer has a `public.people` row
//    is an orphan (the account was deleted): all its files go;
//  * in the folder of someone who is still here, a file older than a day with
//    no live `body_photos` row goes (the photo was deleted or the consent
//    withdrawn, and the phone never finished removing the file).
// Pure logic: the storage and database calls are in index.ts, and they throw on
// any error, so a failed lookup never reads as "no rows".
//
// Only folders named like a UUID are looked at, and only files named
// `<uuid>.jpg` are removed. The answer carries counts only: never a folder
// name, a file name or an id.

export const SWEEP_PAGE = 100;
export const SWEEP_MAX_PAGES = 50;
/** A younger file may belong to an upload that is still going on. */
export const LEFTOVER_MIN_AGE_MS = 24 * 60 * 60 * 1000;
/** How many ids one `in` query may carry. */
const LOOKUP_CHUNK = 100;

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const PHOTO_FILE =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.jpg$/;

export type SweepEntry = {
  name: string;
  isFolder: boolean;
  /** When the file was made (ms); null = not known, and then it stays. */
  createdAt?: number | null;
};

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
  /** The ids of this person's live photo rows (lower-case); throws on any error. */
  livePhotoIds(person: string): Promise<Set<string>>;
  /** Removes objects through the Storage API (at most 100 paths). */
  remove(paths: string[]): Promise<void>;
};

export type SweepResult = {
  folders_checked: number;
  orphans: number;
  files_removed: number;
  /** Files without a row, of people who are still here. */
  leftovers_removed: number;
};

export async function sweepBodyPhotos(
  store: BodySweepStore,
  now: number = Date.now(),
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
    const doomed = await photoFiles(store, folder);
    await removeAll(store, folder, doomed);
    removed += doomed.length;
  }

  let leftovers = 0;
  for (const folder of folders) {
    if (!existing.has(folder)) continue;
    const old = (await photoFiles(store, folder)).filter((f) =>
      typeof f.createdAt === "number" &&
      now - f.createdAt > LEFTOVER_MIN_AGE_MS
    );
    if (old.length === 0) continue;
    // Read after the listing: a row added meanwhile keeps its file.
    const live = await store.livePhotoIds(folder);
    const doomed = old.filter((f) => !live.has(f.name.slice(0, 36)));
    await removeAll(store, folder, doomed);
    leftovers += doomed.length;
  }
  return {
    folders_checked: folders.length,
    orphans: orphans.length,
    files_removed: removed,
    leftovers_removed: leftovers,
  };
}

/** Every `<uuid>.jpg` of a folder. */
async function photoFiles(
  store: BodySweepStore,
  folder: string,
): Promise<SweepEntry[]> {
  const files: SweepEntry[] = [];
  for (let page = 0; page < SWEEP_MAX_PAGES; page++) {
    const entries = await store.listFolder(
      folder,
      page * SWEEP_PAGE,
      SWEEP_PAGE,
    );
    for (const entry of entries) {
      if (!entry.isFolder && PHOTO_FILE.test(entry.name)) files.push(entry);
    }
    if (entries.length < SWEEP_PAGE) break;
  }
  return files;
}

async function removeAll(
  store: BodySweepStore,
  folder: string,
  files: SweepEntry[],
): Promise<void> {
  for (let i = 0; i < files.length; i += SWEEP_PAGE) {
    await store.remove(
      files.slice(i, i + SWEEP_PAGE).map((f) => `${folder}/${f.name}`),
    );
  }
}
