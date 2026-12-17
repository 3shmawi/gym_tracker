// Client of the Edge Function `desk_api` (docs/designs/gym_desk.md Appendix B).
// POST JSON, the desk key in `x-desk-key`, and no other auth header: the
// server's CORS allows only content-type and x-desk-key.
import type { PulledRow, TxResult } from './store';

export class DeskApiError extends Error {
  readonly status: number;
  readonly code: string;
  readonly retryAfter: number | undefined;
  constructor(status: number, code: string, retryAfter?: number) {
    super(`${status} ${code}`);
    this.name = 'DeskApiError';
    this.status = status;
    this.code = code;
    this.retryAfter = retryAfter;
  }
}

export interface BackupKey {
  key_id: string;
  key: string;
}

export interface PairResult {
  desk_id: string;
  /** Only from a server that makes the key (an older one); a desk that sends `key_hash` gets none. */
  desk_key?: string;
  keys: BackupKey[];
  gym: { id: string; name: string };
  has_snapshot: boolean;
}

export interface PushOpWire {
  seq: number;
  prev_hash: string;
  hash: string;
  table: string;
  action: string;
  row: unknown;
}

export interface PushRequest {
  desk_id: string;
  client_time: number;
  app_version: string;
  local_restore: { at: number; copy_seq: number } | null;
  txs: { tx_id: string; resend: boolean; ops: PushOpWire[] }[];
}

export interface PushResult {
  server_time: number;
  chain_seq: number;
  results: TxResult[];
}

export interface PullRequest {
  desk_id: string;
  after_server_seq: number;
  include_own: boolean;
  limit: number;
}

export interface PullResult {
  rows: PulledRow[];
  through: number;
}

export interface StatusResult {
  desk_state: string;
  license: string | null;
  cloud_until: string | null;
  needs_full_upload: boolean;
  keys: BackupKey[];
  server_time: number;
  unseen_alerts: number;
}

/** `link_code`: the 6-character code that links a customer to an Azm account. Valid 24 hours, shown once, never logged. */
export interface LinkCodeResult {
  code: string;
  /** ISO time. */
  expires_at: string;
}

/** `door_code_check`: whether the code is the gym's current check-in code (`none`: the gym has no code at all). */
export interface DoorCodeCheckResult {
  match: boolean;
  none?: boolean;
}

/** `door_code_rotate`: a new check-in code, shown once. The printed QR of the old one stops working. */
export interface DoorCodeRotateResult {
  code: string;
  /** ISO time. */
  rotated_at: string;
}

/** `snapshot_put_url` / `snapshot_get_url`: a signed Storage URL and its object path. The server does not know the file's `key_id`: it is in the file's header. */
export interface SnapshotUrl {
  url: string;
  path: string;
}

export type RequestDecision = 'accept' | 'decline' | 'checking';
export type RequestFailCode = 'price_changed' | 'package_unavailable' | 'renewed_meanwhile' | 'not_active' | 'freeze_limit' | 'customer_gone';

export interface RequestDecideInput {
  request_id: string;
  staff_id: string;
  decision: RequestDecision;
  /** The decline reason or the checking note (1-200 characters); null for accept. */
  text: string | null;
}

export interface DeskApiOptions {
  /** Project URL, e.g. https://xxxx.supabase.co */
  supabaseUrl: string;
  /** The desk key from the credential store (null before pairing). */
  getKey: () => Promise<string | null>;
  fetch?: typeof fetch;
}

export class DeskApi {
  private readonly base: string;
  private readonly fetchFn: typeof fetch;

  constructor(private readonly opts: DeskApiOptions) {
    this.base = `${opts.supabaseUrl.replace(/\/+$/, '')}/functions/v1/desk_api`;
    this.fetchFn = opts.fetch ?? ((...args) => fetch(...args));
  }

  pair(code: string, deviceName: string, keyHash: string): Promise<PairResult> {
    return this.call<PairResult>('pair', { code, device_name: deviceName, key_hash: keyHash }, false);
  }

  push(request: PushRequest): Promise<PushResult> {
    return this.call<PushResult>('push', request, true);
  }

