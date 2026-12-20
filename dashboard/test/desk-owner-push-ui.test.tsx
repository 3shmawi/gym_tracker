import type { ComponentChildren } from 'preact';
import { render } from 'preact';
import { act } from 'preact/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Lang } from '../src/core/prefs';
import { failed, ok } from '../src/core/result';
import type { AlertsPage as AlertsData, DeskOwnerRepository, PushSubscriptionData } from '../src/desk-owner/api';
import { AlertsPage } from '../src/desk-owner/AlertsPage';
import { PushPanel } from '../src/desk-owner/PushPanel';
import type { CoachingRepository } from '../src/coaching/coaching';
import { CoachWeekPage } from '../src/pages/CoachWeekPage';
import { PushService, type PushEnv, type PushRepo } from '../src/desk-owner/push';
import type { ManagedGym } from '../src/gyms/gyms';
import { ALL_PERMISSIONS } from '../src/gyms/permissions';
import { I18nContext, makeI18n, messageTables } from '../src/i18n';

const GYM_ID = 'b0000000-0000-4000-8000-000000000001';
const KEY = 'B' + 'A'.repeat(86);
const SUB: PushSubscriptionData = { endpoint: 'https://fcm.googleapis.com/fcm/send/secret-endpoint-token', p256dh: 'A'.repeat(87), auth: 'B'.repeat(22) };
const owner: ManagedGym = { id: GYM_ID, name: 'Power Gym', role: 'owner', permissions: ALL_PERMISSIONS, allTrainees: true, logoPath: null, historyAfterEnd: 'readable', brandColor: null, kind: 'gym', memberCount: 5 };

interface EnvState { isIos: boolean; standalone: boolean; supported: boolean; permission: NotificationPermission; asks: NotificationPermission; sub: PushSubscriptionData | null }
function service(over: Partial<EnvState> = {}, repoOver: Partial<PushRepo> = {}, key: string | null = KEY) {
  const state: EnvState = { isIos: false, standalone: false, supported: true, permission: 'default', asks: 'granted', sub: null, ...over };
  const calls = { ask: 0 };
  const env: PushEnv = {
    get isIos() { return state.isIos; },
    get standalone() { return state.standalone; },
    get supported() { return state.supported; },
    permission: () => state.permission,
    requestPermission: () => { calls.ask++; state.permission = state.asks; return Promise.resolve(state.asks); },
    registerWorker: () => Promise.resolve(),
    currentSubscription: () => Promise.resolve(state.sub),
    subscribe: () => { state.sub = SUB; return Promise.resolve(SUB); },
    unsubscribe: () => { state.sub = null; return Promise.resolve(); },
  };
  const repo = { pushSubscribe: vi.fn(() => Promise.resolve(ok(undefined))), pushUnsubscribe: vi.fn(() => Promise.resolve(ok(undefined))), pushWeekly: vi.fn(() => Promise.resolve(ok<boolean | null>(true))), pushSetWeekly: vi.fn(() => Promise.resolve(ok(undefined))), ...repoOver };
  return { service: new PushService(repo, env, key), repo, state, calls };
}

let host: HTMLElement;
beforeEach(() => {
  host = document.createElement('div');
  document.body.appendChild(host);
});
afterEach(async () => {
  await act(() => { render(null, host); });
  host.remove();
});
const flush = () => act(async () => { await Promise.resolve(); });
async function settle() { for (let i = 0; i < 8; i++) await flush(); }
async function mount(node: ComponentChildren, lang: Lang = 'en') {
  await act(() => { render(<I18nContext.Provider value={makeI18n(lang)}>{node}</I18nContext.Provider>, host); });
  await settle();
}
const q = (s: string) => host.querySelector<HTMLElement>(s);
function m(s: string): HTMLElement {
  const el = q(s);
  if (!el) throw new Error(`missing ${s}`);
  return el;
}
async function click(el: Element) {
  await act(() => { (el as HTMLElement).click(); });
  await settle();
}
const panel = (s: PushService, online = true) => <PushPanel service={s} gymId={GYM_ID} online={online} />;
const en = (key: keyof typeof messageTables.en) => messageTables.en[key];
const ar = (key: keyof typeof messageTables.ar) => messageTables.ar[key];

