// Edge Function `notify_members` — see handler.ts. Deployed with
// verify_jwt = true (supabase/config.toml). The secret key is provided by the
// platform; the only secret our code reads is FCM_SERVICE_ACCOUNT (a Google
// service-account key, set with `supabase secrets set`), and it is never
// logged or returned.
import { createSupabaseContext, type SupabaseContext } from "@supabase/server";
import {
  type Caller,
  type Deps,
  handleNotify,
  preflight,
  withCors,
} from "./handler.ts";
import { type AnnouncementClaim, drainAnnouncements } from "./drain.ts";
import {
  type CheckinReminderClaim,
  drainCheckinReminders,
} from "./checkin_reminders.ts";
import { type CoachJoinClaim, drainCoachJoins } from "./coach_joins.ts";
import {
  type CoachMessageClaim,
  drainCoachMessages,
} from "./coach_messages.ts";
import { drainMemberRequests, type RequestClaim } from "./requests.ts";
import { type ClaimRow, drainPush } from "../desk_api/push.ts";
import { sendTestPush } from "./test_send.ts";

type Admin = SupabaseContext["supabaseAdmin"];
type EdgeRuntimeLike = { waitUntil?: (work: Promise<unknown>) => void };

function serviceAccount(): string | undefined {
  return Deno.env.get("FCM_SERVICE_ACCOUNT");
}

