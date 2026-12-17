import { afterEach, describe, expect, it, vi } from 'vitest';
import { failed, ok, type Result } from '../src/core/result';
import type { PushSubscriptionData } from '../src/desk-owner/api';
import { browserPushEnv, decodeKey, PushService, RELEASE_MS, type PushEnv, type PushRepo } from '../src/desk-owner/push';

const GYM = 'b0000000-0000-4000-8000-000000000001';
const KEY = 'B' + 'A'.repeat(86);
const SECRET_ENDPOINT = 'https://fcm.googleapis.com/fcm/send/secret-endpoint-token';
const SUB: PushSubscriptionData = { endpoint: SECRET_ENDPOINT, p256dh: 'A'.repeat(87), auth: 'B'.repeat(22) };

interface EnvState {
  isIos: boolean;
  standalone: boolean;
  supported: boolean;
  permission: NotificationPermission;
  asks: NotificationPermission;
  sub: PushSubscriptionData | null;
}

function fakeEnv(over: Partial<EnvState> = {}) {
  const state: EnvState = { isIos: false, standalone: false, supported: true, permission: 'default', asks: 'granted', sub: null, ...over };
  const calls = { register: 0, ask: 0, subscribe: [] as Uint8Array[], unsubscribe: 0 };
  const env: PushEnv = {
    get isIos() { return state.isIos; },
    get standalone() { return state.standalone; },
    get supported() { return state.supported; },
    permission: () => state.permission,
    requestPermission: () => {
      calls.ask++;
      state.permission = state.asks;
      return Promise.resolve(state.asks);
    },
    registerWorker: () => {
      calls.register++;
      return Promise.resolve();
    },
    currentSubscription: () => Promise.resolve(state.sub),
    subscribe: (key) => {
      calls.subscribe.push(key);
      state.sub = SUB;
      return Promise.resolve(SUB);
    },
    unsubscribe: () => {
      calls.unsubscribe++;
      state.sub = null;
      return Promise.resolve();
    },
  };
  return { env, state, calls };
}

function fakeRepo(over: Partial<PushRepo> = {}) {
  const repo = {
    pushSubscribe: vi.fn(() => Promise.resolve(ok(undefined))),
    pushUnsubscribe: vi.fn(() => Promise.resolve(ok(undefined))),
    pushWeekly: vi.fn(() => Promise.resolve(ok<boolean | null>(true))),
    pushSetWeekly: vi.fn(() => Promise.resolve(ok(undefined))),
    ...over,
  };
  return repo as typeof repo & PushRepo;
}

afterEach(() => {
  vi.restoreAllMocks();
});

describe('PushService.status', () => {
  it('is hidden without a VAPID key', async () => {
    expect(await new PushService(fakeRepo(), fakeEnv().env, null).status()).toBe('hidden');
  });
  it('tells iOS outside the Home Screen to add Azm first, even though the Push API is missing there', async () => {
    const { env } = fakeEnv({ isIos: true, standalone: false, supported: false });
    expect(await new PushService(fakeRepo(), env, KEY).status()).toBe('ios_install');
  });
  it('an installed iOS app is judged like any browser', async () => {
    expect(await new PushService(fakeRepo(), fakeEnv({ isIos: true, standalone: true }).env, KEY).status()).toBe('off');
  });
  it('is unsupported without service workers or the Push API', async () => {
    expect(await new PushService(fakeRepo(), fakeEnv({ supported: false }).env, KEY).status()).toBe('unsupported');
  });
  it('is denied when the browser says so, and never asks again', async () => {
    const { env, calls } = fakeEnv({ permission: 'denied' });
    const service = new PushService(fakeRepo(), env, KEY);
    expect(await service.status()).toBe('denied');
    expect(calls.ask).toBe(0);
  });
  it('is off by default, on only with permission and a subscription', async () => {
    expect(await new PushService(fakeRepo(), fakeEnv().env, KEY).status()).toBe('off');
    expect(await new PushService(fakeRepo(), fakeEnv({ permission: 'granted' }).env, KEY).status()).toBe('off');
    expect(await new PushService(fakeRepo(), fakeEnv({ permission: 'granted', sub: SUB }).env, KEY).status()).toBe('on');
  });
  it('a browser that throws is unsupported', async () => {
    const { env } = fakeEnv({ permission: 'granted' });
    const broken: PushEnv = { ...env, currentSubscription: () => Promise.reject(new Error('boom')) };
    expect(await new PushService(fakeRepo(), broken, KEY).status()).toBe('unsupported');
  });
  it('never asks for permission by itself', async () => {
    const { env, calls } = fakeEnv();
    await new PushService(fakeRepo(), env, KEY).status();
    expect(calls.ask).toBe(0);
    expect(calls.register).toBe(0);
  });
});

