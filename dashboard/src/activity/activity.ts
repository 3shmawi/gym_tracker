import type { SupabaseClient } from '@supabase/supabase-js';
import { isMissingTable } from '../core/failure';
import { failed, guard, unwrap, type Result } from '../core/result';
import { isGymId } from '../gyms/gyms';

// The gym's activity log (migration 0031, design docs/designs/gym_staff_roles.md,
// PR 3): who changed what, newest first. Only the owner can read it (RLS);
// nobody writes it from here. Rows hold ids and counts, never names: the page
// looks names up in the members list. Every row the server sends is parsed
// defensively (an unknown kind is skipped, details keep known keys only).

export const ACTIVITY_KINDS = [
  'member_added',
  'member_ended',
  'member_renamed',
  'member_permissions_changed',
  'member_role_changed',
  'staff_access_changed',
  'captain_invited',
  'captain_invite_resent',
  'captain_invite_revoked',
  'captain_invite_declined',
  'captain_joined',
  'plan_saved',
  'plan_template_applied',
  'template_created',
  'template_updated',
  'template_deleted',
  'exercise_pictures_saved',
  'exercise_video_set',
  'exercise_video_removed',
  'invite_created',
  'invite_revoked',
  'gym_settings_changed',
  'desk_pairing_created',
  'desk_revoked',
  'body_entry_added',
  'body_entry_edited',
  'body_entry_deleted',
] as const;
export type ActivityKind = (typeof ACTIVITY_KINDS)[number];

/** The "what" filter: kinds grouped the way an owner thinks about them. */
export type ActivityGroup = 'members' | 'staff' | 'plans' | 'templates' | 'exercises' | 'invites' | 'settings' | 'desk' | 'body';
export const ACTIVITY_GROUPS: readonly ActivityGroup[] = ['members', 'staff', 'plans', 'templates', 'exercises', 'invites', 'settings', 'desk', 'body'];

export const KIND_GROUPS: Readonly<Record<ActivityGroup, readonly ActivityKind[]>> = {
  members: ['member_added', 'member_ended', 'member_renamed', 'member_permissions_changed', 'member_role_changed'],
  staff: ['staff_access_changed', 'captain_invited', 'captain_invite_resent', 'captain_invite_revoked', 'captain_invite_declined', 'captain_joined'],
  plans: ['plan_saved', 'plan_template_applied'],
  templates: ['template_created', 'template_updated', 'template_deleted'],
  exercises: ['exercise_pictures_saved', 'exercise_video_set', 'exercise_video_removed'],
  invites: ['invite_created', 'invite_revoked'],
  settings: ['gym_settings_changed'],
  desk: ['desk_pairing_created', 'desk_revoked'],
  body: ['body_entry_added', 'body_entry_edited', 'body_entry_deleted'],
};

export const GYM_FIELDS = ['name', 'logo_path', 'history_after_end', 'brand_color'] as const;
export type GymField = (typeof GYM_FIELDS)[number];

export type ActivityRole = 'owner' | 'captain' | 'trainee';

/** The known keys of a row's details; anything else the server sent is dropped. */
export interface ActivityDetails {
  readonly role?: ActivityRole;
  readonly from?: ActivityRole;
  readonly to?: ActivityRole;
  readonly canEditTargets?: boolean;
  readonly canEditPlan?: boolean;
  readonly canBuildOwnPlan?: boolean;
  readonly permissions?: number;
  readonly allTrainees?: boolean;
  readonly traineesAdded?: number;
  readonly traineesRemoved?: number;
  readonly trainees?: number;
  readonly days?: number;
  readonly count?: number;
  readonly templateId?: string;
  readonly exerciseId?: string;
  readonly codeKind?: 'join' | 'recover';
  readonly fields?: readonly GymField[];
}

export interface ActivityRow {
  readonly id: number;
  readonly at: Date;
  readonly actorId: string | null;
  readonly actorRole: 'owner' | 'captain' | null;
  readonly kind: ActivityKind;
  readonly targetId: string | null;
  readonly details: ActivityDetails;
  /** The timestamp as the server wrote it (microseconds): the next page starts after it. */
  readonly cursor: ActivityCursor;
}

