import { describe, expect, it } from 'vitest';
import { landingRoute, routeAllowed } from '../src/app/access';
import type { Route } from '../src/app/router';
import { ALL_PERMISSIONS, PERMISSIONS, PLANS_AND_EXERCISES, applyPreset, can, canFor, canReports, canSeeTemplates, landingOf, parsePermissions, presetOf, sorted, toggled, withImplied, type Access, type Permission } from '../src/gyms/permissions';

const GYM = 'b0000000-0000-4000-8000-000000000001';
const MEMBER = 'a0000000-0000-4000-8000-000000000001';
const captain = (...p: Permission[]): Access & { id: string } => ({ id: GYM, role: 'captain', permissions: new Set(p) });
const owner: Access & { id: string } = { id: GYM, role: 'owner', permissions: ALL_PERMISSIONS };

describe('parsePermissions', () => {
  it('keeps only known values and adds what they imply', () => {
    expect(sorted(parsePermissions(['members_manage', 'bogus', 7, null, 'templates_exercises']))).toEqual(['templates_exercises', 'members_view', 'members_manage']);
    expect(sorted(parsePermissions(['members_plans']))).toEqual(['members_view', 'members_plans']);
  });
  it('anything that is not a list grants nothing', () => {
    for (const bad of [null, undefined, 'members_view', 7, { 0: 'members_view' }]) expect(parsePermissions(bad).size).toBe(0);
  });
  it('an empty list is a captain who can do nothing', () => {
    expect(parsePermissions([]).size).toBe(0);
  });
});

describe('implications', () => {
  it('turning on plans or manage turns on view', () => {
    expect(sorted(toggled(new Set(), 'members_plans', true))).toEqual(['members_view', 'members_plans']);
    expect(sorted(toggled(new Set(), 'members_manage', true))).toEqual(['members_view', 'members_manage']);
  });
  it('turning view off turns plans and manage off with it', () => {
    expect(sorted(toggled(ALL_PERMISSIONS, 'members_view', false))).toEqual(['templates_exercises']);
  });
  it('turning plans off keeps view, and templates are independent', () => {
    expect(sorted(toggled(ALL_PERMISSIONS, 'members_plans', false))).toEqual(['templates_exercises', 'members_view', 'members_manage']);
    expect(sorted(toggled(new Set(), 'templates_exercises', true))).toEqual(['templates_exercises']);
  });
  it('withImplied leaves a complete set alone', () => {
    expect(sorted(withImplied(ALL_PERMISSIONS))).toEqual(sorted(ALL_PERMISSIONS));
  });
});

describe('presets', () => {
  it('names the two presets and calls anything else custom', () => {
    expect(presetOf(ALL_PERMISSIONS)).toBe('full');
    expect(presetOf(PLANS_AND_EXERCISES)).toBe('plans_exercises');
    expect(presetOf(new Set<Permission>(['members_view']))).toBe('custom');
    expect(presetOf(new Set())).toBe('custom');
  });
  it('plans & exercises is templates + view + plans, without managing trainees', () => {
    expect(sorted(PLANS_AND_EXERCISES)).toEqual(['templates_exercises', 'members_view', 'members_plans']);
  });
});

describe('can and canFor', () => {
  it('an owner can everything, about anyone', () => {
    expect(can(owner, 'members_manage')).toBe(true);
    expect(canFor(owner, 'members_manage', 'captain')).toBe(true);
    expect(canFor(owner, 'members_plans', 'owner')).toBe(true);
  });
  it('a captain needs the permission, and never acts on staff', () => {
    const c = captain('members_view', 'members_plans');
    expect(canFor(c, 'members_plans', 'trainee')).toBe(true);
    expect(canFor(c, 'members_manage', 'trainee')).toBe(false);
    expect(canFor(c, 'members_view', 'captain')).toBe(false);
    expect(canFor(c, 'members_view', 'owner')).toBe(false);
    expect(can(c, 'templates_exercises')).toBe(false);
  });
  it('templates are listed for plans or templates, changed only with templates', () => {
    expect(canSeeTemplates(captain('members_view', 'members_plans'))).toBe(true);
    expect(canSeeTemplates(captain('templates_exercises'))).toBe(true);
    expect(canSeeTemplates(captain('members_view'))).toBe(false);
    expect(canSeeTemplates(captain('members_manage', 'members_view'))).toBe(false);
  });
});

