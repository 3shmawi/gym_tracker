import AxeBuilder from '@axe-core/playwright';
import type { Page } from '@playwright/test';
import { GYM_A, expect, seedAlerts, test } from './fixtures/supabase';
import { msg, tools, type Lang, type Theme } from './fixtures/helpers';
import { open } from './fixtures/members';

// Owner alerts on the phone (W7, Web Push). The browser's push APIs are faked in the page
// (the real ones need a push service): permission, subscribe and unsubscribe. The RPCs
// push_subscribe / push_unsubscribe are faked in e2e/fixtures/supabase.ts.

const ALERTS = `/g/${GYM_A.id}/alerts`;
const TAGS = ['wcag2a', 'wcag2aa', 'wcag21a', 'wcag21aa'];
const ENDPOINT = 'https://fcm.googleapis.com/fcm/send/e2e-endpoint-token';
const reportsCaptain = { ...GYM_A, role: 'captain' as const, permissions: ['desk_reports'] };

interface FakeBrowser {
  /** Notification.permission at the start. */
  permission?: 'default' | 'granted' | 'denied';
  /** What the permission prompt answers. */
  asks?: 'granted' | 'denied' | 'default';
  /** Already subscribed (and registered). */
  subscribed?: boolean;
  /** An iPhone; `standalone` says whether it runs from the Home Screen. */
  ios?: boolean;
  standalone?: boolean;
  /** No Push API at all. */
  noPush?: boolean;
  /** The first subscribe() call throws. */
  subscribeFailsOnce?: boolean;
}

