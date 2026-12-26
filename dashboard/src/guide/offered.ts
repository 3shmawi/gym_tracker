// Which help actions this person may see: the same rules as the pages (`routeAllowed`) and the desk's staff permissions,
// so the help never offers a page that shows "not found".
import { routeAllowed, type GymAccess } from '../app/access';
import { can } from '../gyms/permissions';
import { can as staffCan, type StaffRow } from '../desksync/staff';
import { DESK_ACTIONS, OWNER_ACTIONS, type DeskGuideAction, type OwnerGuideAction } from './actions';

/** The web actions of this gym for this person, in the list's order. `nutrition`: the build has nutrition on. */
export function offeredOwnerActions(gym: GymAccess & { readonly id: string }, nutrition = false): OwnerGuideAction[] {
  return OWNER_ACTIONS.filter((def) => {
    if (def.ownerOnly === true && gym.role !== 'owner') return false;
    if (def.noCoach === true && gym.kind === 'coach') return false;
    if (def.nutrition === true && !(nutrition && gym.kind === 'coach' && gym.role === 'owner')) return false;
    if (def.needs !== undefined && !can(gym, def.needs)) return false;
    return routeAllowed(def.route(gym.id), gym);
  }).map((def) => def.id);
}

/** The desk actions for the signed-in person: the owner has all; staff need the permission. */
export function offeredDeskActions(staff: StaffRow | null): DeskGuideAction[] {
  if (staff === null) return [];
  return DESK_ACTIONS.filter((def) => {
    if (def.ownerOnly === true && staff.role !== 'owner') return false;
    return def.needs === undefined || staffCan(staff, def.needs);
  }).map((def) => def.id);
}
