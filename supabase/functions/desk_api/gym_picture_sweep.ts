// Weekly sweep of the gym's own exercise pictures on Cloudinary
// (docs/designs/gym_uploaded_pictures.md §6). Pure logic: the database and
// Cloudinary calls are in index.ts.
//
// 1. `gym_picture_sweep()` (SQL) drops the pictures of gyms closed over 30
//    days ago, then the live public ids are read.
// 2. Every uploaded `gym-pictures/<uuid>` asset that has no row and is older
//    than one day (the grace keeps an upload in flight safe) is destroyed:
//    leftovers of a crash, of a failed destroy, of a closed gym.
//
// At most 500 are destroyed per run. Every destroy goes through the shelf-id
// guard (the API key can reach the whole cloud, the exercise library
// included). The answer carries counts only: never an id.
import { assertShelfId, SHELF_ID } from "../_shared/cloudinary.ts";

export const SWEEP_MAX_DESTROY = 500;
export const SWEEP_MAX_PAGES = 50;
/** An asset younger than this is never swept: its row may still be coming. */
export const SWEEP_GRACE_MS = 24 * 60 * 60 * 1000;

export type CloudinaryShelf = {
  /** One page of the uploaded `gym-pictures/` assets (Admin API). */
  list(
    cursor: string | null,
  ): Promise<{
    items: { publicId: string; createdAt: number }[];
    nextCursor: string | null;
  }>;
  /** Destroys one shelf picture (the shared helper asserts the id too). */
  destroy(publicId: string): Promise<void>;
};

export type GymPictureSweepStore = {
  /** Runs `gym_picture_sweep()`, then returns every live public id. */
  livePublicIds(): Promise<string[]>;
  /** Null when the Cloudinary secrets are not set. */
  cloudinary: CloudinaryShelf | null;
  now?: () => number;
};

export type GymPictureSweepResult =
  | { live: number; skipped: "cloudinary_off" }
  | {
    live: number;
    listed: number;
    orphans: number;
    destroyed: number;
    failed: number;
  };

export async function sweepGymPictures(
  store: GymPictureSweepStore,
): Promise<GymPictureSweepResult> {
  const live = new Set(
    (await store.livePublicIds()).filter((id) => SHELF_ID.test(id)),
  );
  const cloud = store.cloudinary;
  if (cloud === null) return { live: live.size, skipped: "cloudinary_off" };

  const cutoff = (store.now ?? Date.now)() - SWEEP_GRACE_MS;
  const orphans: string[] = [];
  let listed = 0;
  let cursor: string | null = null;
  for (let page = 0; page < SWEEP_MAX_PAGES; page++) {
    const result = await cloud.list(cursor);
    for (const item of result.items) {
      listed++;
      if (
        SHELF_ID.test(item.publicId) && !live.has(item.publicId) &&
        item.createdAt < cutoff
      ) orphans.push(item.publicId);
    }
    cursor = result.nextCursor;
    if (cursor === null || orphans.length >= SWEEP_MAX_DESTROY) break;
  }

  let destroyed = 0;
  let failed = 0;
  for (const publicId of orphans.slice(0, SWEEP_MAX_DESTROY)) {
    try {
      assertShelfId(publicId);
      await cloud.destroy(publicId);
      destroyed++;
    } catch {
      failed++;
    }
  }
  return {
    live: live.size,
    listed,
    orphans: orphans.length,
    destroyed,
    failed,
  };
}
