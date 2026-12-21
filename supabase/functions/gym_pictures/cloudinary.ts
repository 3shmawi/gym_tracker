// The server-side upload to Cloudinary (docs/designs/gym_uploaded_pictures.md
// §5). Built from fixed fields only: nothing from the request reaches
// Cloudinary but the (metadata-stripped) bytes, the random id and the gym id
// (a validated uuid, used only as the asset folder). Destroy and list live in
// `_shared/cloudinary.ts`, which `desk_api` also uses.
import {
  apiUrl,
  basicAuth,
  type CloudinaryConfig,
  SHELF_PREFIX,
} from "../_shared/cloudinary.ts";
import type { ImageType } from "./image.ts";

export type UploadArgs = {
  /** The picture's random id (lower-case uuid). */
  id: string;
  gymId: string;
  bytes: Uint8Array;
  type: ImageType;
};

const MIME: Record<ImageType, string> = {
  jpeg: "image/jpeg",
  webp: "image/webp",
};

/** Stores the picture as `gym-pictures/<id>`; throws when Cloudinary refuses. */
export async function uploadShelfPicture(
  cfg: CloudinaryConfig,
  args: UploadArgs,
  fetchFn: typeof fetch = fetch,
): Promise<void> {
  const publicId = SHELF_PREFIX + args.id;
  const form = new FormData();
  form.set(
    "file",
    new Blob([args.bytes as BlobPart], { type: MIME[args.type] }),
    "picture",
  );
  form.set("public_id", publicId);
  form.set("asset_folder", SHELF_PREFIX + args.gymId);
  form.set("allowed_formats", "jpg,webp");
  form.set("transformation", "c_limit,w_1600,h_1600,q_auto:good");
  form.set("overwrite", "false");
  const res = await fetchFn(apiUrl(cfg, "image/upload"), {
    method: "POST",
    headers: { authorization: basicAuth(cfg) },
    body: form,
    signal: AbortSignal.timeout(30_000),
  });
  if (!res.ok) throw new Error("upload_failed");
  const body = await res.json().catch(() => null) as
    | { public_id?: unknown }
    | null;
  if (body?.public_id !== publicId) throw new Error("upload_failed");
}