function makeDeps(admin: Admin, caller: Caller): Deps {
  const deps: Deps = {
    authenticate: () => Promise.resolve(caller),
    async ownsAnnouncement(userId, announcementId) {
      const announcement = await admin.from("gym_announcements")
        .select("gym_id").eq("id", announcementId).maybeSingle();
      if (announcement.error) throw new Error("announcement failed");
      if (announcement.data === null) return false;
      const person = await admin.from("people")
        .select("id").eq("auth_user_id", userId).maybeSingle();
      if (person.error) throw new Error("person failed");
      if (person.data === null) return false;
      const membership = await admin.from("memberships")
        .select("id")
        .eq("gym_id", announcement.data.gym_id)
        .eq("person_id", person.data.id)
        .eq("role", "owner")
        .eq("status", "active")
        .limit(1);
      if (membership.error) throw new Error("membership failed");
      return (membership.data ?? []).length > 0;
    },
    async ownsRequest(userId, requestId) {
      const request = await admin.from("member_requests")
        .select("gym_id").eq("id", requestId).maybeSingle();
      if (request.error) throw new Error("request failed");
      if (request.data === null) return false;
      const person = await admin.from("people")
        .select("id").eq("auth_user_id", userId).maybeSingle();
      if (person.error) throw new Error("person failed");
      if (person.data === null) return false;
      const membership = await admin.from("memberships")
        .select("id")
        .eq("gym_id", request.data.gym_id)
        .eq("person_id", person.data.id)
        .eq("role", "owner")
        .eq("status", "active")
        .limit(1);
      if (membership.error) throw new Error("membership failed");
      return (membership.data ?? []).length > 0;
    },
    async ownsCoachRequest(userId, requestId) {
      const request = await admin.from("coach_join_requests")
        .select("gym_id").eq("id", requestId).maybeSingle();
      if (request.error) throw new Error("request failed");
      if (request.data === null) return false;
      const person = await admin.from("people")
        .select("id").eq("auth_user_id", userId).maybeSingle();
      if (person.error) throw new Error("person failed");
      if (person.data === null) return false;
      const membership = await admin.from("memberships")
        .select("id")
        .eq("gym_id", request.data.gym_id)
        .eq("person_id", person.data.id)
        .eq("role", "owner")
        .eq("status", "active")
        .limit(1);
      if (membership.error) throw new Error("membership failed");
      return (membership.data ?? []).length > 0;
    },
    async ownsCoachMessage(userId, messageId) {
      const message = await admin.from("coach_messages")
        .select("gym_id, sender, deleted_at").eq("id", messageId)
        .maybeSingle();
      if (message.error) throw new Error("message failed");
      if (message.data === null) return false;
      if (message.data.sender !== "coach" || message.data.deleted_at !== null) {
        return false;
      }
      const person = await admin.from("people")
        .select("id").eq("auth_user_id", userId).maybeSingle();
      if (person.error) throw new Error("person failed");
      if (person.data === null) return false;
      const membership = await admin.from("memberships")
        .select("id")
        .eq("gym_id", message.data.gym_id)
        .eq("person_id", person.data.id)
        .eq("role", "owner")
        .eq("status", "active")
        .limit(1);
      if (membership.error) throw new Error("membership failed");
      return (membership.data ?? []).length > 0;
    },
    async sentMessage(userId, messageId) {
      const message = await admin.from("coach_messages")
        .select("gym_id, membership_id, sender, deleted_at, created_at")
        .eq("id", messageId).maybeSingle();
      if (message.error) throw new Error("message failed");
      if (message.data === null) return null;
      if (message.data.deleted_at !== null) return null;
      if (Date.now() - Date.parse(message.data.created_at) > 10 * 60 * 1000) {
        return null;
      }
      const person = await admin.from("people")
        .select("id").eq("auth_user_id", userId).maybeSingle();
      if (person.error) throw new Error("person failed");
      if (person.data === null) return null;
      if (message.data.sender === "client") {
        const own = await admin.from("memberships")
          .select("id")
          .eq("id", message.data.membership_id)
          .eq("person_id", person.data.id)
          .limit(1);
        if (own.error) throw new Error("membership failed");
        return (own.data ?? []).length > 0 ? "client" : null;
      }
      if (message.data.sender === "coach") {
        const owner = await admin.from("memberships")
          .select("id")
          .eq("gym_id", message.data.gym_id)
          .eq("person_id", person.data.id)
          .eq("role", "owner")
          .eq("status", "active")
          .limit(1);
        if (owner.error) throw new Error("membership failed");
        return (owner.data ?? []).length > 0 ? "coach" : null;
      }
      return null;
    },
    webPushConfigured: () =>
      (Deno.env.get("VAPID_PRIVATE_KEY") ?? "").trim() !== "" &&
      (Deno.env.get("VAPID_SUBJECT") ?? "").trim() !== "",
    drainWebPush: () =>
      drainPush({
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
      }),
    configured: () => (serviceAccount() ?? "").trim() !== "",
    drain: () => drainWith(admin),
    async testTokens(userId, gymId) {
      const { data, error } = await admin.rpc("announce_test_tokens", {
        p_user: userId,
        p_gym_id: gymId,
      });
      if (error || data === null || typeof data !== "object") {
        throw new Error("test tokens failed");
      }
      const r = data as Record<string, unknown>;
      switch (r.result) {
        case "ok":
          return {
            result: "ok",
            tokens: r.tokens,
            gymName: typeof r.gym_name === "string" ? r.gym_name : "",
          };
        case "throttled":
          return { result: "throttled", retryAt: String(r.retry_at) };
        case "no_devices":
          return { result: "no_devices" };
        default:
          return { result: "forbidden" };
      }
    },
    sendTest: (gym, title, body, tokens) =>
      sendTestPush(
        {
          serviceAccount,
          now: () => Date.now(),
          fetch: (url, init) => fetch(url, init),
          async dropTokens(dead) {
            const { error } = await admin.from("push_tokens").delete().in(
              "token",
              dead,
            );
            if (error) throw new Error("drop failed");
          },
        },
        gym,
        title,
        body,
        tokens,
      ),
  };
  const runtime = (globalThis as { EdgeRuntime?: EdgeRuntimeLike }).EdgeRuntime;
  if (typeof runtime?.waitUntil === "function") {
    deps.waitUntil = (work) => runtime.waitUntil!(work);
  }
  return deps;
}

// The gym news first, then the member requests, then the coach joins, then the
// check-in reminders, then the coach messages: a failure of one never stops the next.
async function drainWith(admin: Admin) {
  try {
    await drainNews(admin);
  } catch {
    console.error("notify_members: announcements failed");
  }
  try {
    await drainMembers(admin);
  } catch {
    console.error("notify_members: member requests failed");
  }
  try {
    await drainJoins(admin);
  } catch {
    console.error("notify_members: coach joins failed");
  }
  try {
    await drainReminders(admin);
  } catch {
    console.error("notify_members: check-in reminders failed");
  }
  return drainMessages(admin);
}