describe('where a person lands', () => {
  it('Members with view, else Exercises with templates, else nothing yet', () => {
    expect(landingOf(captain('members_view'))).toBe('members');
    expect(landingOf(captain('templates_exercises', 'members_view'))).toBe('members');
    expect(landingOf(captain('templates_exercises'))).toBe('exercises');
    expect(landingOf(captain())).toBe('none');
    expect(landingOf(owner)).toBe('members');
  });
  it('the landing route is Members or Exercises of the gym; with no access it is Members (which says so)', () => {
    expect(landingRoute(captain('templates_exercises'))).toEqual({ name: 'exercises', gymId: GYM });
    expect(landingRoute(captain('members_view'))).toEqual({ name: 'members', gymId: GYM });
    expect(landingRoute(captain())).toEqual({ name: 'members', gymId: GYM });
  });
});

describe('routeAllowed (a page without the permission is not found)', () => {
  const routes: Record<string, Route> = {
    members: { name: 'members', gymId: GYM },
    member: { name: 'member', gymId: GYM, memberId: MEMBER },
    plan: { name: 'member_plan', gymId: GYM, memberId: MEMBER },
    addTrainee: { name: 'add_members', gymId: GYM, role: 'trainee' },
    addCaptain: { name: 'add_members', gymId: GYM, role: 'captain' },
    exercises: { name: 'exercises', gymId: GYM },
    exercise: { name: 'exercise', gymId: GYM, exerciseId: 'abs' },
    templates: { name: 'templates', gymId: GYM },
    settings: { name: 'settings', gymId: GYM },
    activity: { name: 'activity', gymId: GYM },
    desk: { name: 'desk', gymId: GYM },
    today: { name: 'today', gymId: GYM },
    followup: { name: 'followup', gymId: GYM },
    alerts: { name: 'alerts', gymId: GYM },
    announcements: { name: 'announcements', gymId: GYM },
  };
  const open = (gym: Access) => Object.entries(routes).filter(([, r]) => routeAllowed(r, gym)).map(([k]) => k);

  it('an owner opens everything', () => {
    expect(open(owner)).toEqual(Object.keys(routes));
  });
  it('a templates-only captain opens exercises, templates and settings', () => {
    expect(open(captain('templates_exercises'))).toEqual(['exercises', 'exercise', 'templates', 'settings']);
  });
  it('a view-only captain opens members and plans (read) and settings', () => {
    expect(open(captain('members_view'))).toEqual(['members', 'member', 'plan', 'settings']);
  });
  it('a plans captain also lists templates; adding trainees needs manage; the add-captain page opens for it but says "only the owner"', () => {
    expect(open(captain('members_view', 'members_plans'))).toEqual(['members', 'member', 'plan', 'templates', 'settings']);
    expect(open(captain('members_view', 'members_manage'))).toEqual(['members', 'member', 'plan', 'addTrainee', 'addCaptain', 'settings']);
    // The page itself refuses a captain (add.onlyOwnerTitle); without manage it is not found at all.
    expect(open(captain('members_view', 'members_plans'))).not.toContain('addCaptain');
  });
  it('the activity page is the owner\'s alone: even a captain with every permission gets not found', () => {
    const activity: Route = { name: 'activity', gymId: GYM };
    expect(routeAllowed(activity, owner)).toBe(true);
    expect(routeAllowed(activity, captain('templates_exercises', 'members_view', 'members_plans', 'members_manage'))).toBe(false);
    expect(routeAllowed(activity, captain())).toBe(false);
    expect(open(captain('templates_exercises', 'members_view', 'members_plans', 'members_manage'))).not.toContain('activity');
  });
  it('Announcements are the owner\'s alone: even a captain with every permission gets not found', () => {
    const page: Route = { name: 'announcements', gymId: GYM };
    expect(routeAllowed(page, owner)).toBe(true);
    expect(routeAllowed(page, captain(...ALL_PERMISSIONS))).toBe(false);
    expect(routeAllowed(page, captain('desk_reports'))).toBe(false);
    expect(routeAllowed(page, captain())).toBe(false);
  });
  it('the pages that are not gym pages stay open', () => {
    expect(routeAllowed({ name: 'gyms' }, captain())).toBe(true);
    expect(routeAllowed({ name: 'not_found' }, captain())).toBe(true);
  });
});

