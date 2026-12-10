// Member photos (docs/designs/gym_desk.md, "Photos"). The files live on this
// PC (`src-tauri/src/photo.rs`); this module decides WHEN they move: the new
// photo flow, the upload queue, and the download of photos this PC lacks.
// Never log a photo's bytes, its id with a name, or a signed URL (it has a token).
import { invoke } from '@tauri-apps/api/core';
import { DeskApiError, type DeskApi } from './api';
import { anonymizeCustomer, setCustomerPhoto } from './customers';
import type { Actor, DeskCtx } from './ctx';
import type { DeskStore } from './store';

/** The Rust commands. Errors are short codes (`bad_id`, `bad_photo`, `not_found`, `io`). */
export interface PhotoCommands {
  save(id: string, bytes: Uint8Array): Promise<void>;
  /** Rejects with `not_found` when the file is missing. */
  read(id: string): Promise<Uint8Array>;
  /** A missing file is fine. */
  remove(id: string): Promise<void>;
  list(): Promise<string[]>;
}

export function tauriPhotos(): PhotoCommands {
  return {
    save: (id, bytes) => invoke<undefined>('photo_save', { id, bytes: Array.from(bytes) }),
    read: async (id) => new Uint8Array(await invoke<ArrayBuffer>('photo_read', { id })),
    remove: (id) => invoke<undefined>('photo_delete', { id }),
    list: () => invoke<string[]>('photo_list'),
  };
}

// ---------------------------------------------------------------------------
// Changing a member's photo

/** Removes a photo's file and its queue row. Best effort: a leftover is harmless (the server cleans the cloud copy). */
async function dropPhoto(store: DeskStore, photos: Pick<PhotoCommands, 'remove'>, photoId: string | null): Promise<void> {
  if (photoId === null) return;
  await store.unqueuePhoto(photoId).catch(() => undefined);
  await photos.remove(photoId).catch(() => undefined);
}

/**
 * Gives the member a new photo: file → queue → customer row (new id every
 * time) → then the old file and its queue row go. If the row write fails the
 * new file and its queue row go instead, and the error is thrown.
 */
export async function setMemberPhoto(ctx: DeskCtx, photos: PhotoCommands, actor: Actor, customerId: string, bytes: Uint8Array): Promise<string> {
  const photoId = ctx.newId();
  await photos.save(photoId, bytes);
  try {
    await ctx.store.queuePhoto(photoId);
    const previous = await setCustomerPhoto(ctx, actor, customerId, photoId);
    await dropPhoto(ctx.store, photos, previous);
  } catch (error: unknown) {
    await dropPhoto(ctx.store, photos, photoId);
    throw error;
  }
  return photoId;
}

/** Removes the member's photo (row first, then the local file and its queue row). */
export async function removeMemberPhoto(ctx: DeskCtx, photos: Pick<PhotoCommands, 'remove'>, actor: Actor, customerId: string): Promise<void> {
  const previous = await setCustomerPhoto(ctx, actor, customerId, null);
  await dropPhoto(ctx.store, photos, previous);
}

/** "Delete" a member (owner): the personal data goes, and so does the local photo. */
export async function anonymizeMember(ctx: DeskCtx, photos: Pick<PhotoCommands, 'remove'>, actor: Actor, customerId: string): Promise<void> {
  const { photoId } = await anonymizeCustomer(ctx, actor, customerId);
  await dropPhoto(ctx.store, photos, photoId);
}

// ---------------------------------------------------------------------------
// Upload queue

/** Up to this many photos go in one run. */
export const UPLOADS_PER_RUN = 5;
const MINUTE = 60_000;
/** Wait after the 1st, 2nd and 3rd failure; every later one waits 2 hours. */
const BACKOFF_MS = [1 * MINUTE, 5 * MINUTE, 30 * MINUTE] as const;
const LATER_BACKOFF_MS = 120 * MINUTE;

/** When a photo that failed [tries] times (this one included) may be tried again. */
export const photoRetryAt = (now: number, tries: number): number => now + (BACKOFF_MS[tries] ?? LATER_BACKOFF_MS);

export interface UploadDeps {
  store: DeskStore;
  photos: Pick<PhotoCommands, 'read'>;
  api: Pick<DeskApi, 'photoPutUrl'>;
  fetch?: typeof fetch;
  clock?: () => number;
}