export interface ActivityCursor {
  readonly at: string;
  readonly id: number;
}

export interface ActivityPage {
  readonly rows: readonly ActivityRow[];
  readonly more: boolean;
  /** Where the next page starts (the last row the server sent, even one that was skipped); null when there is no more. */
  readonly next: ActivityCursor | null;
}

export interface ActivityQuery {
  readonly before?: ActivityCursor;
  /** The actor's membership id. */
  readonly actor?: string;
  /** The target's membership id. */
  readonly target?: string;
  readonly kinds?: readonly ActivityKind[];
  readonly from?: Date;
  readonly to?: Date;
}

export const PAGE_SIZE = 50;

const COLUMNS = 'id, at, actor_membership_id, actor_role, kind, target_membership_id, details';
const KIND_SET: ReadonlySet<string> = new Set(ACTIVITY_KINDS);
const FIELD_SET: ReadonlySet<string> = new Set(GYM_FIELDS);
const ISO = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z|[+-]\d{2}(?::?\d{2})?)$/;
const EXERCISE_ID = /^(?:[a-z][a-z0-9_]*|ex-[a-z0-9]{1,20}(?:-[0-9]{1,4})?)$/;

export const isActivityKind = (value: unknown): value is ActivityKind => typeof value === 'string' && KIND_SET.has(value);

const asRecord = (value: unknown): Record<string, unknown> => (typeof value === 'object' && value !== null && !Array.isArray(value) ? (value as Record<string, unknown>) : {});
const uuid = (value: unknown): string | null => (typeof value === 'string' && isGymId(value) ? value : null);
const count = (value: unknown): number | undefined => (typeof value === 'number' && Number.isInteger(value) && value >= 0 && value <= 1_000_000 ? value : undefined);
const flag = (value: unknown): boolean | undefined => (typeof value === 'boolean' ? value : undefined);
const role = (value: unknown): ActivityRole | undefined => (value === 'owner' || value === 'captain' || value === 'trainee' ? value : undefined);

/** Keeps only the keys we know, each with the right type. */
export function parseDetails(raw: unknown): ActivityDetails {
  const d = asRecord(raw);
  const out: { -readonly [K in keyof ActivityDetails]: ActivityDetails[K] } = {};
  const set = <K extends keyof ActivityDetails>(key: K, value: ActivityDetails[K] | undefined) => {
    if (value !== undefined) out[key] = value;
  };
  set('role', role(d.role));
  set('from', role(d.from));
  set('to', role(d.to));
  set('canEditTargets', flag(d.can_edit_targets));
  set('canEditPlan', flag(d.can_edit_plan));
  set('canBuildOwnPlan', flag(d.can_build_own_plan));
  set('permissions', count(d.permissions));
  set('allTrainees', flag(d.all_trainees));
  set('traineesAdded', count(d.trainees_added));
  set('traineesRemoved', count(d.trainees_removed));
  set('trainees', count(d.trainees));
  set('days', count(d.days));
  set('count', count(d.count));
  set('templateId', uuid(d.template_id) ?? undefined);
  set('exerciseId', typeof d.exercise_id === 'string' && d.exercise_id.length <= 64 && EXERCISE_ID.test(d.exercise_id) ? d.exercise_id : undefined);
  set('codeKind', d.kind === 'join' || d.kind === 'recover' ? d.kind : undefined);
  if (Array.isArray(d.fields)) {
    const fields = (d.fields as unknown[]).filter((f): f is GymField => typeof f === 'string' && FIELD_SET.has(f));
    set('fields', [...new Set(fields)]);
  }
  return out;
}

