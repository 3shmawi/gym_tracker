/* eslint-disable @typescript-eslint/no-explicit-any, @typescript-eslint/no-unnecessary-type-parameters */
import type { ComponentChildren } from 'preact';
import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi, type Mock } from 'vitest';
import type { FailureKind } from '../src/core/failure';
import { failed, ok } from '../src/core/result';
import type { Lang } from '../src/core/prefs';
import type { ManagedGym } from '../src/gyms/gyms';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import { I18nContext, makeI18n } from '../src/i18n';
import type { CaptainInvite, CaptainInvitesRepository, MyCaptainInvite } from '../src/members/captainInvites';
import type { Member, MembersRepository } from '../src/members/members';
import { AddCaptainPage } from '../src/pages/AddCaptainPage';
import { CaptainInvitesPage } from '../src/pages/CaptainInvitesPage';
import { MemberPage } from '../src/pages/MemberPage';
import { MembersPage } from '../src/pages/MembersPage';

const NOW = new Date();
const DAY = 86_400_000;
const GYM_ID = 'b0000000-0000-4000-8000-000000000001';
const id = (n: number) => `a0000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const gym = (role: 'owner' | 'captain' = 'owner'): ManagedGym => ({ id: GYM_ID, name: 'Power Gym', role, permissions: ALL_PERMISSIONS, allTrainees: true, logoPath: null, historyAfterEnd: 'readable', brandColor: null, kind: 'gym', memberCount: 5 });
const noFlags = { editTargets: false, editPlan: false, buildOwnPlan: false };

function member(n: number, over: Partial<Member> = {}): Member {
  return {
    id: id(n),
    name: `Person ${n}`,
    role: 'trainee',
    status: 'active',
    permissions: noFlags,
    joinedAt: new Date('2026-10-12T10:00:00Z'),
    endedAt: null,
    createdAt: new Date('2026-10-01T10:00:00Z'),
    staffPermissions: null,
    allTrainees: null,
    invite: { state: 'none' },
    ...over,
  };
}
const pendingCaptain = (n: number, name: string) => member(n, { name, role: 'captain', status: 'pending', joinedAt: null, staffPermissions: ALL_PERMISSIONS, allTrainees: true });
const members = [
  member(1, { name: 'Mohamed Hassan', role: 'owner' }),
  member(3, { name: 'Ahmed Samir' }),
  member(4, { name: 'Mona Youssef' }),
  pendingCaptain(10, 'Karim Adel'),
  pendingCaptain(11, 'Laila Fathy'),
  pendingCaptain(12, 'Old Coded'),
];

const invite = (n: number, email: string, expiresInDays: number): CaptainInvite => ({
  membershipId: id(n),
  email,
  sentAt: new Date(NOW.getTime() - DAY),
  expiresAt: new Date(NOW.getTime() + expiresInDays * DAY),
});

type Async = Mock<(...args: any[]) => Promise<any>>;
interface FakeInvites {
  repo: CaptainInvitesRepository;
  invite: Async;
  list: Async;
  resend: Async;
  revoke: Async;
  mine: Async;
  answer: Async;
}
function fakeInvites(over: Partial<Record<keyof Omit<FakeInvites, 'repo'>, unknown>> = {}): FakeInvites {
  const f = {
    invite: vi.fn(() => Promise.resolve(ok(id(99)))),
    list: vi.fn(() => Promise.resolve(ok([invite(10, 'karim@example.com', 5), invite(11, 'laila@example.com', -1)]))),
    resend: vi.fn(() => Promise.resolve(ok(new Date(NOW.getTime() + 7 * DAY)))),
    revoke: vi.fn(() => Promise.resolve(ok(undefined))),
    mine: vi.fn(() => Promise.resolve(ok([]))),
    answer: vi.fn(() => Promise.resolve(ok(undefined))),
    ...over,
  } as Omit<FakeInvites, 'repo'>;
  return { ...f, repo: f as unknown as CaptainInvitesRepository };
}
function fakeMembers(list: Member[] = members) {
  const f = { list: vi.fn(() => Promise.resolve(ok(list))), scopeRows: vi.fn(() => Promise.resolve(ok([]))) };
  return { ...f, repo: f as unknown as MembersRepository };
}

let host: HTMLElement;
beforeEach(() => {
  host = document.createElement('div');
  document.body.appendChild(host);
});
afterEach(async () => {
  await act(() => {
    render(null, host);
  });
  host.remove();
  vi.restoreAllMocks();
});

async function mount(node: ComponentChildren, lang: Lang = 'en') {
  await act(() => {
    render(null, host);
    render(<I18nContext.Provider value={makeI18n(lang)}>{node}</I18nContext.Provider>, host);
  });
  await flush();
}
const flush = () => act(async () => { await Promise.resolve(); });
const q = (selector: string) => host.querySelector<HTMLElement>(selector);
function m<T extends Element = HTMLElement>(selector: string): T {
  const el = host.querySelector<T>(selector);
  if (!el) throw new Error(`missing ${selector}`);
  return el;
}
const text = () => host.textContent;
function button(label: string | RegExp): HTMLButtonElement {
  const found = [...document.querySelectorAll('button')].find((b) => (typeof label === 'string' ? b.textContent.trim() === label : label.test(b.textContent)));
  if (!found) throw new Error(`no button ${String(label)}`);
  return found;
}
async function click(el: Element) {
  await act(() => { (el as HTMLElement).click(); });
  await flush();
  await flush();
}
async function type(el: HTMLInputElement | HTMLTextAreaElement, value: string) {
  await act(() => {
    el.value = value;
    el.dispatchEvent(new Event('input', { bubbles: true }));
  });
}
const submit = async () => {
  await act(() => { m<HTMLFormElement>('[data-testid=add-captain-form]').dispatchEvent(new Event('submit', { bubbles: true, cancelable: true })); });
  await flush();
  await flush();
};
const fill = async (name: string, email: string) => {
  await type(m<HTMLInputElement>('[data-testid=captain-name]'), name);
  await type(m<HTMLInputElement>('[data-testid=captain-email]'), email);
};

describe('AddCaptainPage', () => {
  const page = (inv: FakeInvites, mem = fakeMembers(), g = gym()) => <AddCaptainPage gym={g} members={mem.repo} captainInvites={inv.repo} />;

  it('shows the form with the full captain preset and all trainees selected', async () => {
    await mount(page(fakeInvites()));
    expect(q('h1')?.textContent).toBe('Add a captain');
    expect(m<HTMLInputElement>('[data-testid=captain-name]').maxLength).toBe(40);
    const email = m<HTMLInputElement>('[data-testid=captain-email]');
    expect(email.type).toBe('email');
    expect(email.autocomplete).toBe('off');
    expect(button('Full captain').getAttribute('aria-pressed')).toBe('true');
    expect((document.querySelector('input[name=staff-scope]') as HTMLInputElement).checked).toBe(true);
  });

  it('tells a captain only the owner can add captains', async () => {
    await mount(page(fakeInvites(), fakeMembers(), gym('captain')));
    expect(text()).toContain("Only the gym's owner can add captains");
    expect(q('[data-testid=add-captain-form]')).toBeNull();
  });

  it('validates name and email before asking the server', async () => {
    const inv = fakeInvites();
    await mount(page(inv));
    await submit();
    expect(inv.invite).not.toHaveBeenCalled();
    expect(text()).toContain('Type a name of 1 to 40 characters.');
    expect(text()).toContain('Type a full email, like name@example.com.');
    await fill('Karim', 'not an email');
    await submit();
    expect(inv.invite).not.toHaveBeenCalled();
    expect(m('[data-testid=captain-email]').getAttribute('aria-invalid')).toBe('true');
  });

  it('saves, then shows the message with the gym, the email and the origin', async () => {
    const inv = fakeInvites();
    await mount(page(inv));
    await fill('  Karim Adel ', 'Karim@Example.com');
    await click(button('Add captain'));
    expect(inv.invite).toHaveBeenCalledTimes(1);
    const args = inv.invite.mock.calls[0] ?? [];
    expect(args[0]).toBe(GYM_ID);
    expect(args[1]).toBe('Karim Adel');
    expect(args[2]).toBe('karim@example.com');
    expect([...(args[3] as Set<string>)].sort()).toEqual([...ALL_PERMISSIONS].sort());
    expect(args[4]).toBe(true);
    expect(text()).toContain('Invite ready');
    const message = m<HTMLTextAreaElement>('[data-testid=invite-message]');
    expect(message.readOnly).toBe(true);
    expect(message.value).toBe(`You were added as a captain of Power Gym. Open ${window.location.origin} and sign in with karim@example.com.`);
    expect(q('[data-testid=captain-save]')).toBeNull();
  });

  it('sends the chosen trainees when "Only these" is picked', async () => {
    const inv = fakeInvites();
    await mount(page(inv));
    await fill('Karim', 'k@example.com');
    await act(() => { (document.querySelectorAll('input[name=staff-scope]')[1] as HTMLElement).click(); });
    await flush();
    await act(() => { (host.querySelector('.scope-list input[type=checkbox]') as HTMLElement).click(); });
    await click(button('Add captain'));
    const args = inv.invite.mock.calls[0] ?? [];
    expect(args[4]).toBe(false);
    expect(args[5]).toEqual([id(3)]);
  });

  it('copies the message, and selects it with a hint when copying fails', async () => {
    const write = vi.fn(() => Promise.resolve());
    Object.defineProperty(navigator, 'clipboard', { value: { writeText: write }, configurable: true });
    await mount(page(fakeInvites()));
    await fill('Karim', 'k@example.com');
    await click(button('Add captain'));
    await click(m('[data-testid=invite-copy]'));
    expect(write).toHaveBeenCalledWith(m<HTMLTextAreaElement>('[data-testid=invite-message]').value);
    expect(text()).toContain('Message copied.');
    write.mockRejectedValueOnce(new Error('denied'));
    await click(m('[data-testid=invite-copy]'));
    expect(text()).toContain("Couldn't copy. The message is selected");
    expect(document.activeElement).toBe(m('[data-testid=invite-message]'));
  });

  it('offers another captain with a clean form', async () => {
    await mount(page(fakeInvites()));
    await fill('Karim', 'k@example.com');
    await click(button('Add captain'));
    await click(button('Add another captain'));
    expect(m<HTMLInputElement>('[data-testid=captain-name]').value).toBe('');
    expect(m<HTMLInputElement>('[data-testid=captain-email]').value).toBe('');
  });

  it.each([
    ['already_invited', 'This email already has an invite. Open the captain to resend it.'],
    ['already_member', 'This person is already a member of this gym.'],
    ['too_many_pending_invites', 'You have 20 invites waiting. Revoke some first.'],
    ['invite_rate_limited', 'Too many invites today. Try again tomorrow.'],
    ['invalid_email', "That doesn't look like an email address."],
  ])('shows the message for %s and keeps the form', async (kind, expected) => {
    const inv = fakeInvites({ invite: vi.fn(() => Promise.resolve(failed({ kind: kind as FailureKind }))) });
    await mount(page(inv));
    await fill('Karim', 'k@example.com');
    await click(button('Add captain'));
    expect(m('[role=alert]').textContent).toContain(expected);
    expect(m<HTMLInputElement>('[data-testid=captain-name]').value).toBe('Karim');
    expect(q('[data-testid=invite-message]')).toBeNull();
  });

  it('is disabled offline, with the hint', async () => {
    vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false);
    const inv = fakeInvites();
    await mount(page(inv));
    expect(m<HTMLButtonElement>('[data-testid=captain-save]').disabled).toBe(true);
    expect(text()).toContain("The button comes back when you're online.");
  });

  it('renders in Arabic', async () => {
    await mount(page(fakeInvites()), 'ar');
    expect(q('h1')?.textContent).toBe('زوّد كابتن');
    expect(m<HTMLButtonElement>('[data-testid=captain-save]').textContent).toBe('زوّد الكابتن');
  });
});

const mineInvite = (n: number, gymName: string, inviter: string | null = 'Mohamed', kind: MyCaptainInvite['kind'] = 'captain', terms: string | null = null): MyCaptainInvite => ({ kind, terms, membershipId: id(n), gymId: GYM_ID, gymName, inviterName: inviter, expiresAt: new Date(NOW.getTime() + 5 * DAY) });

describe('CaptainInvitesPage', () => {
  const page = (inv: FakeInvites, list: MyCaptainInvite[], over: { hasGym?: boolean; onAnswered?: Mock; onStale?: Mock; onNotNow?: Mock } = {}) => (
    <CaptainInvitesPage invites={list} hasGym={over.hasGym ?? false} captainInvites={inv.repo} online onAnswered={over.onAnswered ?? vi.fn()} onStale={over.onStale ?? vi.fn()} onNotNow={over.onNotNow ?? vi.fn()} />
  );

  it('shows each invite with the gym, the inviter and the deadline', async () => {
    await mount(page(fakeInvites(), [mineInvite(1, 'Power Gym'), mineInvite(2, 'Iron House', null)]));
    expect(m('[data-testid=captain-invites]')).not.toBeNull();
    expect([...host.querySelectorAll('h2')].map((h) => h.textContent)).toEqual(['Power Gym added you as a captain', 'Iron House added you as a captain']);
    expect(text()).toContain('Invited by Mohamed');
    expect(text()).not.toContain('Invited by Iron');
    expect(text()).toContain('Answer by');
    expect(host.querySelectorAll('[data-testid=invite-accept]')).toHaveLength(2);
  });

  it('words a coaching invite as coaching, in English and Arabic, and the page as a coaching one when only those wait', async () => {
    await mount(page(fakeInvites(), [mineInvite(1, 'Coach Space', null, 'coach')]));
    expect(q('h1')?.textContent).toBe('Coaching invite');
    expect(q('h2')?.textContent).toBe('Coach Space: Azm invited you to coach your own clients.');
    expect(host.querySelectorAll('[data-testid=invite-accept]')).toHaveLength(1);
    await click(m('[data-testid=invite-decline]'));
    expect(m('[role=dialog]').textContent).toContain("You won't get a coaching space");
    await mount(page(fakeInvites(), [mineInvite(1, 'مساحة', null, 'coach')]), 'ar');
    expect(q('h2')?.textContent).toBe('مساحة: Azm دعاك تدرّب عملاءك بنفسك.');
    // A captain invite beside it keeps the captain wording for the page.
    await mount(page(fakeInvites(), [mineInvite(1, 'Coach Space', null, 'coach'), mineInvite(2, 'Power Gym')]));
    expect(q('h1')?.textContent).toBe('Captain invites');
    expect([...host.querySelectorAll('h2')].map((h) => h.textContent)).toEqual(['Coach Space: Azm invited you to coach your own clients.', 'Power Gym added you as a captain']);
  });

  it('says "You already have a coaching space." when accepting is refused with already_coach', async () => {
    const inv = fakeInvites({ answer: vi.fn(() => Promise.resolve(failed({ kind: 'conflict', reason: 'already_coach' }))) });
    await mount(page(inv, [mineInvite(1, 'Coach Space', null, 'coach')]));
    await click(m('[data-testid=invite-accept]'));
    expect(q('[role=alert]')?.textContent).toContain('You already have a coaching space.');
  });

  it('accepts: asks the server, then tells the app', async () => {
    const inv = fakeInvites();
    const onAnswered = vi.fn();
    const list = [mineInvite(1, 'Power Gym')];
    await mount(page(inv, list, { onAnswered }));
    await click(m('[data-testid=invite-accept]'));
    expect(inv.answer).toHaveBeenCalledWith(id(1), true);
    expect(onAnswered).toHaveBeenCalledWith(list[0], true);
  });

  it('an owner invite needs both boxes, then accepts with the terms it showed', async () => {
    const inv = fakeInvites();
    await mount(page(inv, [mineInvite(1, 'Power Gym', null, 'owner', '2030-01-01')]));
    expect(q('h1')?.textContent).toBe('Gym invitation');
    expect(q('h2')?.textContent).toBe('Invitation to run Power Gym');
    expect(text()).toContain('I may accept them for this gym.');
    expect([...host.querySelectorAll('a')].map((a) => [a.getAttribute('href'), a.getAttribute('target'), a.getAttribute('rel')])).toEqual([
      ['https://azmm.pages.dev/gym-terms.html', '_blank', 'noopener'],
      ['https://azmm.pages.dev/privacy.html', '_blank', 'noopener'],
    ]);
    const accept = () => m<HTMLButtonElement>('[data-testid=invite-accept]');
    expect(accept().disabled).toBe(true);
    await click(m('[data-testid=invite-terms]'));
    expect(accept().disabled).toBe(true);
    await click(m('[data-testid=invite-deletion]'));
    await click(accept());
    expect(inv.answer).toHaveBeenCalledWith(id(1), true, '2030-01-01');
  });

  it('words a coach’s box for the coaching space, and shows no box without terms', async () => {
    await mount(page(fakeInvites(), [mineInvite(1, 'Coach Space', null, 'coach', '2030-01-01')]));
    expect(text()).toContain('I may accept them for my coaching space.');
    await mount(page(fakeInvites(), [mineInvite(2, 'Coach Space', null, 'coach')]));
    expect(host.querySelector('[data-testid=invite-terms]')).toBeNull();
    expect((m<HTMLButtonElement>('[data-testid=invite-accept]')).disabled).toBe(false);
  });

  it.each(['terms_changed', 'terms_required'])('%s reads the invites again and says so', async (reason) => {
    const inv = fakeInvites({ answer: vi.fn(() => Promise.resolve(failed({ kind: 'invalid', reason }))) });
    const onStale = vi.fn();
    const onAnswered = vi.fn();
    await mount(page(inv, [mineInvite(1, 'Power Gym', null, 'owner', '2030-01-01')], { onStale, onAnswered }));
    await click(m('[data-testid=invite-terms]'));
    await click(m('[data-testid=invite-deletion]'));
    await click(m('[data-testid=invite-accept]'));
    expect(onStale).toHaveBeenCalledOnce();
    expect(onAnswered).not.toHaveBeenCalled();
    expect(q('[role=alert]')?.textContent).toContain('The terms were updated.');
    expect((m<HTMLInputElement>('[data-testid=invite-terms]')).checked).toBe(false);
  });

  it('declines only after a confirmation', async () => {
    const inv = fakeInvites();
    const onAnswered = vi.fn();
    const list = [mineInvite(1, 'Power Gym')];
    await mount(page(inv, list, { onAnswered }));
    await click(m('[data-testid=invite-decline]'));
    expect(inv.answer).not.toHaveBeenCalled();
    expect(m('[role=dialog]').textContent).toContain('Decline the invite from Power Gym?');
    await click(button('Cancel'));
    expect(q('[role=dialog]')).toBeNull();
    expect(inv.answer).not.toHaveBeenCalled();
    await click(m('[data-testid=invite-decline]'));
    await click(m('[role=dialog] .btn.danger'));
    expect(inv.answer).toHaveBeenCalledWith(id(1), false);
    expect(onAnswered).toHaveBeenCalledWith(list[0], false);
  });

  it('shows the failure on that card and keeps it', async () => {
    const inv = fakeInvites({ answer: vi.fn(() => Promise.resolve(failed({ kind: 'invite_expired' }))) });
    const onAnswered = vi.fn();
    await mount(page(inv, [mineInvite(1, 'Power Gym'), mineInvite(2, 'Iron House')], { onAnswered }));
    await click(host.querySelectorAll('[data-testid=invite-accept]')[0] as HTMLElement);
    const cards = [...host.querySelectorAll('li')];
    expect(cards[0]?.textContent).toContain('This invite has expired. Ask the owner to send it again.');
    expect(cards[1]?.textContent).not.toContain('expired');
    expect(onAnswered).not.toHaveBeenCalled();
    expect(m<HTMLButtonElement>('[data-testid=invite-accept]').disabled).toBe(false);
  });

  it('shows "Not now" only when the person already has a gym', async () => {
    const onNotNow = vi.fn();
    await mount(page(fakeInvites(), [mineInvite(1, 'Power Gym')], { hasGym: false }));
    expect(() => button('Not now')).toThrow();
    await mount(page(fakeInvites(), [mineInvite(1, 'Power Gym')], { hasGym: true, onNotNow }));
    await click(button('Not now'));
    expect(onNotNow).toHaveBeenCalledTimes(1);
  });

  it('disables the answers offline', async () => {
    vi.spyOn(navigator, 'onLine', 'get').mockReturnValue(false);
    await mount(<CaptainInvitesPage invites={[mineInvite(1, 'Power Gym')]} hasGym={false} captainInvites={fakeInvites().repo} online={false} onAnswered={vi.fn()} onStale={vi.fn()} onNotNow={vi.fn()} />);
    expect(m<HTMLButtonElement>('[data-testid=invite-accept]').disabled).toBe(true);
  });

  it('shows hostile names as text', async () => {
    await mount(page(fakeInvites(), [mineInvite(1, '<img src=x onerror=alert(1)>', '<b>x</b>')]));
    expect(q('img')).toBeNull();
    expect(text()).toContain('<img src=x onerror=alert(1)> added you as a captain');
  });

  it('renders in Arabic', async () => {
    await mount(page(fakeInvites(), [mineInvite(1, 'Power Gym')]), 'ar');
    expect(m('h2').textContent).toBe('Power Gym ضافك كابتن');
    expect(m('[data-testid=invite-accept]').textContent).toBe('اقبل');
  });
});

describe('MembersPage: invite chips', () => {
  it('shows sent, expired and added-with-a-code for pending captains (owner)', async () => {
    const inv = fakeInvites({ list: vi.fn(() => Promise.resolve(ok([invite(10, 'karim@example.com', 5), invite(11, 'laila@example.com', -1)]))) });
    await mount(<MembersPage gym={gym()} members={fakeMembers().repo} captainInvites={inv.repo} />);
    const row = (name: string) => [...host.querySelectorAll('table.t tbody tr')].find((r) => r.textContent.includes(name))?.textContent ?? '';
    expect(inv.list).toHaveBeenCalledWith(GYM_ID);
    expect(row('Karim Adel')).toMatch(/Invite sent · expires \d{1,2} \w+ \d{4}/);
    expect(row('Laila Fathy')).toContain('Invite expired');
    expect(row('Old Coded')).toContain('Added with a code — invite by email instead');
    expect(row('Karim Adel')).not.toContain('No code');
  });

  it('keeps the plain status when the invites cannot be loaded, and for captains who are not owners', async () => {
    const down = fakeInvites({ list: vi.fn(() => Promise.resolve(failed({ kind: 'server' }))) });
    await mount(<MembersPage gym={gym()} members={fakeMembers().repo} captainInvites={down.repo} />);
    expect(text()).not.toContain('Invite sent');
    const unavailable = fakeInvites({ list: vi.fn(() => Promise.resolve(ok(null))) });
    await mount(<MembersPage gym={gym()} members={fakeMembers().repo} captainInvites={unavailable.repo} />);
    expect(text()).not.toContain('Added with a code');
    const other = fakeInvites();
    await mount(<MembersPage gym={gym('captain')} members={fakeMembers().repo} captainInvites={other.repo} />);
    expect(other.list).not.toHaveBeenCalled();
  });
});

describe('MemberPage: the invite panel of a pending captain', () => {
  const page = (inv: FakeInvites, memberId: number, g = gym()) => <MemberPage gym={g} memberId={id(memberId)} members={fakeMembers().repo} loadLogo={() => Promise.resolve(null)} captainInvites={inv.repo} />;

  it('shows the email, the dates and the actions, and no code panel', async () => {
    await mount(page(fakeInvites(), 10));
    const panel = m('[data-testid=captain-invite]');
    expect(panel.querySelector('h2')?.textContent).toBe('Invite');
    expect(panel.textContent).toContain('karim@example.com');
    expect(panel.textContent).toContain('Sent ');
    expect(panel.textContent).toContain('Expires ');
    for (const label of ['Copy message', 'Resend', 'Revoke']) expect(button(label)).toBeTruthy();
    expect(() => button('Make a new code')).toThrow();
  });

  it('shows "Expired" for an expired invite', async () => {
    await mount(page(fakeInvites(), 11));
    expect(m('[data-testid=captain-invite]').textContent).toContain('Expired');
  });

  it('copies the message', async () => {
    const write = vi.fn(() => Promise.resolve());
    Object.defineProperty(navigator, 'clipboard', { value: { writeText: write }, configurable: true });
    await mount(page(fakeInvites(), 10));
    await click(button('Copy message'));
    expect(write).toHaveBeenCalledWith(`You were added as a captain of Power Gym. Open ${window.location.origin} and sign in with karim@example.com.`);
  });

  it('resends and shows the new expiry', async () => {
    const inv = fakeInvites();
    await mount(page(inv, 11));
    await click(button('Resend'));
    expect(inv.resend).toHaveBeenCalledWith(id(11));
    expect(m('[data-testid=captain-invite]').textContent).toContain('Invite renewed. It now expires');
    expect(m('[data-testid=captain-invite]').textContent).not.toContain('Expired');
  });

  it('shows a failed resend', async () => {
    const inv = fakeInvites({ resend: vi.fn(() => Promise.resolve(failed({ kind: 'invite_rate_limited' }))) });
    await mount(page(inv, 10));
    await click(button('Resend'));
    expect(m('[data-testid=captain-invite] [role=alert]').textContent).toContain('Too many invites today.');
  });

  it('revokes after a confirmation', async () => {
    const inv = fakeInvites();
    await mount(page(inv, 10));
    await click(button('Revoke'));
    expect(inv.revoke).not.toHaveBeenCalled();
    expect(m('[role=dialog]').textContent).toContain('Revoke the invite for Karim Adel?');
    await click(button('Cancel'));
    expect(inv.revoke).not.toHaveBeenCalled();
    await click(button('Revoke'));
    await click(m('[role=dialog] .btn.danger'));
    expect(inv.revoke).toHaveBeenCalledWith(id(10));
  });

  it('offers only Revoke for a captain added with a code', async () => {
    await mount(page(fakeInvites(), 12));
    const panel = m('[data-testid=captain-invite]');
    expect(panel.textContent).toContain('Added with a code — invite by email instead');
    expect(() => button('Resend')).toThrow();
    expect(() => button('Copy message')).toThrow();
    expect(button('Revoke')).toBeTruthy();
  });

  it('has no invite panel for a captain who is not the owner', async () => {
    await mount(page(fakeInvites(), 10, gym('captain')));
    expect(q('[data-testid=captain-invite]')).toBeNull();
  });
});
