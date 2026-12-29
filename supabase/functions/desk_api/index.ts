// Edge Function `desk_api` — see handler.ts. Deployed with verify_jwt = false
// (supabase/config.toml): the desk has no JWT, the function checks the desk
// key itself (SHA-256 against gym_desks.key_hash). The secret key is provided
// by the platform; our code reads no secret, and it never logs the desk key
// or a pairing code.
import { createSupabaseContext, type SupabaseContext } from "@supabase/server";
import {
  type ApplyResult,
  type Deps,
  type DeskAuth,
  DeskGoneError,
  type DoorCheckResult,
  type DoorRotateResult,
  handleDesk,
  type LinkCodeResult,
  type PairResult,
  type PullResult,
  type RequestResult,
  type StatusResult,
} from "./handler.ts";
import { drainWebPush } from "./web_push_admin.ts";
import {
  cloudinaryConfig,
  destroyShelfPicture,
  listShelfPictures,
} from "../_shared/cloudinary.ts";
import {
  type AnnouncementClaim,
  drainAnnouncements,
} from "../notify_members/drain.ts";
import {
  type CheckinReminderClaim,
  drainCheckinReminders,
} from "../notify_members/checkin_reminders.ts";
import {
  type CoachMessageClaim,
  drainCoachMessages,
} from "../notify_members/coach_messages.ts";
import {
  type CoachJoinClaim,
  drainCoachJoins,
} from "../notify_members/coach_joins.ts";
import {
  drainMemberRequests,
  type RequestClaim,
} from "../notify_members/requests.ts";

type Admin = SupabaseContext["supabaseAdmin"];

type RpcError = { code?: string } | null;

function asObject<T>(data: unknown): T {
  if (data === null || typeof data !== "object") throw new Error("bad rpc");
  return data as T;
}

type EdgeRuntimeLike = { waitUntil?: (work: Promise<unknown>) => void };