describe('members_body (migration 0055): the sixth permission, off unless the owner turns it on', () => {
  it('is the sixth value, stored last, and parsed in order with the others', () => {
    expect(PERMISSIONS[5]).toBe('members_body');
    expect(sorted(parsePermissions(['members_body', 'templates_exercises', 'bogus']))).toEqual(['templates_exercises', 'members_view', 'members_body']);
  });
  it('includes seeing trainees, and turning view off turns it off', () => {
    expect(sorted(toggled(new Set(), 'members_body', true))).toEqual(['members_view', 'members_body']);
    expect(sorted(toggled(new Set<Permission>(['members_view', 'members_body']), 'members_view', false))).toEqual([]);
    expect(sorted(toggled(new Set<Permission>(['members_view', 'members_body', 'members_plans']), 'members_body', false))).toEqual(['members_view', 'members_plans']);
  });
  it('is in no preset, and a set with it is custom', () => {
    expect(ALL_PERMISSIONS.has('members_body')).toBe(false);
    expect(PLANS_AND_EXERCISES.has('members_body')).toBe(false);
    expect(presetOf(new Set<Permission>([...ALL_PERMISSIONS, 'members_body']))).toBe('custom');
    expect(presetOf(new Set<Permission>([...PLANS_AND_EXERCISES, 'members_body', 'desk_reports']))).toBe('custom');
  });
  it('choosing a preset leaves it off (a preset is the training set), but keeps money and reports', () => {
    expect(sorted(applyPreset(new Set<Permission>(['members_view', 'members_body', 'desk_reports']), ALL_PERMISSIONS))).toEqual([...sorted(ALL_PERMISSIONS), 'desk_reports']);
  });
  it('an owner always may; a captain only with it, and only about trainees', () => {
    expect(canFor(owner, 'members_body', 'trainee')).toBe(true);
    expect(canFor(captain('members_view', 'members_body'), 'members_body', 'trainee')).toBe(true);
    expect(canFor(captain('members_view', 'members_body'), 'members_body', 'captain')).toBe(false);
    expect(canFor(captain(...ALL_PERMISSIONS), 'members_body', 'trainee')).toBe(false);
  });
});