describe('PushService.enable', () => {
  it('registers, asks, subscribes with the VAPID key and saves with the language', async () => {
    const { env, calls } = fakeEnv();
    const repo = fakeRepo();
    const result = await new PushService(repo, env, KEY).enable(GYM, 'ar');
    expect(result).toEqual(ok('on'));
    expect(calls.register).toBe(1);
    expect(calls.ask).toBe(1);
    expect(calls.subscribe).toHaveLength(1);
    expect(calls.subscribe[0]).toEqual(decodeKey(KEY));
    expect(calls.subscribe[0]).toHaveLength(65);
    expect(repo.pushSubscribe).toHaveBeenCalledWith(GYM, SUB, 'ar');
  });
  it('a refused prompt is "denied" and nothing is saved', async () => {
    const { env, calls } = fakeEnv({ asks: 'denied' });
    const repo = fakeRepo();
    expect(await new PushService(repo, env, KEY).enable(GYM, 'en')).toEqual(ok('denied'));
    expect(calls.subscribe).toHaveLength(0);
    expect(repo.pushSubscribe).not.toHaveBeenCalled();
  });
  it('a dismissed prompt leaves it off', async () => {
    const { env } = fakeEnv({ asks: 'default' });
    const repo = fakeRepo();
    expect(await new PushService(repo, env, KEY).enable(GYM, 'en')).toEqual(ok('off'));
    expect(repo.pushSubscribe).not.toHaveBeenCalled();
  });
  it('does nothing where alerts cannot work', async () => {
    for (const [over, state] of [
      [{ supported: false }, 'unsupported'],
      [{ isIos: true }, 'ios_install'],
      [{ permission: 'denied' }, 'denied'],
    ] as const) {
      const { env, calls } = fakeEnv(over);
      expect(await new PushService(fakeRepo(), env, KEY).enable(GYM, 'en')).toEqual(ok(state));
      expect(calls.ask).toBe(0);
    }
  });
  it('a server refusal drops the browser subscription again and returns the failure', async () => {
    const { env, calls, state } = fakeEnv();
    const repo = fakeRepo({ pushSubscribe: vi.fn(() => Promise.resolve(failed({ kind: 'forbidden' }))) });
    expect(await new PushService(repo, env, KEY).enable(GYM, 'en')).toEqual(failed({ kind: 'forbidden' }));
    expect(calls.unsubscribe).toBe(1);
    expect(state.sub).toBeNull();
  });
  it('a browser error is a server failure, never a throw', async () => {
    const { env } = fakeEnv();
    const broken: PushEnv = { ...env, subscribe: () => Promise.reject(new Error('push service down')) };
    expect(await new PushService(fakeRepo(), broken, KEY).enable(GYM, 'en')).toEqual(failed({ kind: 'server' }));
  });
});

describe('PushService.disable', () => {
  it('removes the server row first, then the browser subscription', async () => {
    const { env, calls } = fakeEnv({ permission: 'granted', sub: SUB });
    const repo = fakeRepo();
    expect(await new PushService(repo, env, KEY).disable()).toEqual(ok('off'));
    expect(repo.pushUnsubscribe).toHaveBeenCalledWith(SECRET_ENDPOINT);
    expect(calls.unsubscribe).toBe(1);
  });
  it('keeps the browser subscription when the server cannot be reached, so it can be retried', async () => {
    const { env, calls } = fakeEnv({ permission: 'granted', sub: SUB });
    const repo = fakeRepo({ pushUnsubscribe: vi.fn(() => Promise.resolve(failed({ kind: 'offline' }))) });
    expect(await new PushService(repo, env, KEY).disable()).toEqual(failed({ kind: 'offline' }));
    expect(calls.unsubscribe).toBe(0);
  });
  it('is fine with nothing to remove', async () => {
    const repo = fakeRepo();
    expect(await new PushService(repo, fakeEnv().env, KEY).disable()).toEqual(ok('off'));
    expect(repo.pushUnsubscribe).not.toHaveBeenCalled();
  });
});

describe('PushService.weekly and setWeekly', () => {
  it('reads the switch of this phone and changes it, with this phone\'s endpoint', async () => {
    const { env } = fakeEnv({ permission: 'granted', sub: SUB });
    const repo = fakeRepo({ pushWeekly: vi.fn(() => Promise.resolve(ok<boolean | null>(false))) });
    const service = new PushService(repo, env, KEY);
    expect(await service.weekly()).toEqual(ok(false));
    expect(repo.pushWeekly).toHaveBeenCalledWith(SECRET_ENDPOINT);
    expect(await service.setWeekly(true)).toEqual(ok(undefined));
    expect(repo.pushSetWeekly).toHaveBeenCalledWith(SECRET_ENDPOINT, true);
  });
  it('without a subscription there is no switch, and nothing is sent', async () => {
    const repo = fakeRepo();
    const service = new PushService(repo, fakeEnv().env, KEY);
    expect(await service.weekly()).toEqual(ok(null));
    expect(await service.setWeekly(false)).toEqual(failed({ kind: 'not_found' }));
    expect(repo.pushWeekly).not.toHaveBeenCalled();
    expect(repo.pushSetWeekly).not.toHaveBeenCalled();
  });
  it('a server failure comes back as a failure; a browser error is a server failure, never a throw', async () => {
    const { env } = fakeEnv({ permission: 'granted', sub: SUB });
    const repo = fakeRepo({ pushSetWeekly: vi.fn(() => Promise.resolve(failed({ kind: 'offline' }))) });
    expect(await new PushService(repo, env, KEY).setWeekly(false)).toEqual(failed({ kind: 'offline' }));
    const broken: PushEnv = { ...env, currentSubscription: () => Promise.reject(new Error('boom')) };
    expect(await new PushService(fakeRepo(), broken, KEY).weekly()).toEqual(failed({ kind: 'server' }));
    expect(await new PushService(fakeRepo(), broken, KEY).setWeekly(true)).toEqual(failed({ kind: 'server' }));
  });
});

