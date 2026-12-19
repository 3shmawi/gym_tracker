import type { SupabaseClient } from '@supabase/supabase-js';
import { CodedError } from '../core/failure';
import { failed, guard, unwrap, type Result } from '../core/result';
import { cleanName } from '../core/text';
import { isGymId } from '../gyms/gyms';
import { COACH_CODE_RE } from '../invites/qr';

// Online coaching, the coach's side (migration 0054, design docs/designs/online_coaching.md §6.1).
// Every rule lives in the RPCs; this file only asks and parses. A row the server sends that
// doesn't parse is dropped. Phones and link codes are never logged and never put in an error.

/** The refusals the server answers inside `{ ok: false, error }`; anything else is `unknown`. */
export type CoachingError = 'forbidden' | 'not_found' | 'already_decided' | 'client_limit' | 'already_member' | 'rate_limited' | 'bad_phone' | 'unknown';

const ERRORS: ReadonlySet<string> = new Set<CoachingError>(['forbidden', 'not_found', 'already_decided', 'client_limit', 'already_member', 'rate_limited', 'bad_phone']);

/** What a coaching write answers: the value, or the server's reason it said no (not a failure of the page). */
export type CoachingAnswer<T = undefined> = { readonly ok: true; readonly value: T } | { readonly ok: false; readonly error: CoachingError };

/** A person asking to join (coach_join_requests_list). */
export interface JoinRequest {
  readonly id: string;
  readonly name: string;
  readonly createdAt: Date;
}

/** The live link, never its code (coach_link_status). */
export interface LinkStatus {
  readonly hasLink: boolean;
  readonly paused: boolean;
  readonly createdAt: Date | null;
}

/** A client (coach_clients): active, or waiting to join. */
export interface CoachClient {
  readonly membershipId: string;
  readonly name: string;
  readonly status: 'active' | 'pending';
  readonly joinedAt: Date | null;
  /** The phone the coach saved, or null. Never logged. */
  readonly phone: string | null;
  readonly sharesSolo: boolean;
  readonly lastWorkoutAt: Date | null;
  readonly hasPlan: boolean;
}

/** Names are cut to this many code points (the server allows 40). */
const NAME_CAP = 80;
/** The server refuses a phone longer than this (set_client_phone). */
export const PHONE_MAX = 64;

const asRecord = (value: unknown): Record<string, unknown> => (typeof value === 'object' && value !== null && !Array.isArray(value) ? (value as Record<string, unknown>) : {});

const uuid = (value: unknown): string | null => (typeof value === 'string' && isGymId(value) ? value : null);

function when(value: unknown): Date | null {
  if (typeof value !== 'string' || value.length > 40) return null;
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? null : date;
}

function nameOf(value: unknown): string {
  return Array.from(cleanName(value)).slice(0, NAME_CAP).join('');
}

function rows(data: unknown): unknown[] {
  return Array.isArray(data) ? (data as unknown[]) : [];
}

export function toJoinRequest(raw: unknown): JoinRequest | null {
  const row = asRecord(raw);
  const id = uuid(row.id);
  const name = nameOf(row.display_name);
  const createdAt = when(row.created_at);
  return id && name !== '' && createdAt ? { id, name, createdAt } : null;
}

export function toCoachClient(raw: unknown): CoachClient | null {
  const row = asRecord(raw);
  const membershipId = uuid(row.membership_id);
  const name = nameOf(row.display_name);
  const status = row.status === 'active' || row.status === 'pending' ? row.status : null;
  if (!membershipId || name === '' || !status) return null;
  const phone = typeof row.contact_phone === 'string' ? cleanName(row.contact_phone) : '';
  return {
    membershipId,
    name,
    status,
    joinedAt: when(row.joined_at),
    phone: phone !== '' && phone.length <= PHONE_MAX ? phone : null,
    sharesSolo: row.shares_solo === true,
    lastWorkoutAt: when(row.last_workout_at),
    hasPlan: row.has_plan === true,
  };
}

export function toLinkStatus(raw: unknown): LinkStatus | null {
  const row = asRecord(raw);
  if (row.ok !== true || typeof row.has_link !== 'boolean') return null;
  const createdAt = when(row.created_at);
  return { hasLink: row.has_link, paused: row.paused === true, createdAt: row.has_link ? createdAt : null };
}

/** `{ ok: true }` or `{ ok: false, error }` with a known reason; anything else is not an answer at all. */
function answerOf(raw: unknown): { readonly ok: true; readonly body: Record<string, unknown> } | { readonly ok: false; readonly error: CoachingError } {
  const body = asRecord(raw);
  if (body.ok === true) return { ok: true, body };
  if (body.ok === false) return { ok: false, error: typeof body.error === 'string' && ERRORS.has(body.error) ? (body.error as CoachingError) : 'unknown' };
  throw new CodedError('XX000', 'bad_coaching_response');
}

