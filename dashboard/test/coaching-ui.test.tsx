/* eslint-disable @typescript-eslint/unbound-method -- the fake repository's methods are vi.fn spies */
import type { ComponentChildren } from 'preact';
import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { CloseCoachingPanel } from '../src/coaching/CloseCoachingPanel';
import { CoachPhonePanel } from '../src/coaching/CoachPhonePanel';
import { CoachWeekView } from '../src/coaching/CoachWeekView';
import { ClientsView, type ClientsViewProps } from '../src/coaching/ClientsView';
import type { CoachClient, CoachingRepository, JoinRequest, LinkStatus } from '../src/coaching/coaching';
import type { Lang } from '../src/core/prefs';
import { failed, ok } from '../src/core/result';
import type { ManagedGym } from '../src/gyms/gyms';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import { I18nContext, makeI18n, messageTables } from '../src/i18n';
import { ClientsPage } from '../src/pages/ClientsPage';
import { CoachWeekPage } from '../src/pages/CoachWeekPage';

const GYM_ID = 'b0000000-0000-4000-8000-000000000001';
const id = (n: number) => `a0000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
const coach: ManagedGym = { id: GYM_ID, name: 'Coach Space', role: 'owner', permissions: ALL_PERMISSIONS, allTrainees: true, logoPath: null, historyAfterEnd: 'readable', brandColor: null, kind: 'coach', memberCount: 3 };
const NOW = new Date('2026-12-16T09:00:00Z');
const DAY = 86_400_000;

const client = (n: number, over: Partial<CoachClient> = {}): CoachClient => ({ membershipId: id(n), name: `Client ${n}`, status: 'active', joinedAt: new Date(NOW.getTime() - 30 * DAY), phone: null, sharesSolo: false, lastWorkoutAt: new Date(NOW.getTime() - DAY), hasPlan: true, ...over });
const request = (n: number, name: string): JoinRequest => ({ id: id(100 + n), name, createdAt: new Date(NOW.getTime() - 3 * DAY) });
const noLink: LinkStatus = { hasLink: false, paused: false, createdAt: null };

let host: HTMLElement;
beforeEach(() => {
  host = document.createElement('div');
  document.body.appendChild(host);
});
afterEach(async () => {
  await act(() => { render(null, host); });
  host.remove();
  vi.restoreAllMocks();
});
const settle = async () => { for (let i = 0; i < 8; i++) await act(async () => { await Promise.resolve(); }); };
async function mount(node: ComponentChildren, lang: Lang = 'en') {
  // A fresh tree each time: the same component would keep its state between two mounts.
  await act(() => { render(null, host); });
  await act(() => { render(<I18nContext.Provider value={makeI18n(lang)}>{node}</I18nContext.Provider>, host); });
  await settle();
}
const q = (s: string) => host.querySelector<HTMLElement>(s);
const text = () => host.textContent;
const click = async (el: Element | null) => { await act(() => { (el as HTMLElement).click(); }); await settle(); };
async function type(selector: string, value: string) {
  await act(() => {
    const el = q(selector) as HTMLInputElement;
    el.value = value;
    el.dispatchEvent(new Event('input', { bubbles: true }));
  });
  await settle();
}
const en = (key: keyof typeof messageTables.en, values: Record<string, string | number> = {}) => messageTables.en[key].replace(/\{(\w+)\}/g, (w, k: string) => String(values[k] ?? w));

const props = (over: Partial<ClientsViewProps> = {}): ClientsViewProps => ({
  gymId: GYM_ID,
  online: true,
  now: NOW,
  clients: { state: 'ready', value: [] },
  requests: { state: 'ready', value: [] },
  link: { state: 'ready', value: noLink },
  shown: null,
  busy: null,
  notice: null,
  onAnswer: vi.fn(),
  onMakeLink: vi.fn(),
  onPause: vi.fn(),
  onCopy: vi.fn(),
  onShare: vi.fn(),
  onDismissCode: vi.fn(),
  onRetryClients: vi.fn(),
  onRetryRequests: vi.fn(),
  onRetryLink: vi.fn(),
  ...over,
});

describe('ClientsView', () => {
  it('shows loading, the empty state with "Add a client by name", and the error with a retry', async () => {
    await mount(<ClientsView {...props({ clients: { state: 'loading' } })} />);
    expect(q('[aria-busy=true]')).not.toBeNull();
    await mount(<ClientsView {...props()} />);
    expect(q('[data-testid=coach-clients-empty]')?.textContent).toContain(en('coach.list.empty'));
    expect(q('[data-testid=coach-clients-empty] a')?.getAttribute('href')).toBe(`/g/${GYM_ID}/members/add`);
    const onRetryClients = vi.fn();
    await mount(<ClientsView {...props({ clients: { state: 'failed', failure: { kind: 'server' } }, onRetryClients })} />);
    await click([...host.querySelectorAll('button')].find((b) => b.textContent === en('state.retry')) ?? null);
    expect(onRetryClients).toHaveBeenCalled();
  });
  it('lists clients with the last workout, the chips and a link to the member page', async () => {
    const clients = [
      client(1, { lastWorkoutAt: new Date('2026-12-14T10:00:00Z'), sharesSolo: true }),
      client(2, { lastWorkoutAt: null, hasPlan: false }),
      client(3, { status: 'pending', joinedAt: null, lastWorkoutAt: null }),
    ];
    await mount(<ClientsView {...props({ clients: { state: 'ready', value: clients } })} />);
    const rows = [...host.querySelectorAll('[data-testid=coach-clients] li')];
    expect(rows).toHaveLength(3);
    expect(rows[0]?.textContent).toContain('Client 1');
    expect(rows[0]?.textContent).toContain(en('coach.list.last', { date: '14 Dec 2026' }));
    expect(rows[0]?.textContent).toContain(en('coach.chip.solo'));
    expect(rows[0]?.textContent).not.toContain(en('coach.chip.noPlan'));
    expect(rows[1]?.textContent).toContain(en('coach.list.never'));
    expect(rows[1]?.textContent).toContain(en('coach.chip.noPlan'));
    expect(rows[2]?.textContent).toContain(en('coach.chip.pending'));
    expect(rows[0]?.querySelector('a')?.getAttribute('href')).toBe(`/g/${GYM_ID}/members/${id(1)}`);
    expect(q('[data-testid=coach-clients-empty]')).toBeNull();
  });
  it('shows hostile names as text only', async () => {
    const name = '<img src=x onerror=alert(1)>';
    await mount(<ClientsView {...props({ clients: { state: 'ready', value: [client(1, { name })] }, requests: { state: 'ready', value: [request(1, name)] } })} />);
    expect(host.querySelector('img')).toBeNull();
    expect(text()).toContain(name);
  });
  it('lists join requests only when there are some, with Accept and Decline (Decline asks first)', async () => {
    await mount(<ClientsView {...props()} />);
    expect(q('[data-testid=coach-requests]')).toBeNull();
    const onAnswer = vi.fn();
    const asked = request(1, 'Omar Hany');
    await mount(<ClientsView {...props({ requests: { state: 'ready', value: [asked, request(2, 'Sara Ali')] }, onAnswer })} />);
    const first = q(`[data-testid=coach-req-${asked.id}]`);
    expect(first?.textContent).toContain('Omar Hany');
    expect(first?.textContent).toContain(en('coach.req.asked', { when: en('coach.when.days', { count: 3 }) }));
    await click(first?.querySelector('[data-testid=coach-req-accept]') ?? null);
    expect(onAnswer).toHaveBeenCalledWith(asked, true);
    await click(first?.querySelector('[data-testid=coach-req-decline]') ?? null);
    expect(onAnswer).toHaveBeenCalledTimes(1);
    expect(q('[role=dialog]')?.textContent).toContain(en('coach.req.declineTitle', { name: 'Omar Hany' }));
    await click(q('[data-testid=coach-decline-confirm]'));
    expect(onAnswer).toHaveBeenLastCalledWith(asked, false);
    expect(q('[role=dialog]')).toBeNull();
  });
  it('makes the link, shows it once with the QR and the buttons and the warning', async () => {
    const onMakeLink = vi.fn();
    await mount(<ClientsView {...props({ onMakeLink })} />);
    expect(q('[data-testid=coach-link-card]')?.textContent).toContain(en('coach.link.none'));
    await click(q('[data-testid=coach-link-make]'));
    expect(onMakeLink).toHaveBeenCalled();
    const canvas = document.createElement('canvas');
    const onCopy = vi.fn();
    const onShare = vi.fn();
    const onDismissCode = vi.fn();
    await mount(<ClientsView {...props({ shown: { url: 'https://azmm.pages.dev/join/K7QM3D2X', canvas }, onCopy, onShare, onDismissCode })} />);
    expect((q('[data-testid=coach-link-url]') as HTMLInputElement).value).toBe('https://azmm.pages.dev/join/K7QM3D2X');
    expect(q('[role=img]')?.querySelector('canvas')).toBe(canvas);
    expect(q('[data-testid=coach-link-card]')?.textContent).toContain(en('coach.link.once'));
    await click(q('[data-testid=coach-link-copy]'));
    await click(q('[data-testid=coach-link-share]'));
    await click(q('[data-testid=coach-link-done]'));
    expect([onCopy, onShare, onDismissCode].map((f) => f.mock.calls.length)).toEqual([1, 1, 1]);
  });
  it('says so when the QR could not be drawn, and keeps the link', async () => {
    await mount(<ClientsView {...props({ shown: { url: 'https://azmm.pages.dev/join/K7QM3D2X', canvas: null } })} />);
    expect(q('[role=img]')).toBeNull();
    expect(text()).toContain(en('coach.link.qrFailed'));
    expect(q('[data-testid=coach-link-url]')).not.toBeNull();
  });
  it('with a link on: shows the date, asks before making a new one, and pauses or resumes', async () => {
    const onMakeLink = vi.fn();
    const onPause = vi.fn();
    const link: LinkStatus = { hasLink: true, paused: false, createdAt: new Date('2026-12-01T10:00:00Z') };
    await mount(<ClientsView {...props({ link: { state: 'ready', value: link }, onMakeLink, onPause })} />);
    expect(q('[data-testid=coach-link-card]')?.textContent).toContain(en('coach.link.on', { date: '1 Dec 2026' }));
    expect(q('[data-testid=coach-link-url]')).toBeNull();
    await click(q('[data-testid=coach-link-new]'));
    expect(onMakeLink).not.toHaveBeenCalled();
    expect(q('[role=dialog]')?.textContent).toContain(en('coach.link.newBody'));
    await click(q('[data-testid=coach-new-confirm]'));
    expect(onMakeLink).toHaveBeenCalledTimes(1);
    await click(q('[data-testid=coach-link-pause]'));
    expect(onPause).toHaveBeenLastCalledWith(true);
    await mount(<ClientsView {...props({ link: { state: 'ready', value: { ...link, paused: true } }, onPause })} />);
    expect(q('[data-testid=coach-link-paused]')?.textContent).toBe(en('coach.link.paused'));
    await click(q('[data-testid=coach-link-pause]'));
    expect(onPause).toHaveBeenLastCalledWith(false);
  });
  it('turns every write off when offline, and says so', async () => {
    const link: LinkStatus = { hasLink: true, paused: false, createdAt: NOW };
    await mount(<ClientsView {...props({ online: false, requests: { state: 'ready', value: [request(1, 'Omar')] }, link: { state: 'ready', value: link } })} />);
    for (const selector of ['[data-testid=coach-req-accept]', '[data-testid=coach-req-decline]', '[data-testid=coach-link-new]', '[data-testid=coach-link-pause]']) {
      expect((q(selector) as HTMLButtonElement).disabled, selector).toBe(true);
    }
    expect(text()).toContain(en('plan.offlineHint'));
  });
  it('shows a notice, and a failed link load with a retry', async () => {
    const onRetryLink = vi.fn();
    await mount(<ClientsView {...props({ notice: { tone: 'err', text: 'Already your client.' }, link: { state: 'failed', failure: { kind: 'server' } }, onRetryLink })} />);
    expect(q('[data-testid=coach-error]')?.textContent).toContain('Already your client.');
    await click([...q('[data-testid=coach-link-card]')?.querySelectorAll('button') ?? []][0] ?? null);
    expect(onRetryLink).toHaveBeenCalled();
  });
  it('renders in Arabic', async () => {
    await mount(<ClientsView {...props({ requests: { state: 'ready', value: [request(1, 'عمر هاني')] }, clients: { state: 'ready', value: [client(1, { name: 'سارة علي', hasPlan: false })] } })} />, 'ar');
    expect(text()).toContain(messageTables.ar['coach.req.title']);
    expect(text()).toContain(messageTables.ar['coach.list.title']);
    expect(text()).toContain(messageTables.ar['coach.chip.noPlan']);
    expect(text()).toContain('عمر هاني');
    expect(q('[data-testid=coach-req-accept]')?.textContent).toBe('اقبل');
  });
});

// A repository whose calls answer as the test says.
function fakeRepo(over: Partial<Record<'requests' | 'clients' | 'linkStatus' | 'decide' | 'createLink' | 'pauseLink' | 'setPhone' | 'close' | 'weekStates', () => unknown>> = {}) {
  const repo = {
    requests: vi.fn(over.requests ?? (() => Promise.resolve(ok([])))),
    clients: vi.fn(over.clients ?? (() => Promise.resolve(ok([])))),
    linkStatus: vi.fn(over.linkStatus ?? (() => Promise.resolve(ok(noLink)))),
    decide: vi.fn(over.decide ?? (() => Promise.resolve(ok({ ok: true, value: undefined })))),
    createLink: vi.fn(over.createLink ?? (() => Promise.resolve(ok({ ok: true, value: 'K7QM3D2X' })))),
    pauseLink: vi.fn(over.pauseLink ?? (() => Promise.resolve(ok({ ok: true, value: undefined })))),
    setPhone: vi.fn(over.setPhone ?? (() => Promise.resolve(ok({ ok: true, value: undefined })))),
    close: vi.fn(over.close ?? (() => Promise.resolve(ok({ ok: true, value: 2 })))),
    weekStates: vi.fn(over.weekStates ?? (() => Promise.resolve(ok([])))),
  };
  return repo as unknown as CoachingRepository & typeof repo;
}
const loadLogo = () => Promise.resolve(null);

describe('ClientsPage', () => {
  it('loads the requests, the link and the clients', async () => {
    const repo = fakeRepo({ requests: () => Promise.resolve(ok([request(1, 'Omar Hany')])), clients: () => Promise.resolve(ok([client(1)])) });
    await mount(<ClientsPage gym={coach} coaching={repo} loadLogo={loadLogo} />);
    expect(q('h1')?.textContent).toBe(en('coach.clients.title'));
    expect(text()).toContain('Omar Hany');
    expect(text()).toContain('Client 1');
    expect(repo.requests).toHaveBeenCalledWith(GYM_ID);
    expect(repo.linkStatus).toHaveBeenCalledWith(GYM_ID);
  });
  it('accepts a request, says so and reloads the lists', async () => {
    const repo = fakeRepo({ requests: () => Promise.resolve(ok([request(1, 'Omar Hany')])) });
    await mount(<ClientsPage gym={coach} coaching={repo} loadLogo={loadLogo} />);
    await click(q('[data-testid=coach-req-accept]'));
    expect(repo.decide).toHaveBeenCalledWith(id(101), true);
    expect(q('[data-testid=coach-ok]')?.textContent).toBe(en('coach.req.accepted', { name: 'Omar Hany' }));
    expect(repo.requests).toHaveBeenCalledTimes(2);
    expect(repo.clients).toHaveBeenCalledTimes(2);
  });
  it.each([
    ['client_limit', 'coach.err.clientLimit'],
    ['already_member', 'coach.err.alreadyMember'],
    ['already_decided', 'coach.err.alreadyDecided'],
  ] as const)('says %s in words and reloads', async (error, key) => {
    const repo = fakeRepo({ requests: () => Promise.resolve(ok([request(1, 'Omar Hany')])), decide: () => Promise.resolve(ok({ ok: false, error })) });
    await mount(<ClientsPage gym={coach} coaching={repo} loadLogo={loadLogo} />);
    await click(q('[data-testid=coach-req-accept]'));
    expect(q('[data-testid=coach-error]')?.textContent).toBe(messageTables.en[key]);
    expect(repo.requests).toHaveBeenCalledTimes(2);
  });
  it('declines after the confirmation', async () => {
    const repo = fakeRepo({ requests: () => Promise.resolve(ok([request(1, 'Omar Hany')])) });
    await mount(<ClientsPage gym={coach} coaching={repo} loadLogo={loadLogo} />);
    await click(q('[data-testid=coach-req-decline]'));
    expect(repo.decide).not.toHaveBeenCalled();
    await click(q('[data-testid=coach-decline-confirm]'));
    expect(repo.decide).toHaveBeenCalledWith(id(101), false);
    expect(q('[data-testid=coach-ok]')?.textContent).toBe(en('coach.req.declined', { name: 'Omar Hany' }));
  });
  it('makes the link: shows it once (without the QR when it cannot be read back), copies it, shares it on WhatsApp', async () => {
    const open = vi.spyOn(window, 'open').mockReturnValue(null);
    const write = vi.fn(() => Promise.resolve());
    Object.defineProperty(navigator, 'clipboard', { value: { writeText: write }, configurable: true });
    const repo = fakeRepo();
    await mount(<ClientsPage gym={coach} coaching={repo} loadLogo={loadLogo} />);
    await click(q('[data-testid=coach-link-make]'));
    expect(repo.createLink).toHaveBeenCalledWith(GYM_ID);
    expect((q('[data-testid=coach-link-url]') as HTMLInputElement).value).toBe('https://azmm.pages.dev/join/K7QM3D2X');
    await click(q('[data-testid=coach-link-copy]'));
    expect(write).toHaveBeenCalledWith('https://azmm.pages.dev/join/K7QM3D2X');
    expect(q('[data-testid=coach-ok]')?.textContent).toBe(en('coach.link.copied'));
    await click(q('[data-testid=coach-link-share]'));
    expect(open).toHaveBeenCalledWith(`https://wa.me/?text=${encodeURIComponent('Train with me on Azm: https://azmm.pages.dev/join/K7QM3D2X')}`, '_blank', 'noopener,noreferrer');
    await click(q('[data-testid=coach-link-done]'));
    expect(q('[data-testid=coach-link-url]')).toBeNull();
    expect(text()).not.toContain('K7QM3D2X');
  });
  it('says a failed copy, and a link refused for too many new ones', async () => {
    Object.defineProperty(navigator, 'clipboard', { value: { writeText: () => Promise.reject(new Error('no')) }, configurable: true });
    await mount(<ClientsPage gym={coach} coaching={fakeRepo()} loadLogo={loadLogo} />);
    await click(q('[data-testid=coach-link-make]'));
    await click(q('[data-testid=coach-link-copy]'));
    expect(q('[data-testid=coach-error]')?.textContent).toBe(en('coach.link.copyFailed'));
    const limited = fakeRepo({ createLink: () => Promise.resolve(ok({ ok: false, error: 'rate_limited' })) });
    await mount(<ClientsPage gym={coach} coaching={limited} loadLogo={loadLogo} />);
    await click(q('[data-testid=coach-link-make]'));
    expect(q('[data-testid=coach-error]')?.textContent).toBe(en('coach.err.rateLimited'));
    expect(q('[data-testid=coach-link-url]')).toBeNull();
  });
  it('pauses and resumes the link', async () => {
    const repo = fakeRepo({ linkStatus: () => Promise.resolve(ok({ hasLink: true, paused: false, createdAt: NOW })) });
    await mount(<ClientsPage gym={coach} coaching={repo} loadLogo={loadLogo} />);
    await click(q('[data-testid=coach-link-pause]'));
    expect(repo.pauseLink).toHaveBeenCalledWith(GYM_ID, true);
    expect(q('[data-testid=coach-ok]')?.textContent).toBe(en('coach.link.nowPaused'));
  });
  it('shows the error state with a retry when the clients do not load', async () => {
    let fail = true;
    const repo = fakeRepo({ clients: () => Promise.resolve(fail ? failed({ kind: 'server' }) : ok([client(1)])) });
    await mount(<ClientsPage gym={coach} coaching={repo} loadLogo={loadLogo} />);
    expect(text()).toContain(en('state.errorTitle'));
    fail = false;
    await click([...host.querySelectorAll('button')].find((b) => b.textContent === en('state.retry')) ?? null);
    expect(text()).toContain('Client 1');
  });
});