async function fakeBrowser(page: Page, config: FakeBrowser = {}) {
  await page.addInitScript((cfg: FakeBrowser) => {
    const state = { permission: cfg.permission ?? 'default', asks: 0, subscribes: 0, keyBytes: 0, registered: cfg.subscribed === true, sub: null as unknown, order: [] as string[] };
    const bytes = (n: number) => new Uint8Array(n).fill(7).buffer;
    const makeSub = () => ({
      endpoint: 'https://fcm.googleapis.com/fcm/send/e2e-endpoint-token',
      getKey: (name: string) => (name === 'p256dh' ? bytes(65) : bytes(16)),
      unsubscribe: () => {
        state.sub = null;
        state.order.push('browser-unsubscribe');
        return Promise.resolve(true);
      },
    });
    if (cfg.subscribed) state.sub = makeSub();
    let failOnce = cfg.subscribeFailsOnce === true;
    const registration = {
      pushManager: {
        getSubscription: () => Promise.resolve(state.sub),
        subscribe: (options: { applicationServerKey: ArrayBuffer | Uint8Array }) => {
          state.subscribes++;
          state.keyBytes = new Uint8Array(options.applicationServerKey as ArrayBuffer).length;
          if (failOnce) {
            failOnce = false;
            return Promise.reject(new Error('push service unavailable'));
          }
          state.sub = makeSub();
          return Promise.resolve(state.sub);
        },
      },
    };
    Object.defineProperty(navigator, 'serviceWorker', {
      configurable: true,
      value: {
        register: () => {
          state.registered = true;
          return Promise.resolve(registration);
        },
        ready: Promise.resolve(registration),
        getRegistration: () => Promise.resolve(state.registered ? registration : undefined),
      },
    });
    const FakeNotification = {
      get permission() {
        return state.permission;
      },
      requestPermission: () => {
        state.asks++;
        state.permission = cfg.asks ?? 'granted';
        return Promise.resolve(state.permission);
      },
    };
    Object.defineProperty(window, 'Notification', { configurable: true, value: FakeNotification });
    if (cfg.noPush || (cfg.ios && !cfg.standalone)) Reflect.deleteProperty(window, 'PushManager');
    else Object.defineProperty(window, 'PushManager', { configurable: true, value: function PushManager() { /* feature test only */ } });
    if (cfg.ios) Object.defineProperty(navigator, 'userAgent', { configurable: true, get: () => 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148' });
    const realMatch = window.matchMedia.bind(window);
    window.matchMedia = (query: string) => (query.includes('display-mode: standalone') ? Object.create(realMatch('(min-width: 0px)'), { matches: { value: cfg.standalone === true }, media: { value: query } }) as MediaQueryList : realMatch(query));
    (window as unknown as { __push: typeof state }).__push = state;
  }, config);
}

const probe = (page: Page) => page.evaluate(() => {
  const s = (window as unknown as { __push: { asks: number; subscribes: number; keyBytes: number; permission: string } }).__push;
  return { asks: s.asks, subscribes: s.subscribes, keyBytes: s.keyBytes, permission: s.permission };
});

const noSideScroll = (page: Page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth);
const panel = (page: Page) => page.getByTestId('push-panel');

test.describe('owner: alerts on this phone (Web Push)', () => {
  test('turn on, then off: permission only on the press, the server gets the subscription and the language', async ({ page }) => {
    await fakeBrowser(page);
    const mock = await open(page, { path: ALERTS, alerts: seedAlerts() });
    await expect(panel(page).getByRole('heading', { name: msg('en', 'owp.title') })).toBeVisible();
    await expect(page.getByTestId('push-enable')).toHaveText(msg('en', 'owp.enable'));
    expect(await probe(page)).toMatchObject({ asks: 0, subscribes: 0 });

    await page.getByTestId('push-enable').click();
    await expect(page.getByTestId('push-on')).toHaveText(msg('en', 'owp.on'));
    expect(await probe(page)).toMatchObject({ asks: 1, subscribes: 1, keyBytes: 65, permission: 'granted' });
    const saved = mock.rpcs.filter((r) => r.name === 'push_subscribe');
    expect(saved).toHaveLength(1);
    expect(saved[0]?.body).toMatchObject({ p_gym_id: GYM_A.id, p_endpoint: ENDPOINT, p_lang: 'en' });
    expect(String(saved[0]?.body.p_p256dh)).toHaveLength(87);
    expect(String(saved[0]?.body.p_auth)).toHaveLength(22);

    // The push address is personal data: never on the page.
    expect(await page.content()).not.toContain('e2e-endpoint-token');

    await page.getByTestId('push-disable').click();
    await expect(page.getByTestId('push-enable')).toBeVisible();
    expect(mock.rpcs.filter((r) => r.name === 'push_unsubscribe')).toEqual([{ name: 'push_unsubscribe', body: { p_endpoint: ENDPOINT } }]);
    expect(mock.pushSubs).toEqual([]);
  });

  test('the weekly summary switch: reads this phone\'s row, changes it with push_set_weekly, keeps the endpoint off the page', async ({ page }) => {
    await fakeBrowser(page, { permission: 'granted', subscribed: true });
    const mock = await open(page, { path: ALERTS, push: { weekly: true } });
    const box = page.getByTestId('push-weekly');
    await expect(box).toBeChecked();
    await expect(page.getByText(msg('en', 'owp.weeklyHint'))).toBeVisible();
    await box.click();
    await expect(box).not.toBeChecked();
    expect(mock.rpcs.filter((r) => r.name === 'push_set_weekly')).toEqual([{ name: 'push_set_weekly', body: { p_endpoint: ENDPOINT, p_on: false } }]);
    await box.click();
    await expect(box).toBeChecked();
    expect(mock.rpcs.filter((r) => r.name === 'push_set_weekly').at(-1)?.body).toEqual({ p_endpoint: ENDPOINT, p_on: true });
    expect(await page.content()).not.toContain('e2e-endpoint-token');
  });

  test('the switch shows off when the server has it off, and a refused change keeps it as it was', async ({ page }) => {
    await fakeBrowser(page, { permission: 'granted', subscribed: true });
    await open(page, { path: ALERTS, push: { weekly: false, setWeeklyFails: true } });
    const box = page.getByTestId('push-weekly');
    await expect(box).not.toBeChecked();
    await box.click();
    await expect(page.getByTestId('push-weekly-error')).toHaveText(msg('en', 'owp.weeklyErr'));
    await expect(box).not.toBeChecked();
  });

  test('turning alerts on shows the weekly switch on; Arabic and a phone: right to left, no sideways scroll', async ({ page }) => {
    await page.setViewportSize({ width: 360, height: 800 });
    await fakeBrowser(page);
    await open(page, { path: ALERTS, lang: 'ar' });
    await expect(page.getByTestId('push-weekly')).toHaveCount(0);
    await page.getByTestId('push-enable').click();
    await expect(page.getByTestId('push-weekly')).toBeChecked();
    await expect(panel(page)).toContainText(msg('ar', 'owp.weekly'));
    expect(await noSideScroll(page)).toBe(true);
  });

  test('the coach\'s This week page offers the alerts, without the weekly summary switch', async ({ page }) => {
    await fakeBrowser(page, { permission: 'granted', subscribed: true });
    await open(page, { path: `/g/${GYM_A.id}/week`, gyms: [{ ...GYM_A, name: 'Coach Space', role: 'owner', kind: 'coach' }], push: { weekly: true } });
    await expect(page.getByTestId('coach-week-page')).toBeVisible();
    await expect(panel(page).getByRole('heading', { name: msg('en', 'owp.title') })).toBeVisible();
    await expect(page.getByTestId('push-on')).toHaveText(msg('en', 'owp.on'));
    await expect(panel(page)).toContainText(msg('en', 'owp.coachLead'));
    await expect(page.getByTestId('push-weekly')).toHaveCount(0);
  });

  test('already on: shows "On for this phone" without asking anything', async ({ page }) => {
    await fakeBrowser(page, { permission: 'granted', subscribed: true });
    await open(page, { path: ALERTS });
    await expect(page.getByTestId('push-on')).toBeVisible();
    expect(await probe(page)).toMatchObject({ asks: 0, subscribes: 0 });
  });

  test('Arabic: right to left, and the server gets the Arabic language', async ({ page }) => {
    await fakeBrowser(page);
    const mock = await open(page, { path: ALERTS, lang: 'ar' });
    await expect(page.locator('html')).toHaveAttribute('dir', 'rtl');
    await expect(panel(page).getByRole('heading', { name: msg('ar', 'owp.title') })).toBeVisible();
    await expect(page.getByTestId('push-enable')).toHaveText(msg('ar', 'owp.enable'));
    await page.getByTestId('push-enable').click();
    await expect(page.getByTestId('push-on')).toHaveText(msg('ar', 'owp.on'));
    expect(mock.rpcs.find((r) => r.name === 'push_subscribe')?.body).toMatchObject({ p_lang: 'ar' });
    expect(await noSideScroll(page)).toBe(true);
  });

  test('iPhone in Safari: add Azm to the Home Screen first, no button', async ({ page }) => {
    await fakeBrowser(page, { ios: true, standalone: false });
    await open(page, { path: ALERTS });
    await expect(page.getByTestId('push-ios')).toContainText(msg('en', 'owp.iosTitle'));
    await expect(page.getByTestId('push-ios').getByRole('listitem')).toHaveCount(3);
    await expect(page.getByTestId('push-enable')).toHaveCount(0);
  });

  test('iPhone from the Home Screen: the button is there', async ({ page }) => {
    await fakeBrowser(page, { ios: true, standalone: true });
    await open(page, { path: ALERTS });
    await expect(page.getByTestId('push-enable')).toBeVisible();
    await expect(page.getByTestId('push-ios')).toHaveCount(0);
  });

  test('a browser without the Push API says so', async ({ page }) => {
    await fakeBrowser(page, { noPush: true });
    await open(page, { path: ALERTS });
    await expect(page.getByTestId('push-unsupported')).toHaveText(msg('en', 'owp.unsupported'));
    await expect(page.getByTestId('push-enable')).toHaveCount(0);
  });

  test('notifications blocked: how to allow them, nothing is asked again', async ({ page }) => {
    await fakeBrowser(page, { permission: 'denied' });
    await open(page, { path: ALERTS });
    await expect(page.getByTestId('push-denied')).toContainText(msg('en', 'owp.deniedBody'));
    await expect(page.getByTestId('push-enable')).toHaveCount(0);
    expect((await probe(page)).asks).toBe(0);
  });

  test('saying "Block" in the prompt shows the blocked help and saves nothing', async ({ page }) => {
    await fakeBrowser(page, { asks: 'denied' });
    const mock = await open(page, { path: ALERTS });
    await page.getByTestId('push-enable').click();
    await expect(page.getByTestId('push-denied')).toBeVisible();
    expect(mock.rpcs.filter((r) => r.name === 'push_subscribe')).toEqual([]);
  });

  test('closing the prompt keeps the button and says to try again', async ({ page }) => {
    await fakeBrowser(page, { asks: 'default' });
    await open(page, { path: ALERTS });
    await page.getByTestId('push-enable').click();
    await expect(page.getByTestId('push-dismissed')).toHaveText(msg('en', 'owp.dismissed'));
    await expect(page.getByTestId('push-enable')).toBeVisible();
  });

  test('a browser error shows an error with a retry that works', async ({ page }) => {
    await fakeBrowser(page, { subscribeFailsOnce: true });
    const mock = await open(page, { path: ALERTS });
    await page.getByTestId('push-enable').click();
    await expect(page.getByTestId('push-error')).toContainText(msg('en', 'owp.errTitle'));
    expect(mock.rpcs.filter((r) => r.name === 'push_subscribe')).toEqual([]);
    await page.getByTestId('push-retry').click();
    await expect(page.getByTestId('push-on')).toBeVisible();
    await expect(page.getByTestId('push-error')).toHaveCount(0);
  });

  test('the server refusing the subscription shows the error and drops the browser subscription', async ({ page }) => {
    await fakeBrowser(page);
    const mock = await open(page, { path: ALERTS, push: { subscribeFails: true } });
    await page.getByTestId('push-enable').click();
    await expect(page.getByTestId('push-error')).toBeVisible();
    await expect(page.getByTestId('push-enable')).toBeVisible();
    expect(await page.evaluate(() => (window as unknown as { __push: { sub: unknown } }).__push.sub)).toBeNull();
    expect(mock.pushSubs).toEqual([]);
  });

  test('a failed turn-off keeps it on and can be retried', async ({ page }) => {
    await fakeBrowser(page, { permission: 'granted', subscribed: true });
    const mock = await open(page, { path: ALERTS, push: { unsubscribeFails: true } });
    await page.getByTestId('push-disable').click();
    await expect(page.getByTestId('push-error')).toBeVisible();
    await expect(page.getByTestId('push-on')).toBeVisible();
    mock.set({ pushUnsubscribeFails: false });
    await page.getByTestId('push-retry').click();
    await expect(page.getByTestId('push-enable')).toBeVisible();
  });

  test('a captain with desk_reports sees the panel', async ({ page }) => {
    await fakeBrowser(page);
    await open(page, { path: ALERTS, gyms: [reportsCaptain] });
    await expect(page.getByTestId('push-enable')).toBeVisible();
  });

  test('a captain without desk_reports never reaches the Alerts page, so never the panel', async ({ page }) => {
    await fakeBrowser(page);
    await open(page, { path: ALERTS, gyms: [{ ...GYM_A, role: 'captain' }] });
    await expect(page.getByRole('heading', { name: msg('en', 'state.notFoundTitle') })).toBeVisible();
    await expect(panel(page)).toHaveCount(0);
  });

  test('signing out turns this phone off on the server first', async ({ page }) => {
    await fakeBrowser(page, { permission: 'granted', subscribed: true });
    const mock = await open(page, { path: ALERTS });
    await expect(page.getByTestId('push-on')).toBeVisible();
    await (await tools(page)).getByRole('button', { name: msg('en', 'app.signOut') }).click();
    await expect(page.getByRole('heading', { level: 1, name: msg('en', 'signIn.title') })).toBeVisible();
    expect(mock.rpcs.filter((r) => r.name === 'push_unsubscribe')).toEqual([{ name: 'push_unsubscribe', body: { p_endpoint: ENDPOINT } }]);
    expect(mock.logoutRequests).toHaveLength(1);
    expect(await page.evaluate(() => (window as unknown as { __push: { order: string[] } }).__push.order)).toEqual(['browser-unsubscribe']);
  });

  test('sign-out still works when the server cannot be reached', async ({ page }) => {
    await fakeBrowser(page, { permission: 'granted', subscribed: true });
    const mock = await open(page, { path: ALERTS, push: { unsubscribeFails: true } });
    await expect(page.getByTestId('push-on')).toBeVisible();
    await (await tools(page)).getByRole('button', { name: msg('en', 'app.signOut') }).click();
    await expect(page.getByRole('heading', { level: 1, name: msg('en', 'signIn.title') })).toBeVisible();
    expect(mock.logoutRequests).toHaveLength(1);
  });

  test('on a phone nothing scrolls sideways', async ({ page }) => {
    await page.setViewportSize({ width: 360, height: 800 });
    await fakeBrowser(page, { ios: true, standalone: false });
    await open(page, { path: ALERTS, alerts: seedAlerts() });
    await expect(page.getByTestId('push-ios')).toBeVisible();
    expect(await noSideScroll(page)).toBe(true);
  });
});

const looks: { lang: Lang; theme: Theme }[] = [
  { lang: 'en', theme: 'light' },
  { lang: 'ar', theme: 'dark' },
];
const states: { name: string; browser: FakeBrowser }[] = [
  { name: 'off', browser: {} },
  { name: 'on', browser: { permission: 'granted', subscribed: true } },
  { name: 'iOS install', browser: { ios: true } },
  { name: 'blocked', browser: { permission: 'denied' } },
  { name: 'unsupported', browser: { noPush: true } },
];
for (const { lang, theme } of looks) {
  for (const state of states) {
    test(`axe: the panel, ${state.name} (${lang} ${theme})`, async ({ page }) => {
      await fakeBrowser(page, state.browser);
      await open(page, { path: ALERTS, lang, theme, alerts: seedAlerts(), push: { weekly: true } });
      await expect(panel(page)).toBeVisible();
      // "on" also shows the weekly summary switch: it is part of what is checked.
      if (state.name === 'on') await expect(page.getByTestId('push-weekly')).toBeVisible();
      const results = await new AxeBuilder({ page }).withTags(TAGS).analyze();
      expect(results.violations.map((v) => `${v.id}: ${v.nodes.map((n) => n.target.join(' ')).join(' | ')}`)).toEqual([]);
    });
  }
}
