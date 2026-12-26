import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { parsePath, pathOf } from '../src/app/router';
import { routeAllowed, type GymAccess } from '../src/app/access';
import type { DeskPage } from '../src/desk/ShellView';
import { PERMISSIONS as STAFF_PERMISSIONS, can as staffCan, type StaffRow } from '../src/desksync/staff';
import { ALL_PERMISSIONS, PERMISSIONS, type Permission } from '../src/gyms/permissions';
import { messageTables } from '../src/i18n';
import { DESK_ACTIONS, GUIDE_PARTS, OWNER_ACTIONS, deskKey, ownerKey } from '../src/guide/actions';
import { normalizeText } from '../src/guide/normalize';
import { offeredDeskActions, offeredOwnerActions } from '../src/guide/offered';
import { PULSE_CLASS, PULSE_MS, pulseTarget } from '../src/guide/pulse';
import { MAX_RESULTS, searchGuide, type GuideEntry } from '../src/guide/search';
import { suggestedDesk, suggestedOwner } from '../src/guide/suggested';
import { isTypingTarget } from '../src/guide/keys';

const GYM_ID = '11111111-1111-4111-8111-111111111111';
const gymOf = (over: Partial<GymAccess & { id: string }> = {}): GymAccess & { id: string } => ({ id: GYM_ID, role: 'owner', permissions: ALL_PERMISSIONS, kind: 'gym', ...over });
const captain = (permissions: Permission[]) => gymOf({ role: 'captain', permissions: new Set(permissions) });
const staff = (role: 'owner' | 'staff', permissions: string[] = [], active = true): StaffRow => ({ id: 's1', name: 'Ana', role, permissions, active });

// Every DeskPage value (the type is checked by the compiler through this list).
const DESK_PAGES: readonly DeskPage[] = ['today', 'checkin', 'sales', 'members', 'followup', 'requests', 'reports', 'sell', 'cash', 'expenses', 'backup', 'import', 'settings'];

describe('the action lists', () => {
  it('has unique ids, in both lists', () => {
    expect(new Set(OWNER_ACTIONS.map((d) => d.id)).size).toBe(OWNER_ACTIONS.length);
    expect(new Set(DESK_ACTIONS.map((d) => d.id)).size).toBe(DESK_ACTIONS.length);
  });

  it('opens a real web page: the route parses back to itself', () => {
    for (const def of OWNER_ACTIONS) {
      const route = def.route(GYM_ID);
      expect(route.name, def.id).not.toBe('not_found');
      expect(parsePath(pathOf(route)).name, def.id).toBe(route.name);
      expect(pathOf(route), def.id).toContain(GYM_ID);
    }
  });

  it('names a desk page that exists', () => {
    for (const def of DESK_ACTIONS) expect(DESK_PAGES, def.id).toContain(def.page);
  });

  it('needs a staff permission the desk knows', () => {
    for (const def of DESK_ACTIONS) if (def.needs !== undefined) expect(STAFF_PERMISSIONS, def.id).toContain(def.needs);
    for (const def of OWNER_ACTIONS) if (def.needs !== undefined) expect(PERMISSIONS, def.id).toContain(def.needs);
  });

  it('has a title, keywords and three steps in both languages, with no stray text', () => {
    for (const lang of ['en', 'ar'] as const) {
      for (const def of OWNER_ACTIONS) for (const part of GUIDE_PARTS) expect(messageTables[lang][ownerKey(def.id, part)].trim(), `${lang} ${def.id} ${part}`).not.toBe('');
      for (const def of DESK_ACTIONS) for (const part of GUIDE_PARTS) expect(messageTables[lang][deskKey(def.id, part)].trim(), `${lang} ${def.id} ${part}`).not.toBe('');
    }
  });

  it('points only at targets written as plain lower-case words', () => {
    for (const def of [...OWNER_ACTIONS, ...DESK_ACTIONS]) if (def.target !== undefined) expect(def.target, def.id).toMatch(/^[a-z-]+$/);
  });
});

