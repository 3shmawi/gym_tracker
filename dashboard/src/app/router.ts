import { useEffect, useState } from 'preact/hooks';
import { isCustomId, isGymExerciseId, isLibraryId } from '../exercises/catalog';
import { parseRangeQuery } from '../desk-owner/ranges';
import type { FollowupList } from '../desksync/followup';
import { dateOnly } from '../coaching/checkins';
import { isGymId } from '../gyms/gyms';

/** A quick action that opens its dialog as the plan page loads. */
export type PlanAction = 'copy' | 'replace' | 'save_template';
const ACTION_PATH: Readonly<Record<PlanAction, string>> = { copy: 'copy', replace: 'replace', save_template: 'save-template' };
const ACTION_OF: Readonly<Record<string, PlanAction>> = { copy: 'copy', replace: 'replace', 'save-template': 'save_template' };

const FOLLOWUP_QUERY: ReadonlySet<string> = new Set<FollowupList>(['expiring', 'expired', 'debt', 'inactive']);

/** The list named by `?list=` of the Follow-up page, or undefined. */
export function parseListQuery(search: string): FollowupList | undefined {
  try {
    const list = new URLSearchParams(search).get('list');
    return list !== null && FOLLOWUP_QUERY.has(list) ? (list as FollowupList) : undefined;
  } catch {
    return undefined;
  }
}

export type Route =
  | { readonly name: 'home' }
  | { readonly name: 'sign_in' }
  | { readonly name: 'gyms' }
  | { readonly name: 'members'; readonly gymId: string }
  | { readonly name: 'member'; readonly gymId: string; readonly memberId: string; readonly tab?: 'nutrition' | 'checkins' | 'messages' | 'payments' | undefined; readonly week?: string | undefined }
  | { readonly name: 'member_plan'; readonly gymId: string; readonly memberId: string; readonly open?: PlanAction | undefined }
  | { readonly name: 'add_members'; readonly gymId: string; readonly role: 'trainee' | 'captain' }
  | { readonly name: 'exercises'; readonly gymId: string }
  | { readonly name: 'templates'; readonly gymId: string }
  | { readonly name: 'meal_templates'; readonly gymId: string }
  | { readonly name: 'settings'; readonly gymId: string }
  | { readonly name: 'exerciseSections'; readonly gymId: string }
  | { readonly name: 'activity'; readonly gymId: string }
  | { readonly name: 'desk'; readonly gymId: string }
  | { readonly name: 'today'; readonly gymId: string }
  | { readonly name: 'followup'; readonly gymId: string; readonly list?: FollowupList | undefined }
  | { readonly name: 'alerts'; readonly gymId: string }
  | { readonly name: 'announcements'; readonly gymId: string }
  | { readonly name: 'requests'; readonly gymId: string }
  | { readonly name: 'coach_week'; readonly gymId: string }
  | { readonly name: 'money'; readonly gymId: string; readonly from?: string | undefined; readonly to?: string | undefined }
  | { readonly name: 'exercise'; readonly gymId: string; readonly exerciseId: string }
  | { readonly name: 'not_found' };