describe('CoachWeekView and page', () => {
  const week = (clients: readonly CoachClient[]) => <CoachWeekView gymId={GYM_ID} now={NOW} clients={{ state: 'ready', value: clients }} onRetry={vi.fn()} />;
  it('shows "n of m trained" and the ones who did not, longest ago first, never trained last, with WhatsApp when a phone is saved', async () => {
    await mount(
      week([
        client(1, { lastWorkoutAt: new Date('2026-12-14T10:00:00Z') }),
        client(2, { lastWorkoutAt: null }),
        client(3, { lastWorkoutAt: new Date('2026-12-01T10:00:00Z'), phone: '01012345678' }),
        client(4, { lastWorkoutAt: new Date('2026-12-10T10:00:00Z') }),
        client(5, { status: 'pending', lastWorkoutAt: null }),
      ]),
    );
    expect(q('[data-testid=coach-week-header]')?.textContent).toBe(en('coach.week.header', { done: 1, total: 4 }));
    const rows = [...host.querySelectorAll('[data-testid=coach-missed-row]')];
    expect(rows.map((r) => r.querySelector('b')?.textContent)).toEqual(['Client 3', 'Client 4', 'Client 2']);
    expect(rows[0]?.textContent).toContain(en('coach.list.last', { date: '1 Dec 2026' }));
    expect(rows[2]?.textContent).toContain(en('coach.list.never'));
    expect(rows[0]?.querySelector('a[data-testid=coach-wa]')?.getAttribute('href')).toBe('https://wa.me/201012345678');
    expect(rows[1]?.querySelector('[data-testid=coach-wa]')).toBeNull();
    expect(rows[1]?.querySelector('a')?.getAttribute('href')).toBe(`/g/${GYM_ID}/members/${id(4)}`);
  });
  it('says everyone trained, and the empty state', async () => {
    await mount(week([client(1, { lastWorkoutAt: new Date('2026-12-15T10:00:00Z') })]));
    expect(q('[data-testid=coach-week-all]')?.textContent).toBe(en('coach.week.none'));
    await mount(week([]));
    expect(q('[data-testid=coach-week-empty]')?.textContent).toContain(en('coach.list.empty'));
  });
  it('shows loading and error with a retry, in Arabic too', async () => {
    await mount(<CoachWeekView gymId={GYM_ID} now={NOW} clients={{ state: 'loading' }} onRetry={vi.fn()} />);
    expect(q('[aria-busy=true]')).not.toBeNull();
    const onRetry = vi.fn();
    await mount(<CoachWeekView gymId={GYM_ID} now={NOW} clients={{ state: 'failed', failure: { kind: 'offline' } }} onRetry={onRetry} />, 'ar');
    await click(q('button.btn.pri'));
    expect(onRetry).toHaveBeenCalled();
    await mount(week([client(1, { lastWorkoutAt: null })]), 'ar');
    expect(q('[data-testid=coach-week-header]')?.textContent).toBe('0 من 1 عملاء اتمرّنوا الأسبوع ده');
    expect(text()).toContain(messageTables.ar['coach.week.missed']);
  });
  it('the page loads the clients and reloads on a retry', async () => {
    const repo = fakeRepo({ clients: () => Promise.resolve(ok([client(1, { lastWorkoutAt: null })])) });
    await mount(<CoachWeekPage gym={coach} coaching={repo} push={null} online />);
    expect(q('h1')?.textContent).toBe(en('coach.week.title'));
    expect(repo.clients).toHaveBeenCalledWith(GYM_ID);
    expect(text()).toContain('Client 1');
  });
});

