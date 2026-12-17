// Member requests (docs/designs/member_requests.md): a member renews by transfer
// or asks to freeze from the Azm app; the owner (web) or desk staff decide; the
// DESK applies an accepted request as a normal sale or freeze.
//
// Server-owned rows arrive through `pull` into `member_requests`. Deciding and
// reporting a failure are ONLINE calls through `desk_api` (nothing goes through
// the outbox); applying is local and goes through the outbox as any desk write.
//
// The payer and the reference are personal and financial data: never log, never
// put them in an error, an event or analytics.
import { DeskApiError, type DeskApi, type RequestDecision, type RequestFailCode } from './api';
import { ownerStaffId, requirePermission, type Actor, type DeskCtx } from './ctx';
import { getCustomer, isLive } from './customers';
import { DeskError } from './errors';
import { parseStaff, type RawStaff } from './staff';
import { sellSubscriptionFromRequest, freeze } from './subscriptions';
import { DeskRuleError, type DeskStore } from './store';
import { cleanText } from './text';

/** At most this many accepted requests per pass (the next pass takes the rest). */
const BATCH = 50;
const DAY_MS = 24 * 60 * 60 * 1000;
/** The desk deletes its copy of a request this long after it closed (the server does the same). */
export const KEEP_CLOSED_MS = 365 * DAY_MS;
/** A reused reference is looked for this far back. */
const REFERENCE_WINDOW_MS = 365 * DAY_MS;

export type RequestKind = 'renew' | 'freeze';
export type RequestStatus = 'pending' | 'checking' | 'accepted' | 'declined' | 'cancelled' | 'expired' | 'done' | 'failed' | 'closed';

interface RawRequest {
  id: string;
  customer_id: string;
  kind: RequestKind;
  status: RequestStatus;
  created_at: number;
  updated_at: number;
  closed_at: number | null;
  package_id: string | null;
  package_name: string | null;
  price: number | null;
  method: string | null;
  payer: string | null;
  reference: string | null;
  subscription_id: string | null;
  reason: string | null;
  decided_by: string | null;
  decided_at: number | null;
  decline_reason: string | null;
  checking_note: string | null;
  fail_code: string | null;
  close_note: string | null;
  done_at: number | null;
  handled_at: number | null;
  outcome: string | null;
  apply_fail: string | null;
}

const COLUMNS =
  'id, customer_id, kind, status, created_at, updated_at, closed_at, package_id, package_name, price, method, payer, reference, subscription_id, reason, decided_by, decided_at, decline_reason, checking_note, fail_code, close_note, done_at, handled_at, outcome, apply_fail';

/** A request with its member, ready for a list or a panel. */
export interface RequestItem {
  id: string;
  kind: RequestKind;
  status: RequestStatus;
  createdAt: number;
  updatedAt: number;
  closedAt: number | null;
  customerId: string;
  name: string;
  anonymized: boolean;
  /** As the desk knows it (null when none). */
  phone: string | null;
  packageName: string | null;
  /** Piastres. */
  price: number | null;
  method: 'transfer' | 'wallet' | null;
  payer: string | null;
  reference: string | null;
  reason: string | null;
  declineReason: string | null;
  checkingNote: string | null;
  failCode: string | null;
  closeNote: string | null;
  /** `owner` or `desk:<staff id>`. */
  decidedBy: string | null;
  /** The date (UTC, `YYYY-MM-DD`) of another request with the same reference in the last 12 months. */
  referenceSeenOn: string | null;
  /** Accepted, and this desk has not applied it yet (or is retrying to report a failure). */
  applying: boolean;
}

export type RequestFilter = 'open' | 'closed';

interface Joined extends RawRequest {
  name: string | null;
  phone: string | null;
  anonymized_at: number | null;
  seen_on: number | null;
}

const OPEN = 'r.closed_at IS NULL';

function item(r: Joined): RequestItem {
  return {
    id: r.id,
    kind: r.kind,
    status: r.status,
    createdAt: r.created_at,
    updatedAt: r.updated_at,
    closedAt: r.closed_at,
    customerId: r.customer_id,
    name: r.name ?? '',
    anonymized: r.anonymized_at !== null,
    phone: r.anonymized_at !== null ? null : r.phone,
    packageName: r.package_name,
    price: r.price,
    method: r.method === 'wallet' ? 'wallet' : r.method === 'transfer' ? 'transfer' : null,
    payer: r.payer,
    reference: r.reference,
    reason: r.reason,
    declineReason: r.decline_reason,
    checkingNote: r.checking_note,
    failCode: r.fail_code ?? r.apply_fail,
    closeNote: r.close_note,
    decidedBy: r.decided_by,
    referenceSeenOn: r.seen_on === null ? null : new Date(r.seen_on).toISOString().slice(0, 10),
    applying: r.status === 'accepted',
  };
}

