// HTTP layer of the `gym_pictures` function (docs/designs/gym_uploaded_pictures.md
// §3, §5), with its dependencies injected so it can be tested without a
// network or a database.
//
//   POST upload  multipart `gym_id` + `file` -> 200 {id, public_id, width, height}
//   POST delete  JSON {id}                    -> 200 {ok: true}
//
// Order for an upload: method -> body size -> multipart -> gym id -> file
// size and bytes (JPEG or WebP, <= 1600 px) -> may this caller upload now
// (RPC as the user) -> strip metadata -> Cloudinary -> record the row
// (service role); a failed row destroys the Cloudinary file before answering.
//
// Logs: one line with the route, the status and the byte size. Never the
// file, a token, a gym id or a name.
import { preflight, withCors } from "../_shared/cors.ts";
import { readBodyBytes } from "../_shared/read_body_bytes.ts";
import { readJsonBody } from "../_shared/read_json_body.ts";
import { SHELF_ID } from "../_shared/cloudinary.ts";
import { type ImageType, MAX_SIDE, readImageInfo } from "./image.ts";
import { stripMetadata } from "./metadata.ts";

/** What the database says about an upload (`can_upload_gym_picture` / `add_gym_picture`). */
export type Check = "ok" | "forbidden" | "shelf_full" | "too_many_uploads";

export type Deps = {
  /** False when the Cloudinary secrets are not all set. */
  configured: boolean;
  /** RPC `can_upload_gym_picture`, as the caller (their JWT). */
  canUpload(gymId: string): Promise<Check>;
  /** RPC `add_gym_picture` (service role); the caller's person row is found there. */
  addPicture(args: {
    id: string;
    gymId: string;
    width: number;
    height: number;
    bytes: number;
  }): Promise<Check>;
  /** RPC `delete_gym_picture`, as the caller. */
  deletePicture(
    id: string,
  ): Promise<
    { ok: true; publicId: string } | {
      ok: false;
      reason: "forbidden" | "not_found";
    }
  >;
  /** Stores the picture on Cloudinary; throws on any failure. */
  cloudinaryUpload(args: {
    id: string;
    gymId: string;
    bytes: Uint8Array;
    type: ImageType;
  }): Promise<void>;
  /** Removes `gym-pictures/<id>` from Cloudinary; throws on any failure. */
  cloudinaryDestroy(publicId: string): Promise<void>;
  newId(): string;
};

/** The largest file the function accepts. */
export const MAX_FILE_BYTES = 2 * 1024 * 1024;
/** Room for the multipart framing around the file. */
const MAX_BODY = MAX_FILE_BYTES + 16 * 1024;
const MAX_DELETE_BODY = 1024;

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

const HEADERS = {
  "content-type": "application/json",
  "cache-control": "no-store",
  "x-content-type-options": "nosniff",
};

type Answer = { res: Response; bytes: number };

function json(
  body: unknown,
  status: number,
  bytes = 0,
  extra: Record<string, string> = {},
): Answer {
  return {
    res: new Response(JSON.stringify(body), {
      status,
      headers: { ...HEADERS, ...extra },
    }),
    bytes,
  };
}

function fail(code: string, status: number, bytes = 0): Answer {
  return json({ error: code }, status, bytes);
}

const REFUSED: Record<
  Exclude<Check, "ok">,
  { code: string; status: number }
> = {
  forbidden: { code: "forbidden", status: 403 },
  shelf_full: { code: "shelf_full", status: 409 },
  too_many_uploads: { code: "too_many_uploads", status: 429 },
};

function refused(check: Exclude<Check, "ok">, bytes: number): Answer {
  return fail(REFUSED[check].code, REFUSED[check].status, bytes);
}

export async function handleGymPictures(
  req: Request,
  deps: Deps,
): Promise<Response> {
  const origin = req.headers.get("origin");
  // The browser's preflight carries no session: answered before anything else.
  if (req.method === "OPTIONS") return preflight(origin);

  const path = new URL(req.url).pathname.replace(/\/+$/, "");
  const route = path.slice(path.lastIndexOf("/") + 1);
  let answer: Answer;
  try {
    if (route !== "upload" && route !== "delete") {
      answer = fail("not_found", 404);
    } else if (req.method !== "POST") {
      answer = json({ error: "method_not_allowed" }, 405, 0, {
        allow: "POST, OPTIONS",
      });
    } else if (route === "upload") {
      answer = await upload(req, deps);
    } else {
      answer = await remove(req, deps);
    }
  } catch {
    answer = fail("error", 500);
  }
  console.log(JSON.stringify({
    event: "gym_pictures",
    route,
    status: answer.res.status,
    bytes: answer.bytes,
  }));
  return withCors(answer.res, origin);
}