describe('what is offered', () => {
  const NUTRITION = ['clientNutrition', 'clientMeals', 'mealTemplates', 'useMealTemplate'] as const;

  it('gives the owner of a gym everything but the coach\'s week and nutrition', () => {
    const coachOnly: readonly string[] = ['coachWeek', ...NUTRITION];
    const ids = OWNER_ACTIONS.map((d) => d.id).filter((id) => !coachOnly.includes(id));
    expect(offeredOwnerActions(gymOf())).toEqual(ids);
    expect(offeredOwnerActions(gymOf(), true)).toEqual(ids);
  });

  it('gives nutrition to a coaching space\'s owner only, and only in a build that has it', () => {
    const coach = gymOf({ kind: 'coach' });
    expect(offeredOwnerActions(coach, true)).toEqual(expect.arrayContaining([...NUTRITION]));
    const helper = gymOf({ kind: 'coach', role: 'captain' });
    for (const id of NUTRITION) {
      expect(offeredOwnerActions(coach), id).not.toContain(id);
      expect(offeredOwnerActions(helper, true), id).not.toContain(id);
    }
  });

  it('only offers pages the person may open (the same rule as the pages)', () => {
    const gyms = [gymOf(), captain([]), captain(['members_view']), captain(['members_manage']), captain(['members_view', 'members_plans']), captain(['templates_exercises']), captain(['desk_reports']), gymOf({ kind: 'coach' }), gymOf({ kind: 'coach', role: 'captain', permissions: new Set<Permission>(['members_view']) })];
    for (const gym of gyms) {
      for (const id of offeredOwnerActions(gym, true)) {
        const def = OWNER_ACTIONS.find((d) => d.id === id);
        expect(def, id).toBeDefined();
        expect(routeAllowed((def as NonNullable<typeof def>).route(gym.id), gym), `${gym.role}/${gym.kind} ${id}`).toBe(true);
      }
    }
  });

  it('keeps a captain without permissions to settings-free, owner-free actions', () => {
    expect(offeredOwnerActions(captain([]))).toEqual([]);
    const some = offeredOwnerActions(captain(['members_manage']));
    expect(some).toContain('addMember');
    expect(some).not.toContain('addCaptain');
    expect(some).not.toContain('captainPermissions');
    expect(some).not.toContain('gymSettings');
    expect(some).not.toContain('money');
    expect(offeredOwnerActions(captain(['members_view', 'members_plans']))).toEqual(expect.arrayContaining(['editPlan', 'copyPlan', 'saveTemplate', 'templates']));
    expect(offeredOwnerActions(captain(['desk_reports']))).toEqual(['money', 'followup', 'today']);
  });

  it('gives a coaching space no desk, money, requests, announcements or captains', () => {
    const owner = offeredOwnerActions(gymOf({ kind: 'coach' }));
    for (const id of ['money', 'followup', 'today', 'pairDesk', 'announce', 'answerRequests', 'addCaptain', 'captainPermissions'] as const) expect(owner, id).not.toContain(id);
    expect(owner).toEqual(expect.arrayContaining(['addMember', 'coachWeek', 'editPlan', 'templates', 'exercises']));
    expect(offeredOwnerActions(gymOf({ kind: 'coach', role: 'captain', permissions: new Set<Permission>(['members_view']) }))).not.toContain('coachWeek');
  });

  it('gives the desk owner everything and staff what their permissions allow', () => {
    expect(offeredDeskActions(staff('owner'))).toEqual(DESK_ACTIONS.map((d) => d.id));
    expect(offeredDeskActions(null)).toEqual([]);
    expect(offeredDeskActions(staff('staff'))).toEqual(['checkIn', 'newMember', 'backup', 'printCard']);
    const seller = offeredDeskActions(staff('staff', ['sell', 'cash']));
    expect(seller).toEqual(expect.arrayContaining(['sell', 'cash']));
    for (const id of ['expenses', 'reports', 'staffPins', 'importMembers', 'followup', 'requests', 'renew', 'freeze'] as const) expect(seller, id).not.toContain(id);
    for (const id of offeredDeskActions(staff('staff', ['subscribe', 'remind']))) {
      const def = DESK_ACTIONS.find((d) => d.id === id);
      expect(def?.ownerOnly, id).not.toBe(true);
      if (def?.needs !== undefined) expect(staffCan(staff('staff', ['subscribe', 'remind']), def.needs), id).toBe(true);
    }
  });
});