describe('desk_reports (migration 0036): the fifth permission, apart from the training four', () => {
  it('is the fifth value, stored before the body switch', () => {
    expect(PERMISSIONS).toHaveLength(6);
    expect(PERMISSIONS[4]).toBe('desk_reports');
  });
  it('is parsed, stands alone and is kept in order', () => {
    expect(sorted(parsePermissions(['desk_reports']))).toEqual(['desk_reports']);
    expect(sorted(parsePermissions(['desk_reports', 'members_manage', 'bogus']))).toEqual(['members_view', 'members_manage', 'desk_reports']);
  });
  it('the Full captain preset stays the four training permissions', () => {
    expect([...ALL_PERMISSIONS]).toEqual(['templates_exercises', 'members_view', 'members_plans', 'members_manage']);
    expect(ALL_PERMISSIONS.has('desk_reports')).toBe(false);
  });
  it('a preset is named by the training permissions only; money and reports ride along', () => {
    expect(presetOf(new Set<Permission>([...ALL_PERMISSIONS, 'desk_reports']))).toBe('full');
    expect(presetOf(new Set<Permission>([...PLANS_AND_EXERCISES, 'desk_reports']))).toBe('plans_exercises');
    expect(presetOf(new Set<Permission>(['desk_reports']))).toBe('custom');
  });
  it('choosing a preset keeps the person\'s money choice as it is', () => {
    expect(sorted(applyPreset(new Set<Permission>(['desk_reports']), ALL_PERMISSIONS))).toEqual([...sorted(ALL_PERMISSIONS), 'desk_reports']);
    expect(sorted(applyPreset(new Set<Permission>(['members_view']), ALL_PERMISSIONS))).toEqual(sorted(ALL_PERMISSIONS));
  });
  it('turning it on or off touches nothing else', () => {
    expect(sorted(toggled(ALL_PERMISSIONS, 'desk_reports', true))).toEqual([...sorted(ALL_PERMISSIONS), 'desk_reports']);
    expect(sorted(toggled(new Set<Permission>([...ALL_PERMISSIONS, 'desk_reports']), 'desk_reports', false))).toEqual(sorted(ALL_PERMISSIONS));
    expect(sorted(toggled(new Set(), 'desk_reports', true))).toEqual(['desk_reports']);
  });
  it('an owner always may; a captain only with it', () => {
    expect(canReports(owner)).toBe(true);
    expect(canReports(captain('desk_reports'))).toBe(true);
    expect(canReports(captain('templates_exercises', 'members_view', 'members_plans', 'members_manage'))).toBe(false);
    expect(can(captain('desk_reports'), 'members_view')).toBe(false);
  });
  it('the Desk page is the owner\'s alone, even for a captain with money and reports', () => {
    const desk: Route = { name: 'desk', gymId: GYM };
    expect(routeAllowed(desk, owner)).toBe(true);
    expect(routeAllowed(desk, captain('templates_exercises', 'members_view', 'members_plans', 'members_manage', 'desk_reports'))).toBe(false);
    expect(routeAllowed(desk, captain('desk_reports'))).toBe(false);
    expect(routeAllowed(desk, captain())).toBe(false);
  });
  it('a captain with only money and reports lands on Today; with training pages the old order stays (W4b)', () => {
    expect(landingOf(captain('desk_reports'))).toBe('today');
    expect(landingRoute(captain('desk_reports'))).toEqual({ name: 'today', gymId: GYM });
    expect(landingOf(captain('desk_reports', 'members_view'))).toBe('members');
    expect(landingOf(captain('desk_reports', 'templates_exercises'))).toBe('exercises');
    expect(landingOf(owner)).toBe('members');
    expect(landingOf(captain())).toBe('none');
  });
  it('Today and Alerts open for the owner and for a captain with money and reports, and are not found for any other captain', () => {
    for (const route of [{ name: 'today', gymId: GYM }, { name: 'followup', gymId: GYM }, { name: 'alerts', gymId: GYM }] as const) {
      expect(routeAllowed(route, owner)).toBe(true);
      expect(routeAllowed(route, captain('desk_reports'))).toBe(true);
      expect(routeAllowed(route, captain('templates_exercises', 'members_view', 'members_plans', 'members_manage'))).toBe(false);
      expect(routeAllowed(route, captain())).toBe(false);
    }
    const probes: Route[] = [{ name: 'settings', gymId: GYM }, { name: 'desk', gymId: GYM }, { name: 'members', gymId: GYM }];
    expect(probes.filter((r) => routeAllowed(r, captain('desk_reports'))).map((r) => r.name)).toEqual(['settings']);
  });
});