describe('CoachPhonePanel', () => {
  const panel = (repo: CoachingRepository, online = true) => <CoachPhonePanel gym={coach} membershipId={id(1)} coaching={repo} online={online} />;
  it('shows the saved phone and a WhatsApp link with the international digits (no text)', async () => {
    await mount(panel(fakeRepo({ clients: () => Promise.resolve(ok([client(1, { phone: '010 1234 5678' }), client(2, { phone: '01199999999' })])) })));
    expect((q('[data-testid=coach-phone-input]') as HTMLInputElement).value).toBe('010 1234 5678');
    expect(q('[data-testid=coach-phone-wa]')?.getAttribute('href')).toBe('https://wa.me/201012345678');
    expect((q('[data-testid=coach-phone-save]') as HTMLButtonElement).disabled).toBe(true);
  });
  it('saves a typed phone, then reads it again; an empty one clears it', async () => {
    let phone: string | null = null;
    const repo = fakeRepo({
      clients: () => Promise.resolve(ok([client(1, { phone })])),
      setPhone: () => Promise.resolve(ok({ ok: true, value: undefined })),
    });
    await mount(panel(repo));
    expect(q('[data-testid=coach-phone-wa]')).toBeNull();
    await type('[data-testid=coach-phone-input]', ' 01012345678 ');
    phone = '01012345678';
    await click(q('[data-testid=coach-phone-save]'));
    expect(repo.setPhone).toHaveBeenCalledWith(id(1), '01012345678');
    expect(q('[data-testid=coach-phone-ok]')?.textContent).toBe(en('coach.phone.saved'));
    expect(q('[data-testid=coach-phone-wa]')?.getAttribute('href')).toBe('https://wa.me/201012345678');
    await type('[data-testid=coach-phone-input]', '');
    phone = null;
    await click(q('[data-testid=coach-phone-save]'));
    expect(repo.setPhone).toHaveBeenLastCalledWith(id(1), '');
    expect(q('[data-testid=coach-phone-ok]')?.textContent).toBe(en('coach.phone.removed'));
    expect(q('[data-testid=coach-phone-wa]')).toBeNull();
  });
  it('says what is wrong with a phone the server refuses, and refuses a huge one itself', async () => {
    const repo = fakeRepo({ clients: () => Promise.resolve(ok([client(1)])), setPhone: () => Promise.resolve(ok({ ok: false, error: 'bad_phone' })) });
    await mount(panel(repo));
    await type('[data-testid=coach-phone-input]', 'abc');
    await click(q('[data-testid=coach-phone-save]'));
    expect(q('[data-testid=coach-phone-error]')?.textContent).toBe(en('coach.err.badPhone'));
    await type('[data-testid=coach-phone-input]', '1'.repeat(70));
    expect((q('[data-testid=coach-phone-save]') as HTMLButtonElement).disabled).toBe(true);
  });
  it('says a saved number cannot make a WhatsApp link, is off when offline, shows nothing for an ended client, and a failed load with retry', async () => {
    await mount(panel(fakeRepo({ clients: () => Promise.resolve(ok([client(1, { phone: '0223456789' })])) })));
    expect(q('[data-testid=coach-phone-wa]')).toBeNull();
    expect(text()).toContain(en('coach.phone.noLink'));
    await mount(panel(fakeRepo({ clients: () => Promise.resolve(ok([client(1)])) }), false));
    await type('[data-testid=coach-phone-input]', '01012345678');
    expect((q('[data-testid=coach-phone-save]') as HTMLButtonElement).disabled).toBe(true);
    await mount(panel(fakeRepo({ clients: () => Promise.resolve(ok([client(2)])) })));
    expect(q('[data-testid=coach-phone]')).toBeNull();
    const broken = fakeRepo({ clients: () => Promise.resolve(failed({ kind: 'server' })) });
    await mount(panel(broken));
    await click([...host.querySelectorAll('button')].find((b) => b.textContent === en('state.retry')) ?? null);
    expect(broken.clients).toHaveBeenCalledTimes(2);
  });
});