describe('suggestions', () => {
  it('shows two or three, only from what is offered, never twice', () => {
    for (const gym of [gymOf(), captain(['members_manage']), gymOf({ kind: 'coach' })]) {
      const offered = offeredOwnerActions(gym);
      for (const route of ['members', 'member', 'templates', 'today', 'settings', 'desk', 'coach_week', 'not_found'] as const) {
        const list = suggestedOwner(route, offered);
        expect(list.length).toBeLessThanOrEqual(3);
        expect(list.length).toBe(Math.min(3, offered.length));
        expect(new Set(list).size).toBe(list.length);
        for (const id of list) expect(offered).toContain(id);
      }
    }
    const offered = offeredDeskActions(staff('staff'));
    for (const page of DESK_PAGES) {
      const list = suggestedDesk(page, offered);
      expect(list.length).toBe(Math.min(3, offered.length));
      for (const id of list) expect(offered).toContain(id);
    }
  });
});

describe('normalizeText', () => {
  it('lower-cases, trims and joins spaces', () => {
    expect(normalizeText('  Add\tA   MEMBER\n')).toBe('add a member');
  });
  it('unifies Arabic spellings and drops marks', () => {
    expect(normalizeText('إضافة أعضاء')).toBe(normalizeText('اضافه اعضاء'));
    expect(normalizeText('مَدرّب')).toBe('مدرب');
    expect(normalizeText('مدرّبـــة')).toBe('مدربه');
    expect(normalizeText('على')).toBe('علي');
  });
  it('turns control and bidi characters into spaces', () => {
    expect(normalizeText('a\u0000b\u202Ec\u2066d')).toBe('a b c d');
  });
});

describe('searchGuide', () => {
  const entries = (actions: readonly (typeof OWNER_ACTIONS[number]['id'])[]): GuideEntry<(typeof OWNER_ACTIONS[number])['id']>[] =>
    (['en', 'ar'] as const).flatMap((lang) => actions.map((action) => ({ action, title: messageTables[lang][ownerKey(action, 'title')], keywords: messageTables[lang][ownerKey(action, 'kw')] })));
  const order = OWNER_ACTIONS.map((d) => d.id);
  const all = new Set(offeredOwnerActions(gymOf()));
  const find = (query: string, available = all) => searchGuide(query, entries(order), available, order);

  it('finds an action by English words, best first', () => {
    expect(find('add member')[0]).toBe('addMember');
    expect(find('add captain')[0]).toBe('addCaptain');
    expect(find('money')[0]).toBe('money');
    expect(find('announcement')[0]).toBe('announce');
  });

  it('finds nutrition and meals for a coach, in both languages', () => {
    const coach = new Set(offeredOwnerActions(gymOf({ kind: 'coach' }), true));
    expect(find('protein', coach)[0]).toBe('clientNutrition');
    expect(find('add meal', coach)[0]).toBe('clientMeals');
    expect(find('meal template', coach)).toEqual(expect.arrayContaining(['mealTemplates', 'useMealTemplate']));
    expect(find('التغذية', coach)[0]).toBe('clientNutrition');
    expect(find('ضيف وجبة', coach)[0]).toBe('clientMeals');
    expect(find('قالب وجبات', coach)).toEqual(expect.arrayContaining(['mealTemplates', 'useMealTemplate']));
    expect(find('protein')).toEqual([]);
  });

  it('finds an action by prefix (two letters or more), not by one letter', () => {
    expect(find('announc')).toContain('announce');
    expect(find('q')).toEqual([]);
  });

  it('finds an action by Arabic words, with other spellings', () => {
    expect(find('زوّد عضو')[0]).toBe('addMember');
    expect(find('اعلان')[0]).toBe('announce');
    expect(find('إعلان')[0]).toBe('announce');
    expect(find('الفلوس')).toContain('money');
  });

  it('reads both languages at once, whatever the screen shows', () => {
    expect(find('فلوس money')[0]).toBe('money');
    expect(find('add عضو')[0]).toBe('addMember');
  });

  it('never returns an action that is not available', () => {
    const none = new Set<(typeof order)[number]>(['templates']);
    expect(find('add member', none)).toEqual([]);
    expect(find('templates', none)).toEqual(['templates']);
  });

  it('shows at most five, ties in the list\'s order', () => {
    const many = find('plan template exercise member money add');
    expect(many.length).toBeLessThanOrEqual(MAX_RESULTS);
    expect(many.length).toBe(MAX_RESULTS);
    const tie: GuideEntry<'a' | 'b'>[] = [{ action: 'b', title: 'x', keywords: '' }, { action: 'a', title: 'x', keywords: '' }];
    expect(searchGuide('x', tie, new Set(['a', 'b'] as const), ['a', 'b'])).toEqual(['a', 'b']);
  });

  it('counts only the first 300 characters of the query', () => {
    expect(find(`${'x'.repeat(299)} money`)).toEqual([]);
    expect(find(`${'x '.repeat(160)}money`)).toEqual([]);
    expect(find(`money ${'x'.repeat(400)}`)[0]).toBe('money');
  });

  it('answers hostile input with a plain list and never throws', () => {
    const hostile = ['', '   ', '\u0000\u0001', '<script>alert(1)</script>', "'; DROP TABLE members;--", '\u202E\u2066 money', '${7*7} {{constructor}}', '😀'.repeat(500), '__proto__', 'constructor', '(((', '[a-', '\\', 'ـــ', 'a'.repeat(100_000)];
    for (const query of hostile) {
      const result = find(query);
      expect(Array.isArray(result), query).toBe(true);
      expect(result.length).toBeLessThanOrEqual(MAX_RESULTS);
    }
    expect(find('\u202E\u2066 money')[0]).toBe('money');
    expect(find('')).toEqual([]);
  });
});

