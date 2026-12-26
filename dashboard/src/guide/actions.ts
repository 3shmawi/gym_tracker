// The help of the captain web dashboard and Azm Desk (docs/designs/in_app_guide.md §15, G4): typed lists of
// what an owner, captain or desk person can do, each pointing at a real page and the control to press.
// Never a raw path: the web route goes through `pathOf` (app/router.ts) and the desk page is a `DeskPage`.
import type { Route } from '../app/router';
import type { DeskPage } from '../desk/ShellView';
import type { Permission as GymPermission } from '../gyms/permissions';
import type { Permission as StaffPermission } from '../desksync/staff';
import type { MessageKey } from '../i18n';

export type OwnerGuideAction =
  | 'addMember'
  | 'addCaptain'
  | 'captainPermissions'
  | 'editPlan'
  | 'copyPlan'
  | 'saveTemplate'
  | 'templates'
  | 'exercises'
  | 'exerciseSections'
  | 'gymSettings'
  | 'announce'
  | 'answerRequests'
  | 'money'
  | 'followup'
  | 'today'
  | 'pairDesk'
  | 'activity'
  | 'coachWeek'
  | 'clientNutrition'
  | 'clientMeals'
  | 'mealTemplates'
  | 'useMealTemplate';

export type DeskGuideAction =
  | 'checkIn'
  | 'newMember'
  | 'renew'
  | 'freeze'
  | 'sell'
  | 'cash'
  | 'expenses'
  | 'followup'
  | 'requests'
  | 'reports'
  | 'backup'
  | 'importMembers'
  | 'staffPins'
  | 'printCard';

export interface OwnerActionDef {
  readonly id: OwnerGuideAction;
  /** The page it opens, for this gym. A page that needs a member opens the Members list: the steps say "open a member first". */
  readonly route: (gymId: string) => Route;
  /** What the person needs on top of being allowed to open the page. */
  readonly needs?: GymPermission;
  /** Only the owner does this (the page may open for a captain, but the control is the owner's). */
  readonly ownerOnly?: boolean;
  /** A coaching space has no captains: not offered there. */
  readonly noCoach?: boolean;
  /** A coaching space's nutrition: only for its owner, and only while the build has nutrition on (`VITE_NUTRITION`). */
  readonly nutrition?: boolean;
  /** `data-guide-target` of the control to point at on that page. */
  readonly target?: string;
}

// The order is the tie-break of the search.
export const OWNER_ACTIONS: readonly OwnerActionDef[] = [
  { id: 'addMember', route: (gymId) => ({ name: 'add_members', gymId, role: 'trainee' }), target: 'names' },
  { id: 'addCaptain', route: (gymId) => ({ name: 'add_members', gymId, role: 'captain' }), ownerOnly: true, target: 'add-captain' },
  { id: 'captainPermissions', route: (gymId) => ({ name: 'members', gymId }), ownerOnly: true, noCoach: true },
  { id: 'editPlan', route: (gymId) => ({ name: 'members', gymId }), needs: 'members_plans' },
  { id: 'copyPlan', route: (gymId) => ({ name: 'members', gymId }), needs: 'members_plans' },
  { id: 'saveTemplate', route: (gymId) => ({ name: 'members', gymId }), needs: 'members_plans' },
  { id: 'templates', route: (gymId) => ({ name: 'templates', gymId }) },
  { id: 'exercises', route: (gymId) => ({ name: 'exercises', gymId }), target: 'add-exercise' },
  { id: 'exerciseSections', route: (gymId) => ({ name: 'exerciseSections', gymId }), target: 'add-section' },
  { id: 'gymSettings', route: (gymId) => ({ name: 'settings', gymId }), ownerOnly: true, target: 'gym-name' },
  { id: 'announce', route: (gymId) => ({ name: 'announcements', gymId }), target: 'announce-form' },
  { id: 'answerRequests', route: (gymId) => ({ name: 'requests', gymId }) },
  { id: 'money', route: (gymId) => ({ name: 'money', gymId }), target: 'money-range' },
  { id: 'followup', route: (gymId) => ({ name: 'followup', gymId }) },
  { id: 'today', route: (gymId) => ({ name: 'today', gymId }) },
  { id: 'pairDesk', route: (gymId) => ({ name: 'desk', gymId }), target: 'pair-desk' },
  { id: 'activity', route: (gymId) => ({ name: 'activity', gymId }), target: 'activity-filters' },
  { id: 'coachWeek', route: (gymId) => ({ name: 'coach_week', gymId }) },
  { id: 'clientNutrition', route: (gymId) => ({ name: 'members', gymId }), nutrition: true },
  { id: 'clientMeals', route: (gymId) => ({ name: 'members', gymId }), nutrition: true },
  { id: 'mealTemplates', route: (gymId) => ({ name: 'meal_templates', gymId }), nutrition: true, target: 'new-meal-template' },
  { id: 'useMealTemplate', route: (gymId) => ({ name: 'members', gymId }), nutrition: true },
];

export interface DeskActionDef {
  readonly id: DeskGuideAction;
  readonly page: DeskPage;
  /** The staff permission it needs (the owner has all); none means every person at the desk. */
  readonly needs?: StaffPermission;
  readonly ownerOnly?: boolean;
  readonly target?: string;
}

export const DESK_ACTIONS: readonly DeskActionDef[] = [
  { id: 'checkIn', page: 'checkin', target: 'scan' },
  { id: 'newMember', page: 'members', target: 'new-member' },
  { id: 'renew', page: 'members', needs: 'subscribe' },
  { id: 'freeze', page: 'members', needs: 'subscribe' },
  { id: 'sell', page: 'sales', needs: 'sell' },
  { id: 'cash', page: 'cash', needs: 'cash' },
  { id: 'expenses', page: 'expenses', needs: 'expenses' },
  { id: 'followup', page: 'followup', needs: 'remind' },
  { id: 'requests', page: 'requests', needs: 'requests' },
  { id: 'reports', page: 'reports', needs: 'reports' },
  { id: 'backup', page: 'backup', target: 'backup-copy' },
  { id: 'importMembers', page: 'backup', ownerOnly: true, target: 'import-open' },
  { id: 'staffPins', page: 'settings', ownerOnly: true, target: 'staff' },
  { id: 'printCard', page: 'members' },
];

export type GuidePart = 'title' | 'kw' | 's1' | 's2' | 's3';
export const GUIDE_PARTS: readonly GuidePart[] = ['title', 'kw', 's1', 's2', 's3'];

/** The i18n key of one text of an owner action (checked by the compiler against the message tables). */
export const ownerKey = (action: OwnerGuideAction, part: GuidePart): MessageKey => `guide.o.${action}.${part}` as const;
export const deskKey = (action: DeskGuideAction, part: GuidePart): MessageKey => `guide.d.${action}.${part}` as const;