/** The open requests (oldest first) or the closed ones of the last 90 days (newest first), with the member's name and phone. */
export async function listRequests(store: Pick<DeskStore, 'read'>, filter: RequestFilter, now: number): Promise<RequestItem[]> {
  const where = filter === 'open' ? OPEN : 'r.closed_at IS NOT NULL AND r.closed_at >= ?';
  const order = filter === 'open' ? 'r.created_at, r.id' : 'r.closed_at DESC, r.id';
  const params = filter === 'open' ? [now - REFERENCE_WINDOW_MS] : [now - REFERENCE_WINDOW_MS, now - 90 * DAY_MS];
  const rows = await store.read<Joined>(
    `SELECT ${COLUMNS.split(', ').map((c) => `r.${c}`).join(', ')}, c.name AS name, c.phone AS phone, c.anonymized_at AS anonymized_at,
            (SELECT max(o.created_at) FROM member_requests o
              WHERE r.reference IS NOT NULL AND o.reference = r.reference AND o.id <> r.id AND o.created_at >= ?) AS seen_on
       FROM member_requests r LEFT JOIN customers c ON c.id = r.customer_id
      WHERE ${where} ORDER BY ${order} LIMIT 500`,
    params,
  );
  return rows.map(item);
}

/** How many requests wait for someone (the Today tile): everything not closed. */
export async function openRequestCount(store: Pick<DeskStore, 'read'>): Promise<number> {
  const rows = await store.read<{ n: number }>('SELECT count(*) AS n FROM member_requests WHERE closed_at IS NULL');
  return rows[0]?.n ?? 0;
}

// ---- deciding (online) ----

export type DecideFailure = 'offline' | 'already_decided' | 'not_open' | 'not_found' | 'bad_text' | 'not_active' | 'failed';

/** A short code the screen turns into a sentence. Never carries the member's text. */
export class RequestDecideError extends Error {
  readonly reason: DecideFailure;
  constructor(reason: DecideFailure) {
    super(reason);
    this.name = 'RequestDecideError';
    this.reason = reason;
  }
}

const MAX_TEXT = 200;

/**
 * Accept, decline or put a request on "checking". Staff need `requests` (or the owner PIN,
 * which sets `ownerApproved`); accepting a renewal also needs `subscribe`. Decline and
 * checking need a text of 1-200 characters, which the member sees. Needs internet:
 * the server decides under its own lock, so a lost race is `already_decided`.
 */
export async function decideRequest(
  deps: { store: DeskStore; api: Pick<DeskApi, 'requestDecide'> },
  actor: Actor,
  requestId: string,
  decision: RequestDecision,
  text?: unknown,
): Promise<void> {
  requirePermission(actor, 'requests');
  const rows = await deps.store.read<{ kind: RequestKind; status: RequestStatus }>('SELECT kind, status FROM member_requests WHERE id = ?', [requestId]);
  const row = rows[0];
  if (row === undefined) throw new DeskError('not_found');
  if (decision === 'accept' && row.kind === 'renew') requirePermission(actor, 'subscribe');
  const note = decision === 'accept' ? null : cleanText(text, MAX_TEXT, 'text', { required: true });
  try {
    await deps.api.requestDecide({ request_id: requestId, staff_id: actor.staff.id, decision, text: note });
  } catch (error: unknown) {
    if (!(error instanceof DeskApiError)) throw new RequestDecideError('failed');
    if (error.status === 0 || error.status >= 500) throw new RequestDecideError('offline');
    if (error.status === 404) throw new RequestDecideError('not_found');
    if (error.status === 403) throw new RequestDecideError('not_active');
    if (error.status === 409) throw new RequestDecideError(error.code === 'not_open' ? 'not_open' : 'already_decided');
    if (error.status === 400) throw new RequestDecideError('bad_text');
    throw new RequestDecideError('failed');
  }
}

// ---- applying ----

const FAIL_CODES_SET: ReadonlySet<string> = new Set<RequestFailCode>(['price_changed', 'package_unavailable', 'renewed_meanwhile', 'not_active', 'freeze_limit', 'customer_gone']);

/** What a freeze's `DeskError` means to the server. */
const FREEZE_FAILURES: Readonly<Record<string, RequestFailCode>> = {
  not_active: 'not_active',
  already_frozen: 'not_active',
  not_found: 'not_active',
  freeze_limit: 'freeze_limit',
};

/** Tells the server this desk could not apply [requestId]. Returns false when it could not be told (offline): it is tried again after the next pull. */
export async function reportFailed(api: Pick<DeskApi, 'requestFailed'>, requestId: string, code: RequestFailCode): Promise<boolean> {
  try {
    await api.requestFailed({ request_id: requestId, code });
    return true;
  } catch (error: unknown) {
    // The request is not accepted any more (the owner closed it, or it is already failed): nothing left to tell.
    return error instanceof DeskApiError && (error.status === 409 || error.status === 404);
  }
}

