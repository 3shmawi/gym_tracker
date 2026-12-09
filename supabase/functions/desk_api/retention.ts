// Snapshot retention (docs/designs/gym_desk.md §6.4, §6.7): which snapshot
// files of ONE gym may be deleted. Pure: the storage calls are in index.ts.
//
// Paths are `<gym>/<desk>/<ms>.bin`. A file is kept when it is
// - the newest file of the gym, or
// - younger than 24 hours, or
// - the newest file of one of the 7 most recent UTC days that have files, or
// - the newest file of a Friday (UTC) within the last 28 days.
// A name that does not parse is never returned: only files this code made are
// ever deleted.

const DAY_MS = 86_400_000;
const PATH = /^[^/]+\/[^/]+\/(\d{10,16})\.bin$/;

type Entry = { path: string; at: number };

const day = (at: number) => Math.floor(at / DAY_MS);

export function toDelete(paths: string[], now: number): string[] {
  const entries: Entry[] = [];
  for (const path of paths) {
    const match = PATH.exec(path);
    if (match === null) continue;
    const at = Number(match[1]);
    if (Number.isSafeInteger(at)) entries.push({ path, at });
  }
  if (entries.length === 0) return [];

  // Newest first; the path breaks ties so the result never depends on order.
  entries.sort((a, b) => b.at - a.at || (a.path < b.path ? -1 : 1));
  const keep = new Set<string>();
  const first = entries[0];
  if (first !== undefined) keep.add(first.path);

  for (const entry of entries) {
    if (now - entry.at < DAY_MS) keep.add(entry.path);
  }

  // The newest file of each UTC day (entries are newest first).
  const newestOfDay = new Map<number, Entry>();
  for (const entry of entries) {
    if (!newestOfDay.has(day(entry.at))) newestOfDay.set(day(entry.at), entry);
  }
  const days = [...newestOfDay.keys()].sort((a, b) => b - a);
  for (const d of days.slice(0, 7)) {
    const entry = newestOfDay.get(d);
    if (entry !== undefined) keep.add(entry.path);
  }
  for (const [d, entry] of newestOfDay) {
    const friday = new Date(d * DAY_MS).getUTCDay() === 5;
    if (friday && now - entry.at <= 28 * DAY_MS) keep.add(entry.path);
  }

  return entries.filter((e) => !keep.has(e.path)).map((e) => e.path).sort();
}