describe('isTypingTarget', () => {
  it('is true in fields and editable text, false elsewhere', () => {
    expect(isTypingTarget(document.createElement('input'))).toBe(true);
    expect(isTypingTarget(document.createElement('textarea'))).toBe(true);
    expect(isTypingTarget(document.createElement('select'))).toBe(true);
    const editable = document.createElement('div');
    Object.defineProperty(editable, 'isContentEditable', { value: true });
    expect(isTypingTarget(editable)).toBe(true);
    expect(isTypingTarget(document.createElement('button'))).toBe(false);
    expect(isTypingTarget(document.body)).toBe(false);
    expect(isTypingTarget(null)).toBe(false);
  });
});

describe('pulseTarget', () => {
  const scroll = vi.fn();
  const place = () => {
    const button = document.createElement('button');
    button.dataset.guideTarget = 'names';
    document.body.replaceChildren(button);
  };
  beforeEach(() => {
    vi.useFakeTimers();
    scroll.mockClear();
    place();
    Element.prototype.scrollIntoView = scroll;
    window.matchMedia = vi.fn().mockReturnValue({ matches: false });
  });
  afterEach(() => {
    vi.useRealTimers();
    document.body.replaceChildren();
  });
  const el = () => document.querySelector('[data-guide-target="names"]');

  it('scrolls to the control, outlines it for two seconds, then stops', () => {
    pulseTarget('names');
    vi.advanceTimersByTime(150);
    expect(el()?.classList.contains(PULSE_CLASS)).toBe(true);
    expect(scroll).toHaveBeenCalled();
    vi.advanceTimersByTime(PULSE_MS + 10);
    expect(el()?.classList.contains(PULSE_CLASS)).toBe(false);
  });

  it('waits for a page that is still loading', () => {
    document.body.replaceChildren();
    pulseTarget('names');
    vi.advanceTimersByTime(500);
    place();
    vi.advanceTimersByTime(200);
    expect(el()?.classList.contains(PULSE_CLASS)).toBe(true);
  });

  it('does nothing when the control is missing (the page just opens)', () => {
    document.body.replaceChildren();
    pulseTarget('names');
    expect(() => vi.advanceTimersByTime(10_000)).not.toThrow();
  });

  it('does nothing with reduced motion', () => {
    window.matchMedia = vi.fn().mockReturnValue({ matches: true });
    pulseTarget('names');
    vi.advanceTimersByTime(500);
    expect(el()?.classList.contains(PULSE_CLASS)).toBe(false);
    expect(scroll).not.toHaveBeenCalled();
  });
});