function plain(raw: unknown): CoachingAnswer {
  const a = answerOf(raw);
  return a.ok ? { ok: true, value: undefined } : a;
}

export class CoachingRepository {
  constructor(private readonly supabase: SupabaseClient) {}

  /** The open join requests, oldest first (at most 100). */
  async requests(gymId: string): Promise<Result<readonly JoinRequest[]>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    return guard(async () => {
      const data: unknown = unwrap(await this.supabase.rpc('coach_join_requests_list', { p_gym: gymId }));
      return rows(data).flatMap((row) => {
        const request = toJoinRequest(row);
        return request ? [request] : [];
      });
    });
  }

  /** Accept or decline one request. `client_limit`, `already_member` and `already_decided` are answers, not failures. */
  async decide(requestId: string, accept: boolean): Promise<Result<CoachingAnswer>> {
    if (!isGymId(requestId)) return failed({ kind: 'invalid' });
    return guard(async () => {
      const answer = plain(unwrap(await this.supabase.rpc('coach_join_request_decide', { p_request: requestId, p_accept: accept })));
      if (accept && answer.ok) this.notifyAccepted(requestId);
      return answer;
    });
  }

  /**
   * Asks the `notify_members` function to send the "Coach <name> accepted you" push. Fire and forget:
   * the acceptance is already saved and the `admin_push` sweep sends it anyway, so a failure here
   * (offline, function not deployed, push not set up) never reaches the coach.
   */
  private notifyAccepted(requestId: string): void {
    try {
      void Promise.resolve(this.supabase.functions.invoke('notify_members', { body: { coach_request_id: requestId } })).catch(() => undefined);
    } catch {
      // Nothing to do: see above.
    }
  }

  /** Makes a new link (the old one stops). The 8-character code comes back once. */
  async createLink(gymId: string): Promise<Result<CoachingAnswer<string>>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    return guard(async () => {
      const a = answerOf(unwrap(await this.supabase.rpc('create_coach_link', { p_gym: gymId })));
      if (!a.ok) return a;
      const code = a.body.code;
      if (typeof code !== 'string' || !COACH_CODE_RE.test(code)) throw new CodedError('XX000', 'bad_coaching_response');
      return { ok: true, value: code } as const;
    });
  }

  async pauseLink(gymId: string, paused: boolean): Promise<Result<CoachingAnswer>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    return guard(async () => plain(unwrap(await this.supabase.rpc('pause_coach_link', { p_gym: gymId, p_paused: paused }))));
  }

  /** Whether there is a live link and whether it is paused. Never the code. */
  async linkStatus(gymId: string): Promise<Result<LinkStatus>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    return guard(async () => {
      const status = toLinkStatus(unwrap(await this.supabase.rpc('coach_link_status', { p_gym: gymId })));
      if (!status) throw new CodedError('XX000', 'bad_coaching_response');
      return status;
    });
  }

  /** Active and waiting clients, with their phone, sharing, last workout and plan. */
  async clients(gymId: string): Promise<Result<readonly CoachClient[]>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    return guard(async () => {
      const data: unknown = unwrap(await this.supabase.rpc('coach_clients', { p_gym: gymId }));
      return rows(data).flatMap((row) => {
        const client = toCoachClient(row);
        return client ? [client] : [];
      });
    });
  }

  /** Saves a client's phone; an empty text clears it. The server checks the number again. */
  async setPhone(membershipId: string, phone: string): Promise<Result<CoachingAnswer>> {
    if (!isGymId(membershipId)) return failed({ kind: 'invalid' });
    const text = phone.trim();
    if (text.length > PHONE_MAX) return { ok: true, value: { ok: false, error: 'bad_phone' } };
    return guard(async () => plain(unwrap(await this.supabase.rpc('set_client_phone', { p_membership: membershipId, p_phone: text }))));
  }

  /** Ends the coaching: every client, the link and the waiting requests. Returns how many clients ended. */
  async close(gymId: string): Promise<Result<CoachingAnswer<number>>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    return guard(async () => {
      const a = answerOf(unwrap(await this.supabase.rpc('close_coaching', { p_gym: gymId })));
      if (!a.ok) return a;
      const ended = a.body.ended;
      return { ok: true, value: typeof ended === 'number' && Number.isInteger(ended) && ended >= 0 ? ended : 0 } as const;
    });
  }
}
