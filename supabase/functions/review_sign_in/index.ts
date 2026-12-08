// Edge Function `review_sign_in` — see handler.ts. Deployed with
// verify_jwt = false (supabase/config.toml): it runs before any session
// exists, so size caps and the throttle in SQL protect it. The secret key is
// provided by the platform; our code reads no secret.
import { createSupabaseContext, type SupabaseContext } from "@supabase/server";
import { createContextClient } from "@supabase/server/core";
import { type Deps, handleReview } from "./handler.ts";

type Admin = SupabaseContext["supabaseAdmin"];

function makeDeps(admin: Admin): Deps {
  return {
    async start(email) {
      const { data, error } = await admin.rpc("review_sign_in_start", {
        p_email: email,
      });
      if (error) throw new Error("start failed");
      return data === true;
    },
    async check({ email, code, ip }) {
      const { data, error } = await admin.rpc("review_sign_in_check", {
        p_email: email,
        p_code: code,
        p_ip: ip,
      });
      if (error || data === null || typeof data !== "object") {
        throw new Error("check failed");
      }
      const row = data as Record<string, unknown>;
      return {
        result: typeof row.result === "string" ? row.result : "",
        userId: typeof row.user_id === "string" ? row.user_id : null,
      };
    },
    async mint(userId) {
      // The id comes from the database match, never from the request.
      const { data: found, error: userError } = await admin.auth.admin
        .getUserById(userId);
      const email = found?.user?.email;
      if (userError || !email) return null;

      const { data: link, error: linkError } = await admin.auth.admin
        .generateLink({ type: "magiclink", email });
      const tokenHash = link?.properties?.hashed_token;
      if (linkError || !tokenHash) return null;

      // A separate, non-persisting client: the session is handed to the app,
      // never kept here.
      const client = createContextClient();
      const { data: verified, error: verifyError } = await client.auth
        .verifyOtp({ type: "magiclink", token_hash: tokenHash });
      const session = verified?.session;
      if (verifyError || !session) return null;
      return {
        accessToken: session.access_token,
        refreshToken: session.refresh_token,
      };
    },
  };
}

export default {
  async fetch(req: Request): Promise<Response> {
    const { data: ctx, error } = await createSupabaseContext(req, {
      auth: "none",
    });
    if (error || ctx === null) {
      console.log("error");
      return Response.json({ ok: false, error: "error" }, { status: 500 });
    }
    return handleReview(req, makeDeps(ctx.supabaseAdmin));
  },
};