async function upload(req: Request, deps: Deps): Promise<Answer> {
  if (!deps.configured) return fail("uploads_off", 503);

  const contentType = req.headers.get("content-type") ?? "";
  if (!contentType.toLowerCase().startsWith("multipart/form-data")) {
    return fail("bad_request", 400);
  }
  const read = await readBodyBytes(req, MAX_BODY);
  if (!read.ok) {
    return read.reason === "too_large"
      ? fail("too_large", 413)
      : fail("bad_request", 400);
  }

  let form: FormData;
  try {
    form = await new Response(read.bytes as BodyInit, {
      headers: { "content-type": contentType },
    }).formData();
  } catch {
    return fail("bad_request", 400);
  }
  const gyms = form.getAll("gym_id");
  const files = form.getAll("file");
  if (gyms.length !== 1 || files.length !== 1) return fail("bad_request", 400);
  const gymId = gyms[0];
  const file = files[0];
  if (typeof gymId !== "string" || !UUID.test(gymId)) {
    return fail("bad_request", 400);
  }
  if (typeof file === "string") return fail("bad_request", 400);
  if (file.size === 0) return fail("bad_request", 400);
  if (file.size > MAX_FILE_BYTES) return fail("too_large", 413, file.size);

  const original = new Uint8Array(await file.arrayBuffer());
  // The bytes decide, never the file name or the declared type.
  const info = readImageInfo(original);
  if (info === null || info.width > MAX_SIDE || info.height > MAX_SIDE) {
    return fail("unsupported_type", 415, original.length);
  }

  const check = await deps.canUpload(gymId);
  if (check !== "ok") return refused(check, original.length);

  const clean = stripMetadata(original, info.type);
  if (clean === null) return fail("unsupported_type", 415, original.length);

  const id = deps.newId();
  try {
    await deps.cloudinaryUpload({ id, gymId, bytes: clean, type: info.type });
  } catch {
    return fail("upload_failed", 502, clean.length);
  }

  let added: Check;
  try {
    added = await deps.addPicture({
      id,
      gymId,
      width: info.width,
      height: info.height,
      bytes: clean.length,
    });
  } catch {
    await destroyQuietly(deps, id);
    return fail("upload_failed", 502, clean.length);
  }
  if (added !== "ok") {
    await destroyQuietly(deps, id);
    return refused(added, clean.length);
  }
  return json(
    {
      id,
      public_id: `gym-pictures/${id}`,
      width: info.width,
      height: info.height,
    },
    200,
    clean.length,
  );
}

/** A failed destroy is left to the weekly sweep; it never changes the answer. */
async function destroyQuietly(deps: Deps, id: string): Promise<void> {
  try {
    await deps.cloudinaryDestroy(`gym-pictures/${id}`);
  } catch {
    // swept later
  }
}

async function remove(req: Request, deps: Deps): Promise<Answer> {
  const contentType = req.headers.get("content-type") ?? "";
  if (!contentType.toLowerCase().startsWith("application/json")) {
    return fail("bad_request", 400);
  }
  const body = await readJsonBody(req, MAX_DELETE_BODY);
  if (!body.ok) {
    return body.reason === "too_large"
      ? fail("too_large", 413)
      : fail("bad_request", 400);
  }
  const value = body.value;
  if (value === null || typeof value !== "object" || Array.isArray(value)) {
    return fail("bad_request", 400);
  }
  const keys = Object.keys(value);
  const id = (value as Record<string, unknown>).id;
  if (
    keys.length !== 1 || keys[0] !== "id" || typeof id !== "string" ||
    !UUID.test(id)
  ) return fail("bad_request", 400);

  const result = await deps.deletePicture(id);
  if (!result.ok) {
    return result.reason === "forbidden"
      ? fail("forbidden", 403)
      : fail("not_found", 404);
  }
  // The row is gone. A file left on Cloudinary (not configured, a failed
  // call) is removed by the weekly sweep; the answer is 200 either way.
  if (deps.configured && SHELF_ID.test(result.publicId)) {
    try {
      await deps.cloudinaryDestroy(result.publicId);
    } catch {
      // swept later
    }
  }
  return json({ ok: true }, 200);
}