async function ownerActor(store: DeskStore): Promise<Actor | null> {
  const rows = await store.read<RawStaff>('SELECT id, name, role, permissions, active FROM desk_staff WHERE id = ?', [await ownerStaffId(store)]);
  const row = rows[0];
  return row === undefined ? null : { staff: parseStaff(row) };
}

/** A sale of this request, or a freeze that names it, is already here: nothing may be written twice. */
async function alreadyApplied(store: DeskStore, requestId: string): Promise<boolean> {
  const rows = await store.read<{ n: number }>(
    `SELECT (SELECT count(*) FROM subscriptions WHERE source = 'app' AND source_id = ?)
          + (SELECT count(*) FROM subscription_events WHERE request_id = ?) AS n`,
    [requestId, requestId],
  );
  return (rows[0]?.n ?? 0) > 0;
}

type Applied = 'applied' | RequestFailCode;

async function applyFreeze(ctx: DeskCtx, actor: Actor, request: RawRequest): Promise<Applied> {
  const customer = await getCustomer(ctx.store, request.customer_id);
  if (customer === null || !isLive(customer)) return 'customer_gone';
  if (request.subscription_id === null) return 'not_active';
  const owns = await ctx.store.read<{ n: number }>('SELECT count(*) AS n FROM subscriptions WHERE id = ? AND customer_id = ?', [request.subscription_id, request.customer_id]);
  if ((owns[0]?.n ?? 0) === 0) return 'not_active';
  try {
    await freeze(ctx, actor, request.subscription_id, request.reason, request.id);
    return 'applied';
  } catch (error: unknown) {
    if (error instanceof DeskError) return (Object.hasOwn(FREEZE_FAILURES, error.code) ? FREEZE_FAILURES[error.code] : undefined) ?? 'not_active';
    throw error;
  }
}

async function applyOne(ctx: DeskCtx, actor: Actor, request: RawRequest): Promise<Applied | 'already'> {
  if (await alreadyApplied(ctx.store, request.id)) return 'already';
  if (request.kind === 'freeze') return applyFreeze(ctx, actor, request);
  const sold = await sellSubscriptionFromRequest(ctx, actor, request);
  return sold.ok ? 'applied' : sold.code;
}

/**
 * Applies the accepted requests this desk has not handled, then retries the failure
 * reports that could not be sent. Returns how many rows were written (so the caller
 * pushes them). Never throws: a request that cannot be dealt with now (read-only desk,
 * a database error) stays as it is and is tried again after the next pull.
 */
export async function recordAcceptedRequests(ctx: DeskCtx, deps: { api?: Pick<DeskApi, 'requestFailed'> } = {}): Promise<number> {
  let written = 0;
  try {
    // Privacy: the local copy of a request that closed more than a year ago goes away.
    await ctx.store.purgeMemberRequests(ctx.clock() - KEEP_CLOSED_MS);
    const actor = (await ctx.store.isReadOnly()) ? null : await ownerActor(ctx.store);
    if (actor !== null) {
      const accepted = await ctx.store.read<RawRequest>(
        `SELECT ${COLUMNS} FROM member_requests WHERE status = 'accepted' AND handled_at IS NULL ORDER BY created_at, id LIMIT ?`,
        [BATCH],
      );
      for (const request of accepted) {
        try {
          const result = await applyOne(ctx, actor, request);
          if (result === 'applied') {
            written += 1;
          } else if (result === 'already') {
            await ctx.store.markMemberRequestHandled(request.id, 'already');
          } else {
            // One write: the mark. The server is told below, and again after each pull until it has it.
            await ctx.store.markMemberRequestHandled(request.id, 'failed', result);
          }
        } catch (error: unknown) {
          // Read-only (trial over): stop. Anything else: leave this one for the next pass.
          if (error instanceof DeskRuleError && error.code === 'read_only') break;
        }
      }
    }
    if (deps.api !== undefined) await retryReports(ctx.store, deps.api);
  } catch {
    // Never fails a sync run.
  }
  return written;
}

/** Failures this desk marked but the server still shows as accepted: tell it again. */
async function retryReports(store: DeskStore, api: Pick<DeskApi, 'requestFailed'>): Promise<void> {
  const rows = await store.read<{ id: string; apply_fail: string | null }>(
    "SELECT id, apply_fail FROM member_requests WHERE status = 'accepted' AND outcome = 'failed' AND apply_fail IS NOT NULL ORDER BY created_at, id LIMIT ?",
    [BATCH],
  );
  for (const row of rows) {
    if (row.apply_fail !== null && FAIL_CODES_SET.has(row.apply_fail)) await reportFailed(api, row.id, row.apply_fail as RequestFailCode);
  }
}
