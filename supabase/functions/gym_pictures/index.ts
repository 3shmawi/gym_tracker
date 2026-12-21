// Edge Function `gym_pictures` — see handler.ts. Deployed with verify_jwt =
// true (supabase/config.toml); the function checks the session again. The
// permission and limit checks run as the caller (their own JWT); only the row
// write (`add_gym_picture`) uses the service role. Secrets read:
// CLOUDINARY_CLOUD_NAME, CLOUDINARY_UPLOAD_API_KEY, CLOUDINARY_UPLOAD_API_SECRET
// (any missing: uploads are off, 503).
import { createSupabaseContext } from "@supabase/server";
import {
  cloudinaryConfig,
  destroyShelfPicture,
} from "../_shared/cloudinary.ts";
import { uploadShelfPicture } from "./cloudinary.ts";
import { type Check, type Deps, handleGymPictures } from "./handler.ts";

const config = cloudinaryConfig((name) => Deno.env.get(name));

/** The error words the SQL functions raise (0064) -> a [Check]. */
function checkOf(error: { code?: string; message?: string }): Check {
  if (error.code === "42501") return "forbidden";
  if (error.message === "shelf_full") return "shelf_full";
  if (error.message === "too_many_uploads") return "too_many_uploads";
  throw new Error("rpc failed");
}

export default {
  async fetch(req: Request): Promise<Response> {
    // The browser's preflight carries no session: no context needed.
    if (req.method === "OPTIONS") return handleGymPictures(req, noDeps);

    const { data: ctx, error } = await createSupabaseContext(req, {
      auth: "user",
    });
    const user = ctx?.supabase;
    const admin = ctx?.supabaseAdmin;
    const userId = ctx?.userClaims?.id;
    const signedIn = !error && !!user && !!admin && !!userId;

    const deps: Deps = {
      configured: config !== null,
      async canUpload(gymId) {
        if (!signedIn) return "forbidden";
        const { error: rpcError } = await user.rpc("can_upload_gym_picture", {
          p_gym_id: gymId,
        });
        return rpcError ? checkOf(rpcError) : "ok";
      },
      async addPicture({ id, gymId, width, height, bytes }) {
        if (!signedIn) return "forbidden";
        // The uploader's person row (kept as `uploaded_by`).
        const { data: person, error: personError } = await admin.from("people")
          .select("id").eq("auth_user_id", userId).maybeSingle();
        if (personError) throw new Error("person failed");
        const { error: rpcError } = await admin.rpc("add_gym_picture", {
          p_id: id,
          p_gym_id: gymId,
          p_person_id: person?.id ?? null,
          p_width: width,
          p_height: height,
          p_bytes: bytes,
        });
        return rpcError ? checkOf(rpcError) : "ok";
      },
      async deletePicture(id) {
        if (!signedIn) return { ok: false, reason: "forbidden" };
        const { data, error: rpcError } = await user.rpc(
          "delete_gym_picture",
          { p_id: id },
        );
        if (rpcError) {
          if (rpcError.code === "42501") {
            return { ok: false, reason: "forbidden" };
          }
          if (rpcError.code === "P0002") {
            return { ok: false, reason: "not_found" };
          }
          throw new Error("rpc failed");
        }
        if (typeof data !== "string") throw new Error("rpc failed");
        return { ok: true, publicId: data };
      },
      cloudinaryUpload(args) {
        if (config === null) return Promise.reject(new Error("off"));
        return uploadShelfPicture(config, args);
      },
      cloudinaryDestroy(publicId) {
        if (config === null) return Promise.reject(new Error("off"));
        return destroyShelfPicture(config, publicId);
      },
      newId: () => crypto.randomUUID(),
    };
    return handleGymPictures(req, deps);
  },
};

/** Never called: only the preflight path uses it. */
const noDeps: Deps = {
  configured: false,
  canUpload: () => Promise.reject(new Error("unused")),
  addPicture: () => Promise.reject(new Error("unused")),
  deletePicture: () => Promise.reject(new Error("unused")),
  cloudinaryUpload: () => Promise.reject(new Error("unused")),
  cloudinaryDestroy: () => Promise.reject(new Error("unused")),
  newId: () => crypto.randomUUID(),
};