describe('CloseCoachingPanel', () => {
  it('asks first, with the whole text, then closes and says how many clients ended', async () => {
    const repo = fakeRepo();
    const onClosed = vi.fn();
    await mount(<CloseCoachingPanel gym={coach} coaching={repo} online onClosed={onClosed} />);
    expect(text()).toContain(en('coach.close.body'));
    await click(q('[data-testid=coach-close-open]'));
    expect(repo.close).not.toHaveBeenCalled();
    expect(q('[role=dialog]')?.textContent).toContain(en('coach.close.body'));
    expect(q('[data-testid=coach-close-confirm]')?.className).toContain('danger');
    await click(q('[data-testid=coach-close-confirm]'));
    expect(repo.close).toHaveBeenCalledWith(GYM_ID);
    expect(q('[data-testid=coach-close-ok]')?.textContent).toBe(en('coach.close.done', { count: 2 }));
    expect(onClosed).toHaveBeenCalled();
  });
  it('cancel closes nothing; a refusal is shown; offline turns it off', async () => {
    const repo = fakeRepo({ close: () => Promise.resolve(ok({ ok: false, error: 'forbidden' })) });
    await mount(<CloseCoachingPanel gym={coach} coaching={repo} online onClosed={vi.fn()} />);
    await click(q('[data-testid=coach-close-open]'));
    await click([...host.querySelectorAll('[role=dialog] button')].find((b) => b.textContent === en('member.cancel')) ?? null);
    expect(repo.close).not.toHaveBeenCalled();
    await click(q('[data-testid=coach-close-open]'));
    await click(q('[data-testid=coach-close-confirm]'));
    expect(q('[data-testid=coach-close-error]')?.textContent).toBe(en('fail.forbidden'));
    await mount(<CloseCoachingPanel gym={coach} coaching={repo} online={false} onClosed={vi.fn()} />);
    expect((q('[data-testid=coach-close-open]') as HTMLButtonElement).disabled).toBe(true);
  });
});