/**
 * Uploads due photos, up to five. A photo whose file is gone is unqueued; a
 * failure waits (1 min, 5 min, 30 min, then 2 h); Cloud ended (402) stops the
 * run quietly; a dead network stops it too (the rest wait their turn).
 */
export async function uploadDuePhotos(deps: UploadDeps): Promise<'done' | 'cloud_expired'> {
  const { store, photos, api } = deps;
  const clock = deps.clock ?? Date.now;
  const send = deps.fetch ?? ((...args: Parameters<typeof fetch>) => fetch(...args));
  for (const { photo_id: id, tries } of await store.duePhotos(clock(), UPLOADS_PER_RUN)) {
    let bytes: Uint8Array;
    try {
      bytes = await photos.read(id);
    } catch (error: unknown) {
      // Deleted meanwhile (or never saved): nothing to send.
      if (error === 'not_found' || error === 'bad_id') await store.unqueuePhoto(id);
      else await store.bumpPhoto(id, photoRetryAt(clock(), tries));
      continue;
    }
    try {
      const { url } = await api.photoPutUrl({ photo_id: id });
      const response = await send(url, { method: 'PUT', headers: { 'cache-control': 'max-age=3600', 'content-type': 'image/jpeg' }, body: bytes as BodyInit }).catch(() => {
        throw new DeskApiError(0, 'network');
      });
      // 409: an earlier try got through and only the queue row was left behind.
      if (!response.ok && response.status !== 409) throw new DeskApiError(response.status, 'upload_failed');
      await store.unqueuePhoto(id);
    } catch (error: unknown) {
      if (error instanceof DeskApiError && error.status === 402) return 'cloud_expired';
      await store.bumpPhoto(id, photoRetryAt(clock(), tries));
      if (error instanceof DeskApiError && error.status === 0) return 'done';
    }
  }
  return 'done';
}

// ---------------------------------------------------------------------------
// Download

/** At most this many photos are fetched in one run. */
export const DOWNLOADS_PER_RUN = 10;

export interface DownloadDeps {
  store: DeskStore;
  photos: Pick<PhotoCommands, 'list' | 'save'>;
  api: Pick<DeskApi, 'photoGetUrl'>;
  /** Ids the server has no file for, kept by the caller for this run of the app (no retry storm). */
  notFound: Set<string>;
  fetch?: typeof fetch;
}

/**
 * Fetches the photos of live members this PC does not have (a new PC, a
 * restore, a photo another desk took), not the ones still waiting to upload.
 * Never throws for one photo's problem. Returns how many it saved.
 */
export async function downloadMissingPhotos(deps: DownloadDeps): Promise<number> {
  const { store, photos, api, notFound } = deps;
  const send = deps.fetch ?? ((...args: Parameters<typeof fetch>) => fetch(...args));
  const wanted = await store.read<{ photo_id: string }>('SELECT DISTINCT photo_id FROM customers WHERE photo_id IS NOT NULL AND anonymized_at IS NULL');
  if (wanted.length === 0) return 0;
  const have = new Set(await photos.list());
  const queued = await store.queuedPhotoIds();
  const missing = wanted.map((r) => r.photo_id).filter((id) => !have.has(id) && !queued.has(id) && !notFound.has(id));
  let saved = 0;
  for (const id of missing.slice(0, DOWNLOADS_PER_RUN)) {
    try {
      const { url } = await api.photoGetUrl({ photo_id: id });
      const response = await send(url);
      if (!response.ok) {
        if (response.status === 404 || response.status === 400) notFound.add(id);
        continue;
      }
      await photos.save(id, new Uint8Array(await response.arrayBuffer()));
      saved += 1;
    } catch (error: unknown) {
      if (error instanceof DeskApiError) {
        if (error.status === 404 || error.status === 400) notFound.add(id);
        else if (error.status === 0 || error.status === 402 || error.status === 401 || error.status >= 500) return saved;
      } else if (error === 'bad_id' || error === 'bad_photo') {
        notFound.add(id);
      } else if (error instanceof TypeError) {
        return saved; // fetch failed: offline
      }
    }
  }
  return saved;
}
