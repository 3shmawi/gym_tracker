// The desk update feed's decision (docs/designs/desk_releases.md 6.6): pure
// functions, no I/O. `desk_releases` rows come from the database; the desk
// (Rust) decides again whether it may install what is offered (6.8).

/** The part of a `desk_releases` row the feed needs. */
export type ReleaseRow = {
  version: string;
  url: string;
  signature: string;
  published_at: string;
  blocked: boolean;
  rollback_to: string | null;
};

/** What `public.desk_releases` and `desk_update_control` hold right now. */
export type UpdateFeed = { paused: boolean; releases: ReleaseRow[] };

export type UpdateOffer = {
  version: string;
  url: string;
  signature: string;
  pub_date: string;
  rollback: boolean;
};

const VERSION = /^(\d+)\.(\d+)\.(\d+)$/;

/** `X.Y.Z` -> numbers, or null. Each part is capped so a compare is exact. */
export function parseVersion(text: string): [number, number, number] | null {
  const m = VERSION.exec(text);
  if (m === null) return null;
  const parts = [Number(m[1]), Number(m[2]), Number(m[3])];
  if (!parts.every((p) => Number.isSafeInteger(p))) return null;
  return parts as [number, number, number];
}

/** Negative, 0 or positive. Both must be valid `X.Y.Z` (rows are checked by the database). */
export function compareVersions(a: string, b: string): number {
  const x = parseVersion(a);
  const y = parseVersion(b);
  if (x === null || y === null) throw new Error("bad version");
  for (let i = 0; i < 3; i++) if (x[i] !== y[i]) return x[i] - y[i];
  return 0;
}

function offer(row: ReleaseRow, rollback: boolean): UpdateOffer {
  return {
    version: row.version,
    url: row.url,
    signature: row.signature,
    pub_date: row.published_at,
    rollback,
  };
}

/** The five steps of 6.6: pause, latest, rollback, newer, nothing. */
export function decideUpdate(
  current: string,
  feed: UpdateFeed,
): UpdateOffer | null {
  // 1. paused: nothing at all.
  if (feed.paused) return null;

  // 2. the highest release that is not blocked.
  let latest: ReleaseRow | null = null;
  for (const row of feed.releases) {
    if (row.blocked || parseVersion(row.version) === null) continue;
    if (latest === null || compareVersions(row.version, latest.version) > 0) {
      latest = row;
    }
  }

  // 3. the desk runs a blocked release that names a usable rollback.
  const running = feed.releases.find((r) => r.version === current);
  if (
    running !== undefined && running.blocked && running.rollback_to !== null
  ) {
    const target = feed.releases.find((r) => r.version === running.rollback_to);
    if (target !== undefined && !target.blocked) return offer(target, true);
  }

  // 4. a newer release.
  if (latest !== null && compareVersions(latest.version, current) > 0) {
    return offer(latest, false);
  }

  // 5. nothing.
  return null;
}