function makeDeps(admin: Admin): Deps {
  const deps: Deps = {
    now: () => Date.now(),
    adminToken: () => Deno.env.get("DESK_ADMIN_TOKEN"),
    async listSnapshots() {
      // desk-snapshots/<gym>/<desk>/<ms>.bin
      const bucket = admin.storage.from(SNAPSHOT_BUCKET);
      const gyms: { gym: string; paths: string[] }[] = [];
      for (const gym of await listAll(bucket, "")) {
        if (gym.id !== null) continue; // a stray file at the top
        const paths: string[] = [];
        for (const desk of await listAll(bucket, gym.name)) {
          if (desk.id !== null) continue;
          for (
            const file of await listAll(bucket, `${gym.name}/${desk.name}`)
          ) {
            if (file.id !== null) {
              paths.push(`${gym.name}/${desk.name}/${file.name}`);
            }
          }
        }
        gyms.push({ gym: gym.name, paths });
      }
      return gyms;
    },
    async removeSnapshots(paths) {
      const { error } = await admin.storage.from(SNAPSHOT_BUCKET).remove(paths);
      if (error) throw new Error("remove failed");
    },
    async listPhotos() {
      // desk-photos/<gym>/<photo_id>.jpg
      const bucket = admin.storage.from(PHOTO_BUCKET);
      const gyms: {
        gym: string;
        files: { name: string; createdAt: number }[];
      }[] = [];
      for (const gym of await listAll(bucket, "")) {
        if (gym.id !== null) continue; // a stray file at the top
        const files: { name: string; createdAt: number }[] = [];
        for (const file of await listAll(bucket, gym.name)) {
          if (file.id === null) continue;
          const at = Date.parse(file.created_at ?? "");
          // No usable time: treat it as brand new, so it is never deleted by mistake.
          files.push({
            name: file.name,
            createdAt: Number.isFinite(at) ? at : Date.now(),
          });
        }
        gyms.push({ gym: gym.name, files });
      }
      return gyms;
    },
    async livePhotoIds(gymId) {
      const ids = new Set<string>();
      for (let from = 0;; from += PAGE_ROWS) {
        const { data, error } = await admin.from("desk_customers")
          .select("photo_id")
          .eq("gym_id", gymId)
          .is("anonymized_at", null)
          .not("photo_id", "is", null)
          .order("id", { ascending: true })
          .range(from, from + PAGE_ROWS - 1);
        if (error) throw new Error("photo ids failed");
        for (const row of data ?? []) {
          if (typeof row.photo_id === "string") {
            ids.add(row.photo_id.toLowerCase());
          }
        }
        if ((data ?? []).length < PAGE_ROWS) return ids;
      }
    },
    async removePhotos(paths) {
      const { error } = await admin.storage.from(PHOTO_BUCKET).remove(paths);
      if (error) throw new Error("remove failed");
    },
    bodySweep: {
      async listTop(offset, limit) {
        const { data, error } = await admin.storage.from(BODY_BUCKET).list("", {
          limit,
          offset,
          sortBy: { column: "name", order: "asc" },
        });
        if (error) throw new Error("list failed");
        return (data ?? []).map((e) => ({
          name: e.name,
          isFolder: e.id === null,
        }));
      },
      async listFolder(folder, offset, limit) {
        const { data, error } = await admin.storage.from(BODY_BUCKET).list(
          folder,
          { limit, offset, sortBy: { column: "name", order: "asc" } },
        );
        if (error) throw new Error("list failed");
        return (data ?? []).map((e) => ({
          name: e.name,
          isFolder: e.id === null,
          createdAt: e.created_at ? Date.parse(e.created_at) : null,
        }));
      },
      async livePhotoIds(person) {
        // At most 300 per person (0055), below the 1,000-row page.
        const { data, error } = await admin.from("body_photos").select("id")
          .eq("person_id", person).is("deleted_at", null);
        if (error || !data) throw new Error("photos failed");
        return new Set(data.map((row) => String(row.id).toLowerCase()));
      },
      async existingPeople(ids) {
        const { data, error } = await admin.from("people").select("id").in(
          "id",
          ids,
        );
        if (error) throw new Error("people failed");
        const found = new Set<string>();
        for (const row of data ?? []) {
          if (typeof row.id === "string") found.add(row.id.toLowerCase());
        }
        return found;
      },
      async remove(paths) {
        const { error } = await admin.storage.from(BODY_BUCKET).remove(paths);
        if (error) throw new Error("remove failed");
      },
    },
    gymPictureSweep: {
      async livePublicIds() {
        // Drops the closed gyms' rows (and their activity-free cascade) ...
        const { error: sweepError } = await admin.rpc("gym_picture_sweep");
        if (sweepError) throw new Error("sweep failed");
        // ... then reads every live id in pages: the RPC's own answer would
        // be cut at the API's max_rows, and a short list would make live
        // pictures look like orphans.
        const ids: string[] = [];
        for (let from = 0;; from += PAGE_ROWS) {
          const { data, error } = await admin.from("gym_pictures")
            .select("public_id")
            .order("id", { ascending: true })
            .range(from, from + PAGE_ROWS - 1);
          if (error) throw new Error("live ids failed");
          for (const row of data ?? []) {
            if (typeof row.public_id === "string") ids.push(row.public_id);
          }
          if ((data ?? []).length < PAGE_ROWS) return ids;
        }
      },
      cloudinary: (() => {
        const cfg = cloudinaryConfig((name) => Deno.env.get(name));
        if (cfg === null) return null;
        return {
          list: (cursor: string | null) => listShelfPictures(cfg, cursor),
          destroy: (publicId: string) => destroyShelfPicture(cfg, publicId),
        };
      })(),
    },
    randomBytes: (length) => crypto.getRandomValues(new Uint8Array(length)),
    async pair({ code, deviceName, ip, keyHash }) {
      const { data, error } = await admin.rpc("desk_pair", {
        p_code: code,
        p_device_name: deviceName,
        p_ip: ip,
        p_key_hash: keyHash,
      });
      if (error) throw new Error("pair failed");
      return asObject<PairResult>(data);
    },
    async auth(keyHash) {
      const { data, error } = await admin.rpc("desk_auth", {
        p_key_hash: keyHash,
      });
      if (error) throw new Error("auth failed");
      return data === null ? null : asObject<DeskAuth>(data);
    },
    async rateCheck(deskId) {
      const { data, error } = await admin.rpc("desk_rate_check", {
        p_desk_id: deskId,
      });
      if (error) throw new Error("rate check failed");
      return data === true;
    },
    async status(deskId) {
      const { data, error } = await admin.rpc("desk_status", {
        p_desk_id: deskId,
      });
      if (error) throw new Error("status failed");
      return asObject<StatusResult>(data);
    },
    async apply(deskId, batch) {
      const { data, error } = await admin.rpc("desk_apply_batch", {
        p_desk_id: deskId,
        p_batch: batch,
      });
      if ((error as RpcError)?.code === "28000") throw new DeskGoneError();
      if (error) throw new Error("apply failed");
      return asObject<ApplyResult>(data);
    },
    async pull(deskId, { after, includeOwn, limit }) {
      const { data, error } = await admin.rpc("desk_pull", {
        p_desk_id: deskId,
        p_after: after,
        p_include_own: includeOwn,
        p_limit: limit,
      });
      if ((error as RpcError)?.code === "28000") throw new DeskGoneError();
      if (error) throw new Error("pull failed");
      return asObject<PullResult>(data);
    },
    async linkCode(deskId, customerId) {
      const { data, error } = await admin.rpc("desk_link_code_create", {
        p_desk_id: deskId,
        p_customer_id: customerId,
      });
      if ((error as RpcError)?.code === "28000") throw new DeskGoneError();
      if (error) throw new Error("link code failed");
      return asObject<LinkCodeResult>(data);
    },
    async doorCodeCheck(deskId, code) {
      const { data, error } = await admin.rpc("desk_checkin_code_check", {
        p_desk_id: deskId,
        p_code: code,
      });
      if ((error as RpcError)?.code === "28000") throw new DeskGoneError();
      if (error) throw new Error("door code check failed");
      return asObject<DoorCheckResult>(data);
    },
    async doorCodeRotate(deskId) {
      const { data, error } = await admin.rpc("desk_checkin_code_rotate", {
        p_desk_id: deskId,
      });
      if ((error as RpcError)?.code === "28000") throw new DeskGoneError();
      if (error) throw new Error("door code rotate failed");
      return asObject<DoorRotateResult>(data);
    },
    async requestDecide(deskId, input) {
      const { data, error } = await admin.rpc("desk_request_decide", {
        p_desk_id: deskId,
        p_staff_id: input.staffId,
        p_id: input.requestId,
        p_decision: input.decision,
        p_text: input.text,
      });
      if ((error as RpcError)?.code === "28000") throw new DeskGoneError();
      if (error) throw new Error("request decide failed");
      return asObject<RequestResult>(data);
    },
    async requestFailed(deskId, input) {
      const { data, error } = await admin.rpc("desk_request_failed", {
        p_desk_id: deskId,
        p_id: input.requestId,
        p_code: input.code,
      });
      if ((error as RpcError)?.code === "28000") throw new DeskGoneError();
      if (error) throw new Error("request failed failed");
      return asObject<RequestResult>(data);
    },
    async updateFeed() {
      const control = await admin.from("desk_update_control")
        .select("paused").eq("id", true).maybeSingle();
      if (control.error) throw new Error("update control failed");
      const { data, error } = await admin.from("desk_releases")
        .select("version, url, signature, published_at, blocked, rollback_to");
      if (error) throw new Error("releases failed");
      return { paused: control.data?.paused === true, releases: data ?? [] };
    },
    async recordUpdateCheck(deskId, version) {
      const { error } = await admin.from("gym_desks").update({
        app_version: version,
        last_update_check_at: new Date().toISOString(),
      }).eq("id", deskId);
      if (error) throw new Error("record failed");
    },
    async signedUploadUrl(bucket, path) {
      const { data, error } = await admin.storage.from(bucket)
        .createSignedUploadUrl(path);
      return error || !data ? null : data.signedUrl;
    },
    async signedUrl(bucket, path, seconds) {
      const { data, error } = await admin.storage.from(bucket)
        .createSignedUrl(path, seconds);
      return error || !data ? null : data.signedUrl;
    },
    async latestSnapshot(gymId) {
      // desk-snapshots/<gym>/<desk>/<ms>.bin: the newest file of any desk.
      const bucket = admin.storage.from("desk-snapshots");
      const { data: folders, error } = await bucket.list(gymId, {
        limit: 100,
      });
      if (error || !folders) return null;
      let best: { path: string; at: number } | null = null;
      for (const folder of folders) {
        if (folder.id !== null) continue; // a file, not a desk folder
        const { data: files } = await bucket.list(`${gymId}/${folder.name}`, {
          limit: 100,
          sortBy: { column: "name", order: "desc" },
        });
        for (const file of files ?? []) {
          const at = Number(file.name.replace(/\.bin$/, ""));
          if (!Number.isFinite(at)) continue;
          if (best === null || at > best.at) {
            best = { path: `${gymId}/${folder.name}/${file.name}`, at };
          }
        }
      }
      return best === null ? null : best.path;
    },
  };
  // Web Push (push.ts, web_push_admin.ts): off until VAPID_PRIVATE_KEY and
  // VAPID_SUBJECT are set.
  deps.drainPush = () => drainWebPush(admin);
  // Gym news to the members (notify_members/drain.ts): off until
  // FCM_SERVICE_ACCOUNT is set. Only the admin_push sweep calls it, for the
  // rows that notify_members has not sent (yet).
  deps.drainAnnouncements = () =>
    drainAnnouncements({
      serviceAccount: () => Deno.env.get("FCM_SERVICE_ACCOUNT"),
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
  // The member push of the requests that were decided or applied
  // (notify_members/requests.ts): off until FCM_SERVICE_ACCOUNT is set. The
  // request routes and the admin_push sweep call it.
  deps.drainMemberRequests = () =>
    drainMemberRequests({
      serviceAccount: () => Deno.env.get("FCM_SERVICE_ACCOUNT"),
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
  // "Coach <name> accepted you" (notify_members/coach_joins.ts): off until
  // FCM_SERVICE_ACCOUNT is set. The admin_push sweep calls it.
  deps.drainCoachJoins = () =>
    drainCoachJoins({
      serviceAccount: () => Deno.env.get("FCM_SERVICE_ACCOUNT"),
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
  // The weekly check-in reminder (notify_members/checkin_reminders.ts): off
  // until FCM_SERVICE_ACCOUNT is set. The admin_push sweep calls it.
  deps.drainCheckinReminders = () =>
    drainCheckinReminders({
      serviceAccount: () => Deno.env.get("FCM_SERVICE_ACCOUNT"),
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
  // The "New message from your coach" push (notify_members/coach_messages.ts): off
  // until FCM_SERVICE_ACCOUNT is set. The admin_push sweep calls it.
  deps.drainCoachMessages = () =>
    drainCoachMessages({
      serviceAccount: () => Deno.env.get("FCM_SERVICE_ACCOUNT"),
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
  // The daily message-report numbers (admin_reports): numbers only, 25 h window.
  deps.contentReports = async () => {
    const { data, error } = await admin.rpc("content_reports_summary", {
      p_since: new Date(Date.now() - 25 * 3600 * 1000).toISOString(),
    });
    if (error || data === null || typeof data !== "object") {
      throw new Error("summary failed");
    }
    return data;
  };
  const runtime = (globalThis as { EdgeRuntime?: EdgeRuntimeLike }).EdgeRuntime;
  if (typeof runtime?.waitUntil === "function") {
    deps.waitUntil = (work) => runtime.waitUntil!(work);
  }
  return deps;
}

const SNAPSHOT_BUCKET = "desk-snapshots";
const PHOTO_BUCKET = "desk-photos";
const BODY_BUCKET = "body-photos";
const PAGE = 100;
const PAGE_ROWS = 1000;

type Bucket = ReturnType<Admin["storage"]["from"]>;

/** Every entry under [prefix]: folders have `id === null`. Pages of 100. */
async function listAll(bucket: Bucket, prefix: string) {
  const out: {
    name: string;
    id: string | null;
    created_at?: string | null;
  }[] = [];
  for (let offset = 0;; offset += PAGE) {
    const { data, error } = await bucket.list(prefix, {
      limit: PAGE,
      offset,
      sortBy: { column: "name", order: "asc" },
    });
    if (error) throw new Error("list failed");
    out.push(...(data ?? []));
    if ((data ?? []).length < PAGE) return out;
  }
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
    return handleDesk(req, makeDeps(ctx.supabaseAdmin));
  },
};
