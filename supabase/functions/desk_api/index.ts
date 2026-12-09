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
  handleDesk,
  type PairResult,
  type PullResult,
  type StatusResult,
} from "./handler.ts";

type Admin = SupabaseContext["supabaseAdmin"];

type RpcError = { code?: string } | null;

function asObject<T>(data: unknown): T {
  if (data === null || typeof data !== "object") throw new Error("bad rpc");
  return data as T;
}

function makeDeps(admin: Admin): Deps {
  return {
    now: () => Date.now(),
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
