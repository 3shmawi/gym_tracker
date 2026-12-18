import type { SupabaseClient } from '@supabase/supabase-js';
import { guard, unwrap, type Result } from '../core/result';
import { cleanName } from '../core/text';
import { parseBrandColor } from './brandColor';
import { ALL_PERMISSIONS, parsePermissions, type Permission } from './permissions';

export type ManagerRole = 'owner' | 'captain';

export interface ManagedGym {
  readonly id: string;
  readonly name: string;
  readonly role: ManagerRole;
  /** What this person may do (owner: all four; a captain: staff_permissions, migration 0028). */
  readonly permissions: ReadonlySet<Permission>;
  /** A captain's scope: every trainee (true) or only the ones on their list. Owners: true. */
  readonly allTrainees: boolean;
  /** Storage path in bucket gym-logos (<gym_id>/logo.png|jpg|jpeg), or null. */
  readonly logoPath: string | null;
  /** What a member who leaves can still read of this gym's history (gyms.history_after_end). */
  readonly historyAfterEnd: 'readable' | 'locked';
  /** The colour the owner chose for the app (`#rrggbb`), or null for Azm's colours (gyms.brand_color, migration 0021). */
  readonly brandColor: string | null;
  /** `coach`: an online coaching space (migration 0054): clients, no desk. Anything the server says that is not `coach` is a normal gym. */
  readonly kind: GymKind;
  /** Members that are active or waiting to join. */
  readonly memberCount: number;
}

export type GymKind = 'gym' | 'coach';

/** Only the exact value `coach` makes a coaching space; a missing or unknown kind is a gym. */
export const parseKind = (value: unknown): GymKind => (value === 'coach' ? 'coach' : 'gym');

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

/** Same shape as the gyms.logo_path check (migration 0005). */
export const LOGO_PATH = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\/logo\.(png|jpe?g)$/;

export function isGymId(value: string): boolean {
  return UUID.test(value);
}

/**
 * The gyms the signed-in person runs. RLS decides (migration 0005):
 * - people: "read own person";
 * - memberships: "read own memberships" (status active, role owner|captain),
 *   with staff_permissions and all_trainees (0028; before it, a captain has all four);
 * - gyms: "members read their gyms" (deleted gyms come back as null);
 * - member counts: "staff read gym memberships" (a captain counts the staff and the trainees they may view).
 */
export class GymsRepository {
  constructor(private readonly supabase: SupabaseClient) {}

  /** The person's staff memberships with their permissions; the old select when the columns are not there yet. */
  private async rows(personId: string): Promise<MembershipRow[] | null> {
    const ask = (columns: string) =>
      this.supabase
        .from('memberships')
        .select(columns)
        .eq('person_id', personId)
        .eq('status', 'active')
        .in('role', ['owner', 'captain'])
        .overrideTypes<MembershipRow[], { merge: false }>();
    const gym = 'gym:gyms(id, name, logo_path, history_after_end, brand_color)';
    // The newest columns first; each missing column (the server is older than this page) falls back to the select before it.
    const first = await ask(`role, staff_permissions, all_trainees, gym:gyms(id, name, logo_path, history_after_end, brand_color, kind)`);
    if (!first.error || !isMissingColumn(first.error)) return unwrap(first);
    const second = await ask(`role, staff_permissions, all_trainees, ${gym}`);
    if (!second.error || !isMissingColumn(second.error)) return unwrap(second);
    return unwrap(await ask(`role, ${gym}`));
  }

  async managedGyms(userId: string): Promise<Result<ManagedGym[]>> {
    return guard(async () => {
      const person = unwrap(
        await this.supabase.from('people').select('id').eq('auth_user_id', userId).maybeSingle<{ id: string }>(),
      );
      if (!person) return [];

      const rows = await this.rows(person.id);

      const gyms = (rows ?? []).flatMap((row): Omit<ManagedGym, 'memberCount'>[] => {
        const gym = Array.isArray(row.gym) ? row.gym[0] : row.gym;
        const role = row.role;
        if (!gym || !isGymId(gym.id) || (role !== 'owner' && role !== 'captain')) return [];
        const logoPath = typeof gym.logo_path === 'string' && LOGO_PATH.test(gym.logo_path) && gym.logo_path.startsWith(`${gym.id}/`) ? gym.logo_path : null;
        const historyAfterEnd = gym.history_after_end === 'locked' ? 'locked' : 'readable';
        const staff = staffOf(role, row);
        return [{ id: gym.id, name: cleanName(gym.name), role, ...staff, logoPath, historyAfterEnd, brandColor: parseBrandColor(gym.brand_color), kind: parseKind(gym.kind) }];
      });

      const counted = await Promise.all(
        gyms.map(async (gym) => {
          const { count, error } = await this.supabase
            .from('memberships')
            .select('id', { count: 'exact', head: true })
            .eq('gym_id', gym.id)
            .neq('status', 'ended');
          if (error) throw error;
          return { ...gym, memberCount: count ?? 0 };
        }),
      );
      return counted.sort((a, b) => a.name.localeCompare(b.name));
    });
  }
}

/** Owners have everything. A captain's columns may be missing (before migration 0028): then all four. */
export function staffOf(role: ManagerRole, row: { staff_permissions?: unknown; all_trainees?: unknown }): { permissions: ReadonlySet<Permission>; allTrainees: boolean } {
  if (role === 'owner') return { permissions: ALL_PERMISSIONS, allTrainees: true };
  if (!('staff_permissions' in row) || row.staff_permissions === undefined) return { permissions: ALL_PERMISSIONS, allTrainees: true };
  // A column that is there but not a list (or null) grants nothing: never more than the database said.
  return { permissions: parsePermissions(row.staff_permissions), allTrainees: row.all_trainees === true };
}

/** The server does not know the new columns yet (deploy race: Cloudflare and Supabase deploy separately). */
export function isMissingColumn(error: unknown): boolean {
  const code = (error as { code?: unknown } | null)?.code;
  return code === '42703' || code === 'PGRST204';
}

interface MembershipRow {
  role: string;
  staff_permissions?: unknown;
  all_trainees?: unknown;
  gym: GymRow | GymRow[] | null;
}

interface GymRow {
  id: string;
  name: unknown;
  logo_path?: unknown;
  history_after_end?: unknown;
  brand_color?: unknown;
  kind?: unknown;
}
