/* eslint-disable @typescript-eslint/unbound-method -- the fake repositories' methods are vi.fn spies */
import type { ComponentChildren } from 'preact';
import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { CoachClient, CoachingRepository } from '../src/coaching/coaching';
import type { Lang } from '../src/core/prefs';
import { ok } from '../src/core/result';
import type { GymSettingsRepository } from '../src/gyms/settings';
import type { ManagedGym } from '../src/gyms/gyms';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import { I18nContext, makeI18n } from '../src/i18n';
import type { Member, MembersRepository } from '../src/members/members';
import { MemberPage } from '../src/pages/MemberPage';
import { SettingsPage } from '../src/pages/SettingsPage';
import { Shell } from '../src/ui/Shell';

const GYM_ID = 'b0000000-0000-4000-8000-000000000001';
const MEMBER = 'a0000000-0000-4000-8000-000000000003';
const gym = (kind: 'gym' | 'coach', role: 'owner' | 'captain' = 'owner'): ManagedGym => ({ id: GYM_ID, name: 'Space', role, permissions: ALL_PERMISSIONS, allTrainees: true, logoPath: null, historyAfterEnd: 'readable', brandColor: null, kind, memberCount: 2 });

let host: HTMLElement;
beforeEach(() => {
  host = document.createElement('div');
  document.body.appendChild(host);
});
afterEach(async () => {
  await act(() => { render(null, host); });
  host.remove();
});
const settle = async () => { for (let i = 0; i < 8; i++) await act(async () => { await Promise.resolve(); }); };
async function mount(node: ComponentChildren, lang: Lang = 'en') {
  await act(() => { render(null, host); render(<I18nContext.Provider value={makeI18n(lang)}>{node}</I18nContext.Provider>, host); });
  await settle();
}
const q = (s: string) => host.querySelector<HTMLElement>(s);
const text = () => host.textContent;

describe('Shell for a coaching space', () => {
  const base = { prefs: { lang: 'en', theme: 'light' } as const, online: true, email: 'coach@example.com', onSignOut: vi.fn(), onPrefs: vi.fn() };
  const links = () => [...host.querySelectorAll('nav.nav-side a')].map((a) => [a.textContent, a.getAttribute('href')]);
  it('lists Clients, This week, Templates, Exercises, Activity, Settings in that order, and nothing of a desk', async () => {
    await mount(<Shell {...base} gym={gym('coach')} gyms={[gym('coach')]} nav="members">x</Shell>);
    expect(links()).toEqual([
      ['Clients', `/g/${GYM_ID}/members`],
      ['This week', `/g/${GYM_ID}/week`],
      ['Templates', `/g/${GYM_ID}/templates`],
      ['Exercises', `/g/${GYM_ID}/exercises`],
      ['Activity', `/g/${GYM_ID}/activity`],
      ['Settings', `/g/${GYM_ID}/settings`],
    ]);
    expect(q('nav a[aria-current=page]')?.textContent).toBe('Clients');
  });
  it('marks This week as the open page, and speaks Arabic', async () => {
    await mount(<Shell {...base} gym={gym('coach')} gyms={[gym('coach')]} nav="coach_week">x</Shell>);
    expect(q('nav a[aria-current=page]')?.textContent).toBe('This week');
    await mount(<Shell {...base} prefs={{ lang: 'ar', theme: 'light' }} gym={gym('coach')} gyms={[gym('coach')]} nav="members">x</Shell>, 'ar');
    expect(links().slice(0, 2).map((l) => l[0])).toEqual(['العملاء', 'الأسبوع ده']);
  });
  it('leaves a gym menu as it was: Members, no Clients, no This week', async () => {
    await mount(<Shell {...base} gym={gym('gym')} gyms={[gym('gym')]} nav="members">x</Shell>);
    const names = links().map((l) => l[0]);
    expect(names).toContain('Members');
    expect(names).toContain('Front desk');
    expect(names).not.toContain('Clients');
    expect(names).not.toContain('This week');
  });
});

