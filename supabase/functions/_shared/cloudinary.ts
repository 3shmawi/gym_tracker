// Cloudinary calls for the gym's own exercise pictures
// (docs/designs/gym_uploaded_pictures.md §5, §6). Shared by `gym_pictures`
// (upload, delete) and `desk_api` (the weekly sweep). (`_shared` is not
// deployed as a function of its own.)
//
// The API key can reach the whole cloud, including the exercise library
// (`exercises/…`), so EVERY destroy goes through `assertShelfId` first.
// Server-side calls use HTTP Basic Auth (API key : API secret), as the
// Cloudinary docs describe; nothing here logs a key, a secret or a body.

/** A shelf picture's public id: `gym-pictures/<uuid, lower case>`. */
export const SHELF_ID =
  /^gym-pictures\/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

export const SHELF_PREFIX = "gym-pictures/";

export type CloudinaryConfig = {
  cloudName: string;
  apiKey: string;
  apiSecret: string;
};

type Fetch = typeof fetch;

const CLOUD_NAME = /^[A-Za-z0-9_-]{1,64}$/;
const TIMEOUT_MS = 20_000;

/** The three secrets, or null when any is missing or malformed. */
export function cloudinaryConfig(
  get: (name: string) => string | undefined,
): CloudinaryConfig | null {
  const cloudName = get("CLOUDINARY_CLOUD_NAME")?.trim() ?? "";
  const apiKey = get("CLOUDINARY_UPLOAD_API_KEY")?.trim() ?? "";
  const apiSecret = get("CLOUDINARY_UPLOAD_API_SECRET")?.trim() ?? "";
  if (!CLOUD_NAME.test(cloudName) || apiKey === "" || apiSecret === "") {
    return null;
  }
  return { cloudName, apiKey, apiSecret };
}

/** Throws unless [publicId] is a shelf picture's id. */
export function assertShelfId(publicId: string): void {
  if (typeof publicId !== "string" || !SHELF_ID.test(publicId)) {
    throw new Error("not_a_shelf_id");
  }
}

export function basicAuth(cfg: CloudinaryConfig): string {
  return "Basic " + btoa(`${cfg.apiKey}:${cfg.apiSecret}`);
}

export function apiUrl(cfg: CloudinaryConfig, path: string): string {
  return `https://api.cloudinary.com/v1_1/${cfg.cloudName}/${path}`;
}

/**
 * Removes one shelf picture (and its CDN copies: `invalidate=true`). A
 * picture that is already gone counts as removed.
 */
export async function destroyShelfPicture(
  cfg: CloudinaryConfig,
  publicId: string,
  fetchFn: Fetch = fetch,
): Promise<void> {
  assertShelfId(publicId);
  const res = await fetchFn(apiUrl(cfg, "image/destroy"), {
    method: "POST",
    headers: { authorization: basicAuth(cfg) },
    body: new URLSearchParams({ public_id: publicId, invalidate: "true" }),
    signal: AbortSignal.timeout(TIMEOUT_MS),
  });
  if (!res.ok) throw new Error("destroy_failed");
  const body = await res.json().catch(() => null) as
    | { result?: unknown }
    | null;
  if (body?.result !== "ok" && body?.result !== "not found") {
    throw new Error("destroy_failed");
  }
}

export type ListedPicture = { publicId: string; createdAt: number };

/**
 * One page (max 500) of the uploaded images under `gym-pictures/`
 * (Admin API). Entries whose id is not a shelf id are left out.
 */
export async function listShelfPictures(
  cfg: CloudinaryConfig,
  cursor: string | null,
  fetchFn: Fetch = fetch,
): Promise<{ items: ListedPicture[]; nextCursor: string | null }> {
  const query = new URLSearchParams({
    prefix: SHELF_PREFIX,
    max_results: "500",
  });
  if (cursor !== null) query.set("next_cursor", cursor);
  const res = await fetchFn(
    apiUrl(cfg, "resources/image/upload") + "?" + query.toString(),
    {
      headers: { authorization: basicAuth(cfg) },
      signal: AbortSignal.timeout(TIMEOUT_MS),
    },
  );
  if (!res.ok) throw new Error("list_failed");
  const body = await res.json().catch(() => null) as
    | { resources?: unknown; next_cursor?: unknown }
    | null;
  if (body === null || !Array.isArray(body.resources)) {
    throw new Error("list_failed");
  }
  const items: ListedPicture[] = [];
  for (const r of body.resources) {
    const row = r as { public_id?: unknown; created_at?: unknown };
    if (typeof row.public_id !== "string" || !SHELF_ID.test(row.public_id)) {
      continue;
    }
    const createdAt = typeof row.created_at === "string"
      ? Date.parse(row.created_at)
      : NaN;
    // A picture with no readable date is treated as brand new: never swept.
    items.push({
      publicId: row.public_id,
      createdAt: Number.isFinite(createdAt) ? createdAt : Date.now(),
    });
  }
  const next = typeof body.next_cursor === "string" && body.next_cursor !== ""
    ? body.next_cursor
    : null;
  return { items, nextCursor: next };
}