/** One row from the server; null for anything that does not parse (the row is skipped). */
export function toActivityRow(raw: unknown): ActivityRow | null {
  const row = asRecord(raw);
  const { id, at, kind } = row;
  if (typeof id !== 'number' || !Number.isInteger(id) || id < 0 || typeof at !== 'string' || !ISO.test(at) || !isActivityKind(kind)) return null;
  const when = new Date(at);
  if (Number.isNaN(when.getTime())) return null;
  const actorRole = row.actor_role === 'owner' || row.actor_role === 'captain' ? row.actor_role : null;
  return {
    id,
    at: when,
    actorId: uuid(row.actor_membership_id),
    actorRole,
    kind,
    targetId: uuid(row.target_membership_id),
    details: parseDetails(row.details),
    cursor: { at, id },
  };
}

/** The keyset filter for "older than this row". Built only from a parsed timestamp and integer. */
export function beforeFilter(cursor: ActivityCursor): string | null {
  if (typeof cursor.at !== 'string' || !ISO.test(cursor.at) || Number.isNaN(new Date(cursor.at).getTime())) return null;
  if (typeof cursor.id !== 'number' || !Number.isInteger(cursor.id) || cursor.id < 0) return null;
  // The timestamp matched ISO above, so it holds no comma or parenthesis; a "+" in an offset is URL-encoded by the client library.
  return `at.lt.${cursor.at},and(at.eq.${cursor.at},id.lt.${String(cursor.id)})`;
}

/** The table is not there yet: PostgREST PGRST205 / PGRST200, Postgres 42P01. */
export function isMissingActivity(error: unknown): boolean {
  return isMissingTable(error) || (error as { code?: unknown } | null)?.code === 'PGRST200';
}

export class ActivityRepository {
  constructor(private readonly supabase: SupabaseClient) {}

  /**
   * One page, newest first (by time, then id). `more` says another page
   * exists. Null when the server has no activity table yet. Ids, kinds and
   * dates are checked here; a bad one is refused before any request.
   */
  async page(gymId: string, options: ActivityQuery = {}): Promise<Result<ActivityPage | null>> {
    if (!isGymId(gymId)) return failed({ kind: 'not_found' });
    if ((options.actor !== undefined && !isGymId(options.actor)) || (options.target !== undefined && !isGymId(options.target))) return failed({ kind: 'invalid' });
    if (options.kinds?.some((k) => !isActivityKind(k))) return failed({ kind: 'invalid' });
    const before = options.before ? beforeFilter(options.before) : undefined;
    if (before === null) return failed({ kind: 'invalid' });
    if ((options.from && Number.isNaN(options.from.getTime())) || (options.to && Number.isNaN(options.to.getTime()))) return failed({ kind: 'invalid' });

    return guard(async () => {
      let query = this.supabase.from('gym_activity').select(COLUMNS).eq('gym_id', gymId);
      if (options.actor) query = query.eq('actor_membership_id', options.actor);
      if (options.target) query = query.eq('target_membership_id', options.target);
      if (options.kinds && options.kinds.length > 0) query = query.in('kind', [...new Set(options.kinds)]);
      if (options.from) query = query.gte('at', options.from.toISOString());
      if (options.to) query = query.lte('at', options.to.toISOString());
      if (before) query = query.or(before);
      const response = await query
        .order('at', { ascending: false })
        .order('id', { ascending: false })
        .limit(PAGE_SIZE + 1)
        .overrideTypes<unknown[], { merge: false }>();
      const error: unknown = response.error;
      if (error && isMissingActivity(error)) return null;
      const data = unwrap(response);
      const all: unknown[] = Array.isArray(data) ? data : [];
      const shown = all.slice(0, PAGE_SIZE);
      const rows = shown.flatMap((row) => {
        const parsed = toActivityRow(row);
        return parsed ? [parsed] : [];
      });
      const more = all.length > PAGE_SIZE;
      const last = asRecord(shown[shown.length - 1]);
      const next = more && typeof last.at === 'string' && typeof last.id === 'number' && beforeFilter({ at: last.at, id: last.id }) ? { at: last.at, id: last.id } : null;
      return { rows, more: more && next !== null, next };
    });
  }
}