function drainReminders(admin: Admin) {
  return drainCheckinReminders({
    serviceAccount,
    now: () => Date.now(),
    fetch: (url, init) => fetch(url, init),
    async claim(limit) {
      const { data, error } = await admin.rpc("checkin_reminder_claim", {
        p_limit: limit,
      });
      if (error || !Array.isArray(data)) throw new Error("claim failed");
      return data as CheckinReminderClaim[];
    },
    async result(dead) {
      const { error } = await admin.rpc("checkin_reminder_result", {
        p_dead_tokens: dead,
      });
      if (error) throw new Error("result failed");
    },
  });
}

function drainMessages(admin: Admin) {
  return drainCoachMessages({
    serviceAccount,
    now: () => Date.now(),
    fetch: (url, init) => fetch(url, init),
    async claim(limit) {
      const { data, error } = await admin.rpc("coach_message_claim", {
        p_limit: limit,
      });
      if (error || !Array.isArray(data)) throw new Error("claim failed");
      return data as CoachMessageClaim[];
    },
    async result(dead) {
      const { error } = await admin.rpc("coach_message_result", {
        p_dead_tokens: dead,
      });
      if (error) throw new Error("result failed");
    },
  });
}

function drainJoins(admin: Admin) {
  return drainCoachJoins({
    serviceAccount,
    now: () => Date.now(),
    fetch: (url, init) => fetch(url, init),
    async claim(limit) {
      const { data, error } = await admin.rpc("coach_join_claim", {
        p_limit: limit,
      });
      if (error || !Array.isArray(data)) throw new Error("claim failed");
      return data as CoachJoinClaim[];
    },
    async result(id, dead) {
      const { error } = await admin.rpc("coach_join_result", {
        p_id: id,
        p_dead_tokens: dead,
      });
      if (error) throw new Error("result failed");
    },
  });
}

function drainMembers(admin: Admin) {
  return drainMemberRequests({
    serviceAccount,
    now: () => Date.now(),
    fetch: (url, init) => fetch(url, init),
    async claim(limit) {
      const { data, error } = await admin.rpc("member_request_claim", {
        p_limit: limit,
      });
      if (error || !Array.isArray(data)) throw new Error("claim failed");
      return data as RequestClaim[];
    },
    async result(id, dead) {
      const { error } = await admin.rpc("member_request_result", {
        p_id: id,
        p_dead_tokens: dead,
      });
      if (error) throw new Error("result failed");
    },
  });
}

function drainNews(admin: Admin) {
  return drainAnnouncements({
    serviceAccount,
    now: () => Date.now(),
    fetch: (url, init) => fetch(url, init),
    async claim(limit) {
      const { data, error } = await admin.rpc("announce_claim", {
        p_limit: limit,
      });
      if (error || !Array.isArray(data)) throw new Error("claim failed");
      return data as AnnouncementClaim[];
    },
    async result(id, sent, failed, dead) {
      const { error } = await admin.rpc("announce_result", {
        p_id: id,
        p_sent: sent,
        p_failed: failed,
        p_dead_tokens: dead,
      });
      if (error) throw new Error("result failed");
    },
  });
}

export default {
  async fetch(req: Request): Promise<Response> {
    const origin = req.headers.get("origin");
    // The browser's preflight carries no session: answered before auth.
    if (req.method === "OPTIONS") return preflight(origin);
    const { data: ctx, error } = await createSupabaseContext(req, {
      auth: "user",
    });
    if (error || ctx === null || !ctx.userClaims) {
      return withCors(
        Response.json({ ok: false, error: "unauthorized" }, { status: 401 }),
        origin,
      );
    }
    const caller: Caller = {
      userId: ctx.userClaims.id,
      anonymous: ctx.jwtClaims?.is_anonymous === true,
    };
    return withCors(
      await handleNotify(req, makeDeps(ctx.supabaseAdmin, caller)),
      origin,
    );
  },
};
