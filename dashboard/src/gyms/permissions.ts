// What a captain may do (migration 0028, design docs/designs/gym_staff_roles.md).
// The database decides; this file only parses what it said and mirrors the
// rules so the UI offers what will work and hides what will not (a missing
// permission is "not found", never an error page).

export type Permission = 'templates_exercises' | 'members_view' | 'members_plans' | 'members_manage';

/** In the order they are listed and stored. */
export const PERMISSIONS: readonly Permission[] = ['templates_exercises', 'members_view', 'members_plans', 'members_manage'];

const KNOWN: ReadonlySet<string> = new Set(PERMISSIONS);

/** members_plans and members_manage include members_view (the table's check). */
const NEEDS_VIEW: readonly Permission[] = ['members_plans', 'members_manage'];

export const isPermission = (value: unknown): value is Permission => typeof value === 'string' && KNOWN.has(value);

/** The server's order, no duplicates, nothing unknown. */
export function sorted(set: ReadonlySet<Permission>): Permission[] {
  return PERMISSIONS.filter((p) => set.has(p));
}

/** Adds what a permission implies (plans or manage -> view). */
export function withImplied(set: ReadonlySet<Permission>): ReadonlySet<Permission> {
  const next = new Set(set);
  if (NEEDS_VIEW.some((p) => next.has(p))) next.add('members_view');
  return next;
}

/** Turns one permission on or off, keeping the implications (off for view also turns off plans and manage). */
export function toggled(set: ReadonlySet<Permission>, permission: Permission, on: boolean): ReadonlySet<Permission> {
  const next = new Set(set);
  if (on) next.add(permission);
  else {
    next.delete(permission);
    if (permission === 'members_view') for (const p of NEEDS_VIEW) next.delete(p);
  }
  return withImplied(next);
}

/** What the database sent (a text[] or anything): only known values, with the implications. */
export function parsePermissions(raw: unknown): ReadonlySet<Permission> {
  if (!Array.isArray(raw)) return new Set();
  return withImplied(new Set((raw as unknown[]).filter(isPermission)));
}

export const ALL_PERMISSIONS: ReadonlySet<Permission> = new Set(PERMISSIONS);
/** Preset "Plans & exercises only": templates, exercises, and trainees' plans (no adding or ending members). */
export const PLANS_AND_EXERCISES: ReadonlySet<Permission> = new Set<Permission>(['templates_exercises', 'members_view', 'members_plans']);

export type Preset = 'plans_exercises' | 'full' | 'custom';

export function presetOf(set: ReadonlySet<Permission>): Preset {
  const same = (other: ReadonlySet<Permission>) => other.size === set.size && [...other].every((p) => set.has(p));
  if (same(ALL_PERMISSIONS)) return 'full';
  if (same(PLANS_AND_EXERCISES)) return 'plans_exercises';
  return 'custom';
}

/** What the signed-in person may do in a gym (owner: everything). */
export interface Access {
  readonly role: 'owner' | 'captain';
  readonly permissions: ReadonlySet<Permission>;
}

export const can = (gym: Access, permission: Permission): boolean => gym.role === 'owner' || gym.permissions.has(permission);

/**
 * May the person do this about a member with this role? Owners: anyone.
 * Captains: only trainees (the rows the database shows them are already the
 * ones in their scope). Mirrors private.can_for.
 */
export const canFor = (gym: Access, permission: Permission, targetRole: 'owner' | 'captain' | 'trainee'): boolean =>
  gym.role === 'owner' || (targetRole === 'trainee' && gym.permissions.has(permission));

/** Where the person lands: Members, else Exercises, else the "no access yet" page. */
export type Landing = 'members' | 'exercises' | 'none';

export function landingOf(gym: Access): Landing {
  if (can(gym, 'members_view')) return 'members';
  if (can(gym, 'templates_exercises')) return 'exercises';
  return 'none';
}

/** Templates are listed for anyone who may change them or apply them. */
export const canSeeTemplates = (gym: Access): boolean => can(gym, 'templates_exercises') || can(gym, 'members_plans');
