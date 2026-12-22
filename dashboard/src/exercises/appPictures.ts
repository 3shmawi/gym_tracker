import type { PictureSize } from './pictures';

// The app's own drawings (assets/exercises/ at the repo root), which members
// see when the gym chose no picture. The build copies the same files the app
// bundles into dist/, so there is no second copy to keep in step and the CSP's
// img-src 'self' already allows them. docs/features/exercise_images.md.
const FILES = import.meta.glob<string>('../../../assets/exercises/*.webp', { eager: true, query: '?url', import: 'default' });

const URLS = new Map(Object.entries(FILES).map(([path, url]) => [path.slice(path.lastIndexOf('/') + 1, -'.webp'.length), url]));

/** The app's drawing of a library exercise; null for any other id (a gym's own or one written in a plan). */
export function appPictureUrl(exerciseId: string, size: PictureSize): string | null {
  return URLS.get(size === 'thumb' ? `${exerciseId}_thumb` : exerciseId) ?? null;
}