/** Paths are fixed strings; a gym id must be a UUID, an exercise id one of the library, a plan's or a gym's own. Anything else is not found. */
export function parsePath(pathname: string, search = ''): Route {
  const path = pathname.replace(/\/+$/, '') || '/';
  if (path === '/') return { name: 'home' };
  if (path === '/sign-in') return { name: 'sign_in' };
  if (path === '/gyms') return { name: 'gyms' };
  const members = /^\/g\/([^/]+)\/members$/.exec(path) ?? /^\/g\/([^/]+)$/.exec(path);
  if (members?.[1] && isGymId(members[1])) return { name: 'members', gymId: members[1] };
  const add = /^\/g\/([^/]+)\/members\/(add|add-captain)$/.exec(path);
  if (add?.[1] && isGymId(add[1])) return { name: 'add_members', gymId: add[1], role: add[2] === 'add-captain' ? 'captain' : 'trainee' };
  const plan = /^\/g\/([^/]+)\/members\/([^/]+)\/plan(?:\/(copy|replace|save-template))?$/.exec(path);
  if (plan?.[1] && plan[2] && isGymId(plan[1]) && isGymId(plan[2])) {
    const open = plan[3] ? ACTION_OF[plan[3]] : undefined;
    return open ? { name: 'member_plan', gymId: plan[1], memberId: plan[2], open } : { name: 'member_plan', gymId: plan[1], memberId: plan[2] };
  }
  // The Nutrition tab of a coach's client page (N1c).
  const nutrition = /^\/g\/([^/]+)\/members\/([^/]+)\/nutrition$/.exec(path);
  if (nutrition?.[1] && nutrition[2] && isGymId(nutrition[1]) && isGymId(nutrition[2])) return { name: 'member', gymId: nutrition[1], memberId: nutrition[2], tab: 'nutrition' };
  // The Messages tab of a coach's client page (C3b).
  const messages = /^\/g\/([^/]+)\/members\/([^/]+)\/messages$/.exec(path);
  if (messages?.[1] && messages[2] && isGymId(messages[1]) && isGymId(messages[2])) return { name: 'member', gymId: messages[1], memberId: messages[2], tab: 'messages' };
  // The Payments tab of a coach's client page (C4a2).
  const payments = /^\/g\/([^/]+)\/members\/([^/]+)\/payments$/.exec(path);
  if (payments?.[1] && payments[2] && isGymId(payments[1]) && isGymId(payments[2])) return { name: 'member', gymId: payments[1], memberId: payments[2], tab: 'payments' };
  // The Check-ins tab (C2b), optionally opened at one week ('YYYY-MM-DD', a real date).
  const checkins = /^\/g\/([^/]+)\/members\/([^/]+)\/checkins(?:\/(\d{4}-\d{2}-\d{2}))?$/.exec(path);
  if (checkins?.[1] && checkins[2] && isGymId(checkins[1]) && isGymId(checkins[2])) {
    const week = checkins[3] && dateOnly(checkins[3]) ? checkins[3] : undefined;
    return week ? { name: 'member', gymId: checkins[1], memberId: checkins[2], tab: 'checkins', week } : { name: 'member', gymId: checkins[1], memberId: checkins[2], tab: 'checkins' };
  }
  const member = /^\/g\/([^/]+)\/members\/([^/]+)$/.exec(path);
  if (member?.[1] && member[2] && isGymId(member[1]) && isGymId(member[2])) return { name: 'member', gymId: member[1], memberId: member[2] };
  const settings = /^\/g\/([^/]+)\/settings$/.exec(path);
  if (settings?.[1] && isGymId(settings[1])) return { name: 'settings', gymId: settings[1] };
  const activity = /^\/g\/([^/]+)\/activity$/.exec(path);
  if (activity?.[1] && isGymId(activity[1])) return { name: 'activity', gymId: activity[1] };
  const desk = /^\/g\/([^/]+)\/desk$/.exec(path);
  if (desk?.[1] && isGymId(desk[1])) return { name: 'desk', gymId: desk[1] };
  const today = /^\/g\/([^/]+)\/today$/.exec(path);
  if (today?.[1] && isGymId(today[1])) return { name: 'today', gymId: today[1] };
  const money = /^\/g\/([^/]+)\/money$/.exec(path);
  if (money?.[1] && isGymId(money[1])) {
    // A bad or too-long range in the address is dropped: the page then shows "This month".
    const range = parseRangeQuery(search);
    return range.from && range.to ? { name: 'money', gymId: money[1], from: range.from, to: range.to } : { name: 'money', gymId: money[1] };
  }
  const followup = /^\/g\/([^/]+)\/followup$/.exec(path);
  if (followup?.[1] && isGymId(followup[1])) {
    // `?list=` opens one of the four lists; anything else is dropped and the page opens on "Ending soon".
    const list = parseListQuery(search);
    return list ? { name: 'followup', gymId: followup[1], list } : { name: 'followup', gymId: followup[1] };
  }
  const week = /^\/g\/([^/]+)\/week$/.exec(path);
  if (week?.[1] && isGymId(week[1])) return { name: 'coach_week', gymId: week[1] };
  const alerts = /^\/g\/([^/]+)\/alerts$/.exec(path);
  if (alerts?.[1] && isGymId(alerts[1])) return { name: 'alerts', gymId: alerts[1] };
  const requests = /^\/g\/([^/]+)\/requests$/.exec(path);
  if (requests?.[1] && isGymId(requests[1])) return { name: 'requests', gymId: requests[1] };
  const announcements = /^\/g\/([^/]+)\/announcements$/.exec(path);
  if (announcements?.[1] && isGymId(announcements[1])) return { name: 'announcements', gymId: announcements[1] };
  const templates = /^\/g\/([^/]+)\/templates$/.exec(path);
  if (templates?.[1] && isGymId(templates[1])) return { name: 'templates', gymId: templates[1] };
  const meals = /^\/g\/([^/]+)\/meal-templates$/.exec(path);
  if (meals?.[1] && isGymId(meals[1])) return { name: 'meal_templates', gymId: meals[1] };
  const exercises = /^\/g\/([^/]+)\/exercises$/.exec(path);
  if (exercises?.[1] && isGymId(exercises[1])) return { name: 'exercises', gymId: exercises[1] };
  // Before the exercise page: "sections" is a page, never an exercise id.
  const sections = /^\/g\/([^/]+)\/exercises\/sections$/.exec(path);
  if (sections?.[1] && isGymId(sections[1])) return { name: 'exerciseSections', gymId: sections[1] };
  const exercise = /^\/g\/([^/]+)\/exercises\/([^/]+)$/.exec(path);
  if (exercise?.[1] && exercise[2] && isGymId(exercise[1]) && (isLibraryId(exercise[2]) || isCustomId(exercise[2]) || isGymExerciseId(exercise[2]))) return { name: 'exercise', gymId: exercise[1], exerciseId: exercise[2] };
  return { name: 'not_found' };
}

