// Edge Function `guide` — see handler.ts. Deployed with verify_jwt = true
// (supabase/config.toml); the function checks the session again. The quota
// RPCs run as the caller (their own JWT), so `auth.uid()` is the caller and
// the secret key is never used. The only secret read is GEMINI_API_KEY.
import { createSupabaseContext } from "@supabase/server";
import { type Deps, handleGuide } from "./handler.ts";
import { GeminiClient, pickModel } from "./model.ts";

const apiKey = Deno.env.get("GEMINI_API_KEY") || undefined;
const model = apiKey
  ? new GeminiClient(apiKey, pickModel(Deno.env.get("GUIDE_MODEL")))
  : null;

export default {
  async fetch(req: Request): Promise<Response> {
    const { data: ctx, error } = await createSupabaseContext(req, {
      auth: "user",
    });
    const user = ctx?.supabase;
    const deps: Deps = {
      apiKey,
      model,
      async takeQuota() {
        if (error || ctx === null || !ctx.userClaims || !user) {
          return "no_user";
        }
        const { data, error: rpcError } = await user.rpc("guide_take_quota");
        if (rpcError) throw new Error("quota failed");
        return data === "ok" || data === "limit" ? data : "no_user";
      },
      async giveBack() {
        if (!user) return;
        await user.rpc("guide_give_back_quota");
      },
    };
    try {
      return await handleGuide(req, deps);
    } catch {
      console.log(JSON.stringify({ event: "guide", outcome: "error" }));
      return Response.json({ error: "error" }, { status: 500 });
    }
  },
};
