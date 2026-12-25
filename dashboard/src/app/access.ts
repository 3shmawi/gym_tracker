import { canSeeTemplates, can, canReports, landingOf, type Access } from '../gyms/permissions';
import type { GymKind } from '../gyms/gyms';
import type { Route } from './router';

/** What the person may do in a gym, and what kind of gym it is (absent = a normal gym). */
export type GymAccess = Access & { readonly kind?: GymKind };

/** Pages that need a front desk, money or member requests: a coaching space has none of them. */
const DESK_ONLY: ReadonlySet<Route['name']> = new Set<Route['name']>(['desk', 'today', 'followup', 'alerts', 'money', 'requests', 'announcements']);

/**
 * May this person open this page of a gym? A page they may not open is "not
 * found" (the same page as a wrong address), never an error. Mirrors the
 * database (migration 0028); the database still decides every read and write.
 */
export function routeAllowed(route: Route, gym: GymAccess): boolean {
  const coach = gym.kind === 'coach';
  // A coaching space (migration 0054) has no desk, no money, no member requests and no captains.
  if (coach && DESK_ONLY.has(route.name)) return false;
  if (coach && route.name === 'add_members' && route.role === 'captain') return false;
  switch (route.name) {
    // The weekly "who didn't train" page and the meal templates (N2c; the build switch is checked where the page is
    // opened): the coach (owner) of a coaching space only.
    case 'coach_week':
    case 'meal_templates':
      return coach && gym.role === 'owner';
    case 'members':
    case 'member':
    case 'member_plan':
      return can(gym, 'members_view');
    case 'add_members':
      // Adding a captain is owner only; the page itself says so, to a captain who opens it.
      return can(gym, 'members_manage');
    case 'exercises':
    case 'exerciseSections':
    case 'exercise':
      return can(gym, 'templates_exercises');
    case 'templates':
      return canSeeTemplates(gym);
    case 'activity':
      // Who changed what: the owner only (RLS on gym_activity says the same).
      return gym.role === 'owner';
    case 'desk':
      // The front desk PC: pairing and locking it is the owner's (desk_pairing_create and desk_revoke say the same).
      return gym.role === 'owner';
    case 'today':
    case 'followup':
    case 'alerts':
    case 'money':
      // Money and reports: the owner, or a captain with desk_reports (report_today, followup_list, gym_alerts_list say the same).
      return canReports(gym);
    // Members' renewal and freeze requests, and news for them: the owner only (member_requests_list, member_request_decide and gym_announce say the same).
    case 'requests':
    case 'announcements':
      return gym.role === 'owner';
    case 'settings':
      // Read for every captain (they see the gym's name and colour); only the owner changes it.
      return true;
    default:
      return true;
  }
}

/** The page a person lands on in a gym. With no access at all it is Members, which shows "No access yet". */
export function landingRoute(gym: GymAccess & { readonly id: string }): Route {
  const landing = landingOf(gym);
  if (landing === 'exercises') return { name: 'exercises', gymId: gym.id };
  if (landing === 'today') return { name: 'today', gymId: gym.id };
  return { name: 'members', gymId: gym.id };
}
