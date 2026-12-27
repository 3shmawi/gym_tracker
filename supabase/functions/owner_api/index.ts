// Edge Function `owner_api` — see handler.ts. Deployed with verify_jwt = false
// (supabase/config.toml): a console session is not a Supabase session. It stays
// off until OWNER_API_ENABLED is "true". The secret key is provided by the
// platform.
import { createSupabaseContext, type SupabaseContext } from "@supabase/server";
import { type Deps, handleOwner, notFound } from "./handler.ts";
import { sendBrevo } from "./mail.ts";

type Admin = SupabaseContext["supabaseAdmin"];
type EdgeRuntimeLike = { waitUntil?: (work: Promise<unknown>) => void };

function makeDeps(admin: Admin): Deps {
  const key = Deno.env.get("OWNER_MAIL_KEY") ?? "";
  const from = Deno.env.get("OWNER_MAIL_FROM") ?? "";
  const deps: Deps = {
    enabled: () => true,
    adminToken: () => Deno.env.get("DESK_ADMIN_TOKEN"),
    async rpc(name, args) {
      const { data, error } = await admin.rpc(name, args);
      if (error) throw new Error("rpc failed");
      return data;
    },
    mailReady: () => key !== "" && from !== "",
    sendMail: (mail) => sendBrevo(fetch, { key, from, ...mail }),
    now: () => Date.now(),
    randomBytes: (n) => crypto.getRandomValues(new Uint8Array(n)),
  };
  const runtime = (globalThis as { EdgeRuntime?: EdgeRuntimeLike }).EdgeRuntime;
  if (typeof runtime?.waitUntil === "function") {
    deps.waitUntil = (work) => runtime.waitUntil!(work);
  }
  return deps;
}

export default {
  async fetch(req: Request): Promise<Response> {
    if (Deno.env.get("OWNER_API_ENABLED") !== "true") return notFound();
    const { data: ctx, error } = await createSupabaseContext(req, {
      auth: "none",
    });
    if (error || ctx === null) {
      console.log("error");
      return Response.json({ ok: false, error: "error" }, { status: 500 });
    }
    return handleOwner(req, makeDeps(ctx.supabaseAdmin));
  },
};