export function pathOf(route: Route): string {
  switch (route.name) {
    case 'home':
      return '/';
    case 'sign_in':
      return '/sign-in';
    case 'gyms':
      return '/gyms';
    case 'members':
      return `/g/${route.gymId}/members`;
    case 'member':
      return `/g/${route.gymId}/members/${route.memberId}${route.tab === 'checkins' ? `/checkins${route.week && dateOnly(route.week) ? `/${route.week}` : ''}` : route.tab === 'messages' ? '/messages' : route.tab === 'payments' ? '/payments' : route.tab === 'nutrition' ? '/nutrition' : ''}`;
    case 'member_plan':
      return `/g/${route.gymId}/members/${route.memberId}/plan${route.open ? `/${ACTION_PATH[route.open]}` : ''}`;
    case 'add_members':
      return `/g/${route.gymId}/members/${route.role === 'captain' ? 'add-captain' : 'add'}`;
    case 'exercises':
      return `/g/${route.gymId}/exercises`;
    case 'exerciseSections':
      return `/g/${route.gymId}/exercises/sections`;
    case 'templates':
      return `/g/${route.gymId}/templates`;
    case 'meal_templates':
      return `/g/${route.gymId}/meal-templates`;
    case 'settings':
      return `/g/${route.gymId}/settings`;
    case 'activity':
      return `/g/${route.gymId}/activity`;
    case 'desk':
      return `/g/${route.gymId}/desk`;
    case 'today':
      return `/g/${route.gymId}/today`;
    case 'followup':
      return `/g/${route.gymId}/followup${route.list ? `?list=${route.list}` : ''}`;
    case 'coach_week':
      return `/g/${route.gymId}/week`;
    case 'alerts':
      return `/g/${route.gymId}/alerts`;
    case 'announcements':
      return `/g/${route.gymId}/announcements`;
    case 'requests':
      return `/g/${route.gymId}/requests`;
    case 'money':
      return `/g/${route.gymId}/money${route.from && route.to ? `?from=${route.from}&to=${route.to}` : ''}`;
    case 'exercise':
      return `/g/${route.gymId}/exercises/${route.exerciseId}`;
    case 'not_found':
      return '/';
  }
}

// While codes are on screen (shown once), leaving asks first. A page sets the
// guard; navigate() and the browser's Back/Forward both go through it.
let leaveGuard: (() => boolean) | null = null;

export function setLeaveGuard(guard: (() => boolean) | null): void {
  leaveGuard = guard;
}

/** Leaves without asking (the page already asked in its own dialog). */
export function navigateNow(route: Route, replace = false): void {
  leaveGuard = null;
  navigate(route, replace);
}

const INTERNAL = { azmInternal: true } as const;

export function navigate(route: Route, replace = false): void {
  if (leaveGuard && !leaveGuard()) return;
  const path = pathOf(route);
  if (replace) window.history.replaceState(null, '', path);
  else window.history.pushState(null, '', path);
  window.dispatchEvent(new PopStateEvent('popstate', { state: INTERNAL }));
}

export function useRoute(): Route {
  const [route, setRoute] = useState(() => parsePath(window.location.pathname, window.location.search));
  useEffect(() => {
    let current = window.location.pathname + window.location.search;
    const onPop = (event: PopStateEvent) => {
      const internal = (event.state as { azmInternal?: boolean } | null)?.azmInternal === true;
      if (!internal && leaveGuard && !leaveGuard()) {
        // Back/Forward while codes are shown: stay on this page.
        window.history.pushState(null, '', current);
        return;
      }
      current = window.location.pathname + window.location.search;
      setRoute(parsePath(window.location.pathname, window.location.search));
    };
    window.addEventListener('popstate', onPop);
    return () => {
      window.removeEventListener('popstate', onPop);
    };
  }, []);
  return route;
}

/** Same-origin links: intercept plain left clicks so the page doesn't reload. */
export function linkHandler(route: Route) {
  return (event: MouseEvent) => {
    if (event.defaultPrevented || event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
    event.preventDefault();
    navigate(route);
  };
}
