import type { SupabaseClient } from '@supabase/supabase-js';
import { CodedError, isMissingFunction } from '../core/failure';
import { failed, guard, unwrap, type Result } from '../core/result';
import { cleanName, normalizeEmail } from '../core/text';
import { isGymId } from '../gyms/gyms';
import { sorted, type Permission } from '../gyms/permissions';
import { NAME_MAX, validName } from './members';

// Captain email invites (migration 0030, design docs/designs/gym_staff_roles.md,
// PR 2). Every rule lives in the RPCs; this file only asks and parses.
// - owner: invite_captain, captain_invites, resend_captain_invite, revoke_captain_invite;
// - the invitee (a confirmed, permanent email session): my_captain_invites, answer_captain_invite, and
//   answer_owner_invite to accept with the terms (migration 0077).
// The email never leaves the owner's list and the invitee's own message; it is
// never logged. A row the server sends that doesn't parse is dropped.

/** An invite the owner sent (captain_invites). */
export interface CaptainInvite {
  readonly membershipId: string;
  readonly email: string;
  readonly sentAt: Date;
  readonly expiresAt: Date;
}

/** An invite addressed to the signed-in person (my_captain_invites). */
export interface MyCaptainInvite {
  readonly membershipId: string;
  readonly gymId: string;
  readonly gymName: string;
  /** The inviter's name in that gym, or null when unknown. */
  readonly inviterName: string | null;
  readonly expiresAt: Date;
  /**
   * `coach`: Azm invited the person to run their own coaching space
   * (migration 0054); `owner`: to run a gym (0077). A missing or unknown kind
   * is `captain`.
   */
  readonly kind: 'captain' | 'coach' | 'owner';
  /** The terms version the person accepts with an owner or coach invite; null on a captain's and on an older server. */
  readonly terms: string | null;
}

const asRecord = (value: unknown): Record<string, unknown> => (typeof value === 'object' && value !== null ? (value as Record<string, unknown>) : {});

const uuid = (value: unknown): string | null => (typeof value === 'string' && isGymId(value) ? value : null);

function when(value: unknown): Date | null {
  if (typeof value !== 'string') return null;
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? null : date;
}

export function toCaptainInvite(raw: unknown): CaptainInvite | null {
  const row = asRecord(raw);
  const membershipId = uuid(row.membership_id);
  const email = typeof row.email === 'string' ? normalizeEmail(row.email) : null;
  const sentAt = when(row.sent_at);
  const expiresAt = when(row.expires_at);
  return membershipId && email && sentAt && expiresAt ? { membershipId, email, sentAt, expiresAt } : null;
}

export function toMyCaptainInvite(raw: unknown): MyCaptainInvite | null {
  const row = asRecord(raw);
  const membershipId = uuid(row.membership_id);
  const gymId = uuid(row.gym_id);
  const gymName = cleanName(row.gym_name);
  const expiresAt = when(row.expires_at);
  if (!membershipId || !gymId || gymName === '' || !expiresAt) return null;
  const inviter = cleanName(row.inviter_name);
  const kind = row.kind === 'coach' || row.kind === 'owner' ? row.kind : 'captain';
  const terms = kind !== 'captain' && typeof row.terms === 'string' && row.terms !== '' ? row.terms : null;
  return { membershipId, gymId, gymName, inviterName: inviter === '' ? null : inviter, expiresAt, kind, terms };
}

function rows(data: unknown): unknown[] {
  return Array.isArray(data) ? (data as unknown[]) : [];
}

export class CaptainInvitesRepository {
  constructor(private readonly supabase: SupabaseClient) {}

  /**
   * Owner: invite a captain. Returns the new membership id. The trainees are
   * the captain's list when `allTrainees` is false (the server ignores them
   * otherwise).
   */
  async invite(gymId: string, rawName: string, rawEmail: string, permissions: ReadonlySet<Permission>, allTrainees: boolean, trainees: readonly string[]): Promise<Result<string>> {
    if (!isGymId(gymId) || trainees.some((id) => !isGymId(id))) return failed({ kind: 'invalid' });
    const name = validName(rawName);
    if (!name || Array.from(name).length > NAME_MAX) return failed({ kind: 'invalid' });
    const email = normalizeEmail(rawEmail);
    if (!email) return failed({ kind: 'invalid_email' });
    return guard(async () => {
      const data: unknown = unwrap(
        await this.supabase.rpc('invite_captain', {
          p_gym: gymId,
          p_name: name,
          p_email: email,
          p_permissions: sorted(permissions),
          p_all_trainees: allTrainees,
          p_trainees: allTrainees ? [] : [...new Set(trainees)],
        }),
      );
      const id = uuid(data);
      if (!id) throw new CodedError('XX000', 'bad_invite_response');
      return id;
    });
  }

  /** Owner: the gym's pending email invites, newest first; null when the server has no such function yet. */
  async list(gymId: string): Promise<Result<readonly CaptainInvite[] | null>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    return guard(async () => {
      const response = await this.supabase.rpc('captain_invites', { p_gym: gymId });
      const error: unknown = response.error;
      if (error) {
        if (isMissingFunction(error)) return null;
        // Supabase errors are plain objects; toFailure() reads their code/status.
        // eslint-disable-next-line @typescript-eslint/only-throw-error
        throw error;
      }
      return rows(response.data as unknown).flatMap((row) => {
        const invite = toCaptainInvite(row);
        return invite ? [invite] : [];
      });
    });
  }

  /** Owner: another 7 days. Returns the new expiry. */
  async resend(membershipId: string): Promise<Result<Date>> {
    if (!isGymId(membershipId)) return failed({ kind: 'invalid' });
    return guard(async () => {
      const data: unknown = unwrap(await this.supabase.rpc('resend_captain_invite', { p_membership: membershipId }));
      const expires = when(data);
      if (!expires) throw new CodedError('XX000', 'bad_resend_response');
      return expires;
    });
  }

  /** Owner: ends a pending captain (with an invite, or an old one added with a code). */
  async revoke(membershipId: string): Promise<Result<void>> {
    if (!isGymId(membershipId)) return failed({ kind: 'invalid' });
    return guard(async () => {
      unwrap(await this.supabase.rpc('revoke_captain_invite', { p_membership: membershipId }));
    });
  }

  /** The signed-in person's invites. A server without the function has none. */
  async mine(): Promise<Result<readonly MyCaptainInvite[]>> {
    return guard(async () => {
      const response = await this.supabase.rpc('my_captain_invites');
      const error: unknown = response.error;
      if (error) {
        if (isMissingFunction(error)) return [];
        // Supabase errors are plain objects; toFailure() reads their code/status.
        // eslint-disable-next-line @typescript-eslint/only-throw-error
        throw error;
      }
      return rows(response.data as unknown).flatMap((row) => {
        const invite = toMyCaptainInvite(row);
        return invite ? [invite] : [];
      });
    });
  }

  /** Accept or decline one invite. `terms`: the version ticked on an accept. */
  async answer(membershipId: string, accept: boolean, terms: string | null = null): Promise<Result<void>> {
    if (!isGymId(membershipId)) return failed({ kind: 'invalid' });
    return guard(async () => {
      unwrap(
        accept && terms !== null
          ? await this.supabase.rpc('answer_owner_invite', { p_membership: membershipId, p_terms: terms })
          : await this.supabase.rpc('answer_captain_invite', { p_membership: membershipId, p_accept: accept }),
      );
    });
  }
}