describe('the "Alerts on this phone" panel', () => {
  it('is off: a button, and the permission is not asked until it is pressed', async () => {
    const s = service();
    await mount(panel(s.service));
    expect(m('h2').textContent).toBe(en('owp.title'));
    expect(m('[data-testid=push-enable]').textContent).toBe(en('owp.enable'));
    expect(s.calls.ask).toBe(0);
    expect(q('[data-testid=push-on]')).toBeNull();
  });

  it('turn on: asks, subscribes, saves with the UI language, and shows "On for this phone"', async () => {
    const s = service();
    await mount(panel(s.service), 'ar');
    await click(m('[data-testid=push-enable]'));
    expect(s.calls.ask).toBe(1);
    expect(s.repo.pushSubscribe).toHaveBeenCalledWith(GYM_ID, SUB, 'ar');
    expect(m('[data-testid=push-on]').textContent).toBe(ar('owp.on'));
    expect(m('[data-testid=push-disable]').textContent).toBe(ar('owp.disable'));
  });

  it('turn off: removes the subscription and goes back to the button', async () => {
    const s = service({ permission: 'granted', sub: SUB });
    await mount(panel(s.service));
    expect(m('[data-testid=push-on]').textContent).toBe(en('owp.on'));
    await click(m('[data-testid=push-disable]'));
    expect(s.repo.pushUnsubscribe).toHaveBeenCalledWith(SUB.endpoint);
    expect(q('[data-testid=push-enable]')).not.toBeNull();
  });

  it('on: shows the weekly summary switch as the server has it, and changes it', async () => {
    const s = service({ permission: 'granted', sub: SUB }, { pushWeekly: vi.fn(() => Promise.resolve(ok<boolean | null>(true))) });
    await mount(panel(s.service));
    const box = m('[data-testid=push-weekly]') as HTMLInputElement;
    expect(box.checked).toBe(true);
    expect(box.getAttribute('role')).toBe('switch');
    expect(host.textContent).toContain(en('owp.weekly'));
    expect(host.textContent).toContain(en('owp.weeklyHint'));
    await click(box);
    expect(s.repo.pushSetWeekly).toHaveBeenCalledWith(SUB.endpoint, false);
    expect((m('[data-testid=push-weekly]') as HTMLInputElement).checked).toBe(false);
    expect(q('[data-testid=push-weekly-error]')).toBeNull();
  });

  it('shows the switch off when the server says so, in Arabic too', async () => {
    const s = service({ permission: 'granted', sub: SUB }, { pushWeekly: vi.fn(() => Promise.resolve(ok<boolean | null>(false))) });
    await mount(panel(s.service), 'ar');
    expect((m('[data-testid=push-weekly]') as HTMLInputElement).checked).toBe(false);
    expect(host.textContent).toContain(ar('owp.weekly'));
  });

  it('a failed change keeps the switch as it was and says so', async () => {
    const s = service({ permission: 'granted', sub: SUB }, { pushSetWeekly: vi.fn(() => Promise.resolve(failed({ kind: 'offline' }))) });
    await mount(panel(s.service));
    await click(m('[data-testid=push-weekly]'));
    expect((m('[data-testid=push-weekly]') as HTMLInputElement).checked).toBe(true);
    expect(m('[data-testid=push-weekly-error]').textContent).toBe(en('owp.weeklyErr'));
  });

  it('no switch when alerts are off, or when the switch cannot be read; it is disabled offline', async () => {
    await mount(panel(service().service));
    expect(q('[data-testid=push-weekly]')).toBeNull();
    await mount(panel(service({ permission: 'granted', sub: SUB }, { pushWeekly: vi.fn(() => Promise.resolve(failed({ kind: 'server' }))) }).service));
    expect(q('[data-testid=push-weekly]')).toBeNull();
    await mount(panel(service({ permission: 'granted', sub: SUB }).service, false));
    expect((m('[data-testid=push-weekly]') as HTMLInputElement).disabled).toBe(true);
  });

  it('shows the working state while the browser asks, with the button disabled', async () => {
    let answer: (p: NotificationPermission) => void = () => undefined;
    const s = service();
    const env = (s.service as unknown as { env: PushEnv }).env;
    env.requestPermission = () => new Promise((resolve) => { answer = resolve; });
    await mount(panel(s.service));
    await act(() => { m('[data-testid=push-enable]').click(); });
    await settle();
    expect(m('[data-testid=push-working]').textContent).toBe(en('owp.working'));
    expect((m('[data-testid=push-enable]') as HTMLButtonElement).disabled).toBe(true);
    await act(() => { answer('granted'); });
    await settle();
    expect(q('[data-testid=push-on]')).not.toBeNull();
  });

  it('iOS outside the Home Screen: the steps, no button', async () => {
    const s = service({ isIos: true, supported: false });
    await mount(panel(s.service));
    expect(m('[data-testid=push-ios]').textContent).toContain(en('owp.iosTitle'));
    expect(host.querySelectorAll('[data-testid=push-ios] li')).toHaveLength(3);
    expect(q('[data-testid=push-enable]')).toBeNull();
  });

  it('a browser without push says so', async () => {
    await mount(panel(service({ supported: false }).service));
    expect(m('[data-testid=push-unsupported]').textContent).toBe(en('owp.unsupported'));
    expect(q('[data-testid=push-enable]')).toBeNull();
  });

  it('blocked notifications: how to allow them, no button', async () => {
    await mount(panel(service({ permission: 'denied' }).service));
    expect(m('[data-testid=push-denied]').textContent).toContain(en('owp.deniedBody'));
    expect(q('[data-testid=push-enable]')).toBeNull();
  });

  it('the prompt answered "no" turns into the blocked help', async () => {
    const s = service({ asks: 'denied' });
    await mount(panel(s.service));
    await click(m('[data-testid=push-enable]'));
    expect(q('[data-testid=push-denied]')).not.toBeNull();
    expect(s.repo.pushSubscribe).not.toHaveBeenCalled();
  });

  it('a dismissed prompt keeps the button and says to try again', async () => {
    await mount(panel(service({ asks: 'default' }).service));
    await click(m('[data-testid=push-enable]'));
    expect(m('[data-testid=push-dismissed]').textContent).toBe(en('owp.dismissed'));
    expect(q('[data-testid=push-enable]')).not.toBeNull();
  });

  it('an error can be retried', async () => {
    const pushSubscribe = vi.fn().mockResolvedValueOnce(failed({ kind: 'offline' })).mockResolvedValue(ok(undefined));
    const s = service({}, { pushSubscribe });
    await mount(panel(s.service));
    await click(m('[data-testid=push-enable]'));
    expect(m('[data-testid=push-error]').textContent).toContain(en('owp.errTitle'));
    expect(q('[data-testid=push-enable]')).not.toBeNull();
    await click(m('[data-testid=push-retry]'));
    expect(q('[data-testid=push-error]')).toBeNull();
    expect(q('[data-testid=push-on]')).not.toBeNull();
  });

  it('a failed turn-off keeps showing "On" with a retry', async () => {
    const pushUnsubscribe = vi.fn().mockResolvedValueOnce(failed({ kind: 'offline' })).mockResolvedValue(ok(undefined));
    const s = service({ permission: 'granted', sub: SUB }, { pushUnsubscribe });
    await mount(panel(s.service));
    await click(m('[data-testid=push-disable]'));
    expect(q('[data-testid=push-error]')).not.toBeNull();
    expect(q('[data-testid=push-on]')).not.toBeNull();
    await click(m('[data-testid=push-retry]'));
    expect(q('[data-testid=push-enable]')).not.toBeNull();
  });

  it('offline: the buttons are disabled and it says why', async () => {
    await mount(panel(service().service, false));
    expect((m('[data-testid=push-enable]') as HTMLButtonElement).disabled).toBe(true);
    expect(m('[data-testid=push-panel]').textContent).toContain(en('owp.offline'));
  });

  it('shows nothing without a VAPID key', async () => {
    await mount(panel(service({}, {}, null).service));
    expect(q('[data-testid=push-panel]')).toBeNull();
  });

  it('never prints the push address or the keys', async () => {
    const s = service();
    await mount(panel(s.service));
    await click(m('[data-testid=push-enable]'));
    expect(host.textContent).not.toContain('secret-endpoint');
    expect(host.textContent).not.toContain(SUB.p256dh);
  });

  it('weeklySwitch={false} shows no switch and never reads it; `lead` replaces the text', async () => {
    const s = service({ permission: 'granted', sub: SUB });
    await mount(<PushPanel service={s.service} gymId={GYM_ID} online weeklySwitch={false} lead="Custom lead." />);
    expect(q('[data-testid=push-on]')).not.toBeNull();
    expect(q('[data-testid=push-weekly]')).toBeNull();
    expect(s.repo.pushWeekly).not.toHaveBeenCalled();
    expect(host.textContent).toContain('Custom lead.');
    expect(host.textContent).not.toContain(en('owp.lead'));
  });

  it('has English and Arabic text for every state', () => {
    for (const key of Object.keys(messageTables.en).filter((k) => k.startsWith('owp.'))) {
      expect(messageTables.ar[key as keyof typeof messageTables.ar], key).toBeTruthy();
    }
  });
});

