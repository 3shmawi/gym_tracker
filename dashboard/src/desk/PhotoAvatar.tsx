// Showing member photos: a context that holds the PC's photo reader, a hook
// with a small LRU cache of object URLs, and the round/square avatar that falls
// back to the member's initial.
import { createContext } from 'preact';
import { useContext, useEffect, useState } from 'preact/hooks';
import type { PhotoCommands } from '../desksync/photos';
import { initialOf } from './memberText';

export interface PhotosEnv {
  photos: Pick<PhotoCommands, 'read'>;
  /** Changes when new photos were downloaded: a photo that was missing is asked for again. */
  tick: number;
}

export const PhotosContext = createContext<PhotosEnv | null>(null);

/** How many object URLs are kept. */
export const PHOTO_CACHE_MAX = 200;

interface Entry {
  url: string;
}

// Module-level on purpose: every avatar on every page shares it. A Map keeps
// insertion order, so re-inserting on use makes the first entry the least recent.
const cache = new Map<string, Entry>();
const loading = new Map<string, Promise<Entry | null>>();
/** Photos some mounted avatar wants (also while they load): never evicted, their picture is on screen. */
const wanted = new Map<string, number>();

function want(id: string): void {
  wanted.set(id, (wanted.get(id) ?? 0) + 1);
}

function unwant(id: string): void {
  const left = (wanted.get(id) ?? 1) - 1;
  if (left > 0) wanted.set(id, left);
  else wanted.delete(id);
  evict();
}

function evict(): void {
  for (const [id, entry] of cache) {
    if (cache.size <= PHOTO_CACHE_MAX) return;
    if (wanted.has(id)) continue;
    URL.revokeObjectURL(entry.url);
    cache.delete(id);
  }
}

function touch(id: string, entry: Entry): void {
  cache.delete(id);
  cache.set(id, entry);
}

function load(photos: Pick<PhotoCommands, 'read'>, id: string): Promise<Entry | null> {
  const known = cache.get(id);
  if (known !== undefined) return Promise.resolve(known);
  let pending = loading.get(id);
  if (pending === undefined) {
    pending = photos
      .read(id)
      .then((bytes) => {
        const entry: Entry = { url: URL.createObjectURL(new Blob([bytes as BlobPart], { type: 'image/jpeg' })) };
        cache.set(id, entry);
        return entry;
      })
      .catch(() => null)
      .finally(() => {
        loading.delete(id);
      });
    loading.set(id, pending);
  }
  return pending;
}

/** The object URL of a photo for code outside a component (the card sheet); null when it is not on this PC. */
export async function loadPhotoUrl(photos: Pick<PhotoCommands, 'read'>, photoId: string | null): Promise<string | null> {
  if (photoId === null) return null;
  const entry = await load(photos, photoId);
  if (entry === null) return null;
  touch(photoId, entry);
  return entry.url;
}

/** For tests: forget every cached URL. */
export function resetPhotoCache(): void {
  for (const entry of cache.values()) URL.revokeObjectURL(entry.url);
  cache.clear();
  loading.clear();
  wanted.clear();
}

export const photoCacheSize = (): number => cache.size;

/** The object URL of a member's photo (null: none, not on this PC yet, or still loading). */
export function usePhotoUrl(photoId: string | null): string | null {
  const env = useContext(PhotosContext);
  const [shown, setShown] = useState<{ id: string; url: string } | null>(null);
  const photos = env?.photos;
  const tick = env?.tick ?? 0;
  useEffect(() => {
    if (photoId === null || photos === undefined) {
      setShown(null);
      return undefined;
    }
    let gone = false;
    want(photoId);
    void load(photos, photoId).then((entry) => {
      if (gone) return;
      if (entry === null) {
        setShown(null);
        return;
      }
      touch(photoId, entry);
      evict();
      setShown({ id: photoId, url: entry.url });
    });
    return () => {
      gone = true;
      unwant(photoId);
    };
  }, [photoId, photos, tick]);
  return photoId !== null && shown?.id === photoId ? shown.url : null;
}

/**
 * The member's photo, or the initial of the name when there is none (or it is
 * not here yet). [className] is the avatar's size class (`dk-ini big`, …).
 */
export function PhotoAvatar({ photoId, name, className }: { readonly photoId: string | null; readonly name: string; readonly className: string }) {
  const url = usePhotoUrl(photoId);
  if (url === null) {
    return (
      <div class={className} aria-hidden="true">
        {initialOf(name)}
      </div>
    );
  }
  return <img class={`${className} dk-photo`} src={url} alt="" width={480} height={480} />;
}
