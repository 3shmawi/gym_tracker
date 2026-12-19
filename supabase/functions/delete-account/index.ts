// Edge Function `delete-account` — see handler.ts. Deployed with
// verify_jwt = true (supabase/config.toml); the secret key is provided by the
// platform, our code reads no secret.
import { createSupabaseContext } from "@supabase/server";
import { type Caller, handleDelete } from "./handler.ts";

/** 50 pages of 100 files: far above the 300-photo cap. */
const MAX_PHOTO_PAGES = 50;

async function authenticate(req: Request): Promise<Caller | null> {
  const { data: ctx, error } = await createSupabaseContext(req, {
    auth: "user",
  });
  if (error || ctx === null || !ctx.userClaims) return null;
  const admin = ctx.supabaseAdmin;
  const userId = ctx.userClaims.id;
  return {
    userId,
    async blockers() {
      const { data, error: rpcError } = await admin.rpc(
        "account_deletion_blockers",
        {
          p_auth_user_id: userId,
        },
      );
      return {
        data,
        errorCode: rpcError ? (rpcError.code || "unknown") : null,
      };
    },
    async removeBodyPhotos() {
      // The person's folder is `body-photos/<person id>/`. No person = no files.
      const { data: person, error: personError } = await admin
        .from("people")
        .select("id")
        .eq("auth_user_id", userId)
        .maybeSingle();
      if (personError) return { errorCode: personError.code || "unknown" };
      if (!person) return { errorCode: null };
      const bucket = admin.storage.from("body-photos");
      // Pages of 100 until the folder is empty; a hard cap so it cannot loop.
      for (let page = 0; page < MAX_PHOTO_PAGES; page++) {
        const { data: files, error: listError } = await bucket.list(
          String(person.id),
          { limit: 100 },
        );
        if (listError) {
          return { errorCode: listError.name || "list_failed" };
        }
        if (!files || files.length === 0) return { errorCode: null };
        const paths = files.map((f) => `${person.id}/${f.name}`);
        const { error: removeError } = await bucket.remove(paths);
        if (removeError) {
          return { errorCode: removeError.name || "remove_failed" };
        }
      }
      return { errorCode: "too_many_pages" };
    },
    async deleteUser() {
      // Hard delete (shouldSoftDelete = false): auth.users goes, and with it
      // everything that hangs off it by cascade.
      const { error: deleteError } = await admin.auth.admin.deleteUser(
        userId,
        false,
      );
      if (!deleteError) return { errorCode: null, notFound: false };
      const code = deleteError.code ?? "unknown";
      return {
        errorCode: code,
        notFound: code === "user_not_found" || deleteError.status === 404,
      };
    },
  };
}

export default {
  fetch: (req: Request) => handleDelete(req, { authenticate }),
};