  pull(request: PullRequest): Promise<PullResult> {
    return this.call<PullResult>('pull', request, true);
  }

  status(deskId: string): Promise<StatusResult> {
    return this.call<StatusResult>('status', { desk_id: deskId }, true);
  }

  snapshotPutUrl(request: { bytes: number }): Promise<SnapshotUrl> {
    return this.call<SnapshotUrl>('snapshot_put_url', request, true);
  }

  /** 404 `none` when the gym has no snapshot yet. */
  snapshotGetUrl(): Promise<SnapshotUrl> {
    return this.call<SnapshotUrl>('snapshot_get_url', {}, true);
  }

  /** A signed Storage URL to upload one member photo (`<gym>/<photo_id>.jpg`). 402 when Cloud ended. */
  photoPutUrl(request: { photo_id: string }): Promise<SnapshotUrl> {
    return this.call<SnapshotUrl>('photo_put_url', request, true);
  }

  /** A signed Storage URL to download one member photo. The URL carries a token: never log it. */
  photoGetUrl(request: { photo_id: string }): Promise<SnapshotUrl> {
    return this.call<SnapshotUrl>('photo_get_url', request, true);
  }

  /** 403 `not_active` (retired desk), 404 `unknown_customer` (not synced yet), 429 `throttled`. The code is a secret: never put it in a log. */
  linkCode(customerId: string): Promise<LinkCodeResult> {
    return this.call<LinkCodeResult>('link_code', { customer_id: customerId }, true);
  }

  /** Is [code] the gym's current door check-in code? 403 `not_active`, 429 `throttled` (10 wrong tries in 10 minutes). The code is not for any log. */
  doorCodeCheck(code: string): Promise<DoorCodeCheckResult> {
    return this.call<DoorCodeCheckResult>('door_code_check', { code }, true);
  }

  /** Makes a new door check-in code (the old printed QR stops working). 403 `not_active`. The code is shown once and is not for any log. */
  doorCodeRotate(): Promise<DoorCodeRotateResult> {
    return this.call<DoorCodeRotateResult>('door_code_rotate', {}, true);
  }

  /**
   * Decides a member request (`request_decide`). 404 `not_found`, 409 `already_decided` | `not_open`, 400 `bad_text`
   * (a decline or a checking note needs 1-200 characters). `staff_id` is the desk staff row of the person at the counter.
   */
  requestDecide(request: RequestDecideInput): Promise<{ ok: true }> {
    return this.call<{ ok: true }>('request_decide', request, true);
  }

  /** Tells the server this desk could not apply an accepted request (`request_failed`); idempotent for the same code. */
  requestFailed(request: { request_id: string; code: RequestFailCode }): Promise<{ ok: true }> {
    return this.call<{ ok: true }>('request_failed', request, true);
  }

  private async call<T>(route: string, body: unknown, authed: boolean): Promise<T> {
    const headers: Record<string, string> = { 'content-type': 'application/json' };
    if (authed) {
      const key = await this.opts.getKey();
      if (key === null) throw new DeskApiError(401, 'desk_key_invalid');
      headers['x-desk-key'] = key;
    }
    let response: Response;
    try {
      response = await this.fetchFn(`${this.base}/${route}`, { method: 'POST', headers, body: JSON.stringify(body) });
    } catch {
      throw new DeskApiError(0, 'network');
    }
    let json: unknown = null;
    try {
      json = await response.json();
    } catch {
      // Not JSON (a gateway error page): the status is all we have.
    }
    if (!response.ok) {
      const error = isRecord(json) && typeof json.error === 'string' ? json.error : 'error';
      const header = Number(response.headers.get('retry-after'));
      throw new DeskApiError(response.status, error, Number.isFinite(header) && header > 0 ? header : undefined);
    }
    if (!isRecord(json) || json.ok !== true) throw new DeskApiError(response.status, 'bad_response');
    return json as unknown as T;
  }
}

function isRecord(v: unknown): v is Record<string, unknown> {
  return v !== null && typeof v === 'object' && !Array.isArray(v);
}