describe('on the Alerts page', () => {
  const emptyPage: AlertsData = { alerts: [], next: null, unseen: 0, held: 0 };
  const desk = {
    alerts: vi.fn(() => Promise.resolve(ok(emptyPage))),
    heldTxs: vi.fn(() => Promise.resolve(ok([]))),
    markSeen: vi.fn(() => Promise.resolve(ok(0))),
  } as unknown as DeskOwnerRepository;

  it('shows the panel when Web Push is configured, and hides it when it is not', async () => {
    await mount(<AlertsPage gym={owner} desk={desk} online push={service().service} />);
    expect(q('[data-testid=push-panel]')).not.toBeNull();
    await mount(<AlertsPage gym={owner} desk={desk} online push={null} />);
    expect(q('[data-testid=push-panel]')).toBeNull();
    await mount(<AlertsPage gym={owner} desk={desk} online />);
    expect(q('[data-testid=push-panel]')).toBeNull();
  });
});

describe('on the coach\'s This week page', () => {
  const coachGym: ManagedGym = { ...owner, name: 'Coach Space', kind: 'coach' };
  const coaching = { clients: vi.fn(() => Promise.resolve(ok([]))), weekStates: vi.fn(() => Promise.resolve(ok([]))) } as unknown as CoachingRepository;

  it('shows "Alerts on this phone" without the weekly switch when there is a push service', async () => {
    const s = service({ permission: 'granted', sub: SUB });
    await mount(<CoachWeekPage gym={coachGym} coaching={coaching} push={s.service} online />);
    expect(q('[data-testid=push-panel]')).not.toBeNull();
    expect(host.textContent).toContain(en('owp.coachLead'));
    expect(q('[data-testid=push-weekly]')).toBeNull();
    expect(s.repo.pushWeekly).not.toHaveBeenCalled();
  });
  it('shows the coach\'s text in Arabic, and no panel without a push service', async () => {
    const s = service();
    await mount(<CoachWeekPage gym={coachGym} coaching={coaching} push={s.service} online />, 'ar');
    expect(host.textContent).toContain(ar('owp.coachLead'));
    await mount(<CoachWeekPage gym={coachGym} coaching={coaching} push={null} online />);
    expect(q('[data-testid=push-panel]')).toBeNull();
  });
});
