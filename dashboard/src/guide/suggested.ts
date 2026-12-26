// Two or three actions to show before the person types, by the page they are on.
import type { DeskPage } from '../desk/ShellView';
import type { Route } from '../app/router';
import type { DeskGuideAction, OwnerGuideAction } from './actions';

const MAX_SUGGESTED = 3;

const WEB: Partial<Record<Route['name'], readonly OwnerGuideAction[]>> = {
  members: ['addMember', 'editPlan', 'addCaptain'],
  member: ['editPlan', 'copyPlan', 'saveTemplate'],
  member_plan: ['copyPlan', 'saveTemplate', 'templates'],
  meal_templates: ['mealTemplates', 'useMealTemplate', 'clientMeals'],
  templates: ['saveTemplate', 'exercises', 'editPlan'],
  exercises: ['exerciseSections', 'templates', 'editPlan'],
  exerciseSections: ['exercises', 'templates'],
  today: ['followup', 'money', 'answerRequests'],
  followup: ['today', 'money', 'answerRequests'],
  money: ['today', 'followup', 'answerRequests'],
  desk: ['pairDesk', 'today', 'money'],
  coach_week: ['addMember', 'editPlan', 'templates'],
};
const WEB_DEFAULT: readonly OwnerGuideAction[] = ['addMember', 'editPlan', 'today'];

const DESK: Partial<Record<DeskPage, readonly DeskGuideAction[]>> = {
  today: ['checkIn', 'newMember', 'cash'],
  checkin: ['checkIn', 'newMember', 'renew'],
  members: ['newMember', 'renew', 'printCard'],
  sales: ['sell', 'cash', 'renew'],
  cash: ['cash', 'expenses', 'reports'],
  expenses: ['expenses', 'cash', 'reports'],
  backup: ['backup', 'importMembers', 'staffPins'],
  settings: ['staffPins', 'backup', 'newMember'],
  sell: ['renew', 'freeze', 'sell'],
};
const DESK_DEFAULT: readonly DeskGuideAction[] = ['checkIn', 'newMember', 'renew'];

function pick<A extends string>(wanted: readonly A[], offered: readonly A[]): A[] {
  const chosen = wanted.filter((a) => offered.includes(a));
  for (const a of offered) if (chosen.length < MAX_SUGGESTED && !chosen.includes(a)) chosen.push(a);
  return chosen.slice(0, MAX_SUGGESTED);
}

/** Suggestions for the page of `route`, only from what is offered (2–3 when there are that many). */
export function suggestedOwner(route: Route['name'], offered: readonly OwnerGuideAction[]): OwnerGuideAction[] {
  return pick(WEB[route] ?? WEB_DEFAULT, offered);
}

export function suggestedDesk(page: DeskPage, offered: readonly DeskGuideAction[]): DeskGuideAction[] {
  return pick(DESK[page] ?? DESK_DEFAULT, offered);
}