describe('Member page of a coaching space', () => {
  const member: Member = { id: MEMBER, name: 'Sara Ali', role: 'trainee', status: 'active', permissions: { editTargets: false, editPlan: false, buildOwnPlan: false }, joinedAt: new Date('2026-10-12T10:00:00Z'), endedAt: null, createdAt: new Date('2026-10-01T10:00:00Z'), staffPermissions: null, allTrainees: null, invite: { state: 'none' } };
  const members = { list: vi.fn(() => Promise.resolve(ok([member]))) } as unknown as MembersRepository;
  const client: CoachClient = { membershipId: MEMBER, name: 'Sara Ali', status: 'active', joinedAt: member.joinedAt, phone: '01012345678', sharesSolo: false, lastWorkoutAt: null, hasPlan: true };
  const coaching = { clients: vi.fn(() => Promise.resolve(ok([client]))) } as unknown as CoachingRepository;
  const page = (g: ManagedGym, withCoaching = true) => <MemberPage gym={g} memberId={MEMBER} members={members} loadLogo={() => Promise.resolve(null)} {...(withCoaching ? { coaching } : {})} />;

  it('adds the phone card with a WhatsApp link, and hides the desk card and the captains panel', async () => {
    await mount(page(gym('coach')));
    expect(q('[data-testid=coach-phone]')).not.toBeNull();
    expect(q('[data-testid=coach-phone-wa]')?.getAttribute('href')).toBe('https://wa.me/201012345678');
    expect(text()).not.toContain('Gym card');
  });
  it('adds the Overview / Check-ins tabs to an active client, and opens the Check-ins tab from its path', async () => {
    const checkins = { clients: coaching.clients, clientCheckins: vi.fn(() => Promise.resolve(ok([]))), weekStates: vi.fn(() => Promise.resolve(ok([]))), checkinDays: vi.fn(() => Promise.resolve(ok({ spaceDay: 5, clients: new Map() }))), markSeen: vi.fn() } as unknown as CoachingRepository;
    await mount(<MemberPage gym={gym('coach')} memberId={MEMBER} members={members} loadLogo={() => Promise.resolve(null)} coaching={checkins} />);
    const tabs = [...host.querySelectorAll('[data-testid=member-tabs] a')];
    expect(tabs.map((a) => [a.textContent, a.getAttribute('href'), a.getAttribute('aria-current')])).toEqual([['Overview', `/g/${GYM_ID}/members/${MEMBER}`, 'page'], ['Check-ins', `/g/${GYM_ID}/members/${MEMBER}/checkins`, null]]);
    expect(q('[data-testid=coach-phone]')).not.toBeNull();
    expect(q('[data-testid=checkins-tab]')).toBeNull();
    await mount(<MemberPage gym={gym('coach')} memberId={MEMBER} members={members} loadLogo={() => Promise.resolve(null)} coaching={checkins} tab="checkins" week="2026-12-12" />);
    expect(q('[data-testid=checkins-tab]')).not.toBeNull();
    expect(q('[data-testid=member-tab-checkins]')?.getAttribute('aria-current')).toBe('page');
    expect(q('[data-testid=coach-phone]')).toBeNull();
    expect(q('#member-name')).toBeNull();
    expect(checkins.clientCheckins).toHaveBeenCalledWith(MEMBER);
  });
  it('has no tabs on a gym, even when the path asks for the Check-ins tab', async () => {
    await mount(<MemberPage gym={gym('gym')} memberId={MEMBER} members={members} loadLogo={() => Promise.resolve(null)} coaching={coaching} tab="checkins" />);
    expect(q('[data-testid=member-tabs]')).toBeNull();
    expect(q('[data-testid=checkins-tab]')).toBeNull();
    expect(q('#member-name')).not.toBeNull();
  });
  it('shows no phone card on a gym', async () => {
    vi.mocked(coaching.clients).mockClear();
    await mount(page(gym('gym')));
    expect(q('[data-testid=coach-phone]')).toBeNull();
    expect(coaching.clients).not.toHaveBeenCalled();
  });
});

describe('Settings of a coaching space', () => {
  const settings = { reviewSignInStatus: vi.fn(() => Promise.resolve(ok(null))) } as unknown as GymSettingsRepository;
  const coaching = { close: vi.fn(() => Promise.resolve(ok({ ok: true, value: 4 }))), checkinDays: vi.fn(() => Promise.resolve(ok({ spaceDay: 5, clients: new Map() }))) } as unknown as CoachingRepository;
  const page = (g: ManagedGym) => <SettingsPage gym={g} settings={settings} loadLogo={() => Promise.resolve(null)} online onChanged={vi.fn()} coaching={coaching} />;
  it('hides the history choice and offers "Close my coaching" to the owner', async () => {
    await mount(page(gym('coach')));
    expect(text()).not.toContain('After a membership ends');
    expect(q('input[name=history]')).toBeNull();
    expect(q('[data-testid=coach-close]')?.textContent).toContain('Close my coaching');
  });
  it('adds the weekly check-in day to the owner of a coaching space only', async () => {
    await mount(page(gym('coach')));
    expect(q('[data-testid=space-checkin-day-select]')).not.toBeNull();
    await mount(page(gym('gym')));
    expect(q('[data-testid=space-checkin-day]')).toBeNull();
    await mount(page(gym('coach', 'captain')));
    expect(q('[data-testid=space-checkin-day]')).toBeNull();
  });
  it('keeps the history choice for a gym, and has no close card there', async () => {
    await mount(page(gym('gym')));
    expect(q('input[name=history]')).not.toBeNull();
    expect(q('[data-testid=coach-close]')).toBeNull();
  });
  it('shows no close card to a captain', async () => {
    await mount(page(gym('coach', 'captain')));
    expect(q('[data-testid=coach-close]')).toBeNull();
    expect(text()).not.toContain('After a membership ends');
  });
});
