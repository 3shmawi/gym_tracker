// The one place that reads the Web Push secrets (VAPID_PRIVATE_KEY and
// VAPID_SUBJECT): the drain of the waiting gym alerts, with the service-role
// client. desk_api (its push routes and the admin_push sweep) and
// notify_members (a client's message, sent from the app) both use it.
import type { SupabaseContext } from "@supabase/server";
import { type ClaimRow, drainPush, type DrainResult } from "./push.ts";

type Admin = SupabaseContext["supabaseAdmin"];

/** Whether both Web Push secrets are set. */
export function webPushConfigured(): boolean {
  return (Deno.env.get("VAPID_PRIVATE_KEY") ?? "").trim() !== "" &&
    (Deno.env.get("VAPID_SUBJECT") ?? "").trim() !== "";
}

/** Sends the waiting gym alerts with Web Push; counts only, may throw. */
export function drainWebPush(admin: Admin): Promise<DrainResult> {
  return drainPush({
    vapidPrivateKey: () => Deno.env.get("VAPID_PRIVATE_KEY"),
    vapidSubject: () => Deno.env.get("VAPID_SUBJECT"),
    now: () => Date.now(),
    fetch: (url, init) => fetch(url, init),
    async claim(limit) {
      const { data, error } = await admin.rpc("push_claim", {
        p_limit: limit,
      });
      if (error || !Array.isArray(data)) throw new Error("claim failed");
      return data as ClaimRow[];
    },
    async result(ok, gone) {
      const { error } = await admin.rpc("push_result", {
        p_ok: ok,
        p_gone: gone,
      });
      if (error) throw new Error("result failed");
    },
  });
}