describe('PushService.release (sign-out)', () => {
  it('unsubscribes this phone on the server and in the browser', async () => {
    const { env, calls } = fakeEnv({ permission: 'granted', sub: SUB });
    const repo = fakeRepo();
    await new PushService(repo, env, KEY).release();
    expect(repo.pushUnsubscribe).toHaveBeenCalledWith(SECRET_ENDPOINT);
    expect(calls.unsubscribe).toBe(1);
  });
  it('never throws, whatever fails', async () => {
    const { env } = fakeEnv({ permission: 'granted', sub: SUB });
    const repo = fakeRepo({ pushUnsubscribe: vi.fn(() => Promise.reject(new Error('offline'))) });
    await expect(new PushService(repo, env, KEY).release()).resolves.toBeUndefined();
  });
  it('stops waiting after a few seconds', async () => {
    vi.useFakeTimers();
    try {
      const { env } = fakeEnv({ permission: 'granted', sub: SUB });
      const repo = fakeRepo({ pushUnsubscribe: vi.fn(() => new Promise<Result<void>>(() => undefined)) });
      let done = false;
      const pending = new PushService(repo, env, KEY).release().then(() => { done = true; });
      await vi.advanceTimersByTimeAsync(RELEASE_MS - 1);
      expect(done).toBe(false);
      await vi.advanceTimersByTimeAsync(2);
      await pending;
      expect(done).toBe(true);
    } finally {
      vi.useRealTimers();
    }
  });
  it('does nothing without a key, support or a subscription', async () => {
    const repo = fakeRepo();
    await new PushService(repo, fakeEnv({ sub: SUB }).env, null).release();
    await new PushService(repo, fakeEnv({ supported: false }).env, KEY).release();
    await new PushService(repo, fakeEnv().env, KEY).release();
    expect(repo.pushUnsubscribe).not.toHaveBeenCalled();
  });
});

describe('privacy', () => {
  it('never logs the endpoint or the keys, in any flow', async () => {
    const spies = (['log', 'info', 'warn', 'error', 'debug'] as const).map((name) => vi.spyOn(console, name).mockImplementation(() => undefined));
    const { env } = fakeEnv();
    const service = new PushService(fakeRepo(), env, KEY);
    await service.status();
    await service.enable(GYM, 'en');
    await service.disable();
    await service.enable(GYM, 'en');
    await service.release();
    for (const spy of spies) expect(JSON.stringify(spy.mock.calls)).not.toContain('secret-endpoint');
    expect(spies.reduce((n, spy) => n + spy.mock.calls.length, 0)).toBe(0);
  });
});

describe('browserPushEnv', () => {
  const win = (ua: string, over: Record<string, unknown> = {}, standalone = false) =>
    ({
      navigator: { userAgent: ua, maxTouchPoints: 0, serviceWorker: {}, ...over },
      matchMedia: () => ({ matches: standalone }),
      PushManager: function PushManager() { /* feature test only */ },
      Notification: { permission: 'default', requestPermission: () => Promise.resolve('granted') },
    }) as unknown as Window & typeof globalThis;

  it('reads iPhone, iPad (which says Macintosh) and Home Screen mode', () => {
    expect(browserPushEnv(win('Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X)')).isIos).toBe(true);
    expect(browserPushEnv(win('Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)', { maxTouchPoints: 5 })).isIos).toBe(true);
    expect(browserPushEnv(win('Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)')).isIos).toBe(false);
    expect(browserPushEnv(win('Mozilla/5.0 (iPhone)', {}, true)).standalone).toBe(true);
    expect(browserPushEnv(win('Mozilla/5.0 (iPhone)', { standalone: true })).standalone).toBe(true);
    expect(browserPushEnv(win('Mozilla/5.0 (iPhone)')).standalone).toBe(false);
  });
  it('needs service workers, the Push API and notifications', () => {
    expect(browserPushEnv(win('Chrome')).supported).toBe(true);
    const noSw = win('Chrome');
    delete (noSw.navigator as unknown as Record<string, unknown>).serviceWorker;
    expect(browserPushEnv(noSw).supported).toBe(false);
    const noPush = win('Chrome') as unknown as Record<string, unknown>;
    delete noPush.PushManager;
    expect(browserPushEnv(noPush as unknown as Window & typeof globalThis).supported).toBe(false);
  });
});

describe('decodeKey', () => {
  it('decodes base64url without padding', () => {
    expect([...decodeKey('AQID')]).toEqual([1, 2, 3]);
    expect([...decodeKey('-_8')]).toEqual([251, 255]);
  });
});
