import { failed, ok, type Result } from '../core/result';
import type { Lang } from '../core/prefs';
import type { PushSubscriptionData } from './api';

// Web Push for the owner's alerts (docs/designs/gym_desk.md §6.15, "W7 decisions
// (Web Push)"). The logic is here, with every browser API injected (`PushEnv`) so it
// can be tested; `browserPushEnv` is the real one. The push endpoint and the keys
// are personal data: they go to the server's RPCs and nowhere else, never to a
// log, an analytics event or the page.

/** What the panel shows. `hidden` = no VAPID key is configured. */
export type PushState = 'hidden' | 'unsupported' | 'ios_install' | 'denied' | 'off' | 'on';

/** The browser, as the logic needs it. */
export interface PushEnv {
  /** iPhone or iPad (Safari only shows Web Push for a Home Screen web app). */
  readonly isIos: boolean;
  /** Opened from the Home Screen (standalone display mode). */
  readonly standalone: boolean;
  /** Service workers, the Push API and notifications are all there. */
  readonly supported: boolean;
  permission(): NotificationPermission;
  requestPermission(): Promise<NotificationPermission>;
  /** Registers /sw.js and waits until it is active. */
  registerWorker(): Promise<void>;
  /** This browser's subscription, if it has one (does not register anything). */
  currentSubscription(): Promise<PushSubscriptionData | null>;
  subscribe(applicationServerKey: Uint8Array<ArrayBuffer>): Promise<PushSubscriptionData>;
  /** Drops this browser's subscription at the push service. */
  unsubscribe(): Promise<void>;
}

/** The RPCs and the one select of this browser's subscription (DeskOwnerRepository). */
export interface PushRepo {
  pushSubscribe: (gymId: string, subscription: PushSubscriptionData, lang: Lang) => Promise<Result<void>>;
  pushUnsubscribe: (endpoint: string) => Promise<Result<void>>;
  /** Whether this browser's subscription gets the weekly summary; null when it has none. */
  pushWeekly: (endpoint: string) => Promise<Result<boolean | null>>;
  pushSetWeekly: (endpoint: string, on: boolean) => Promise<Result<void>>;
}

const b64url = (buffer: ArrayBuffer | null): string => {
  if (!buffer) return '';
  let binary = '';
  for (const byte of new Uint8Array(buffer)) binary += String.fromCharCode(byte);
  return btoa(binary).replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', '');
};

export function decodeKey(text: string): Uint8Array<ArrayBuffer> {
  const padded = text.replaceAll('-', '+').replaceAll('_', '/') + '='.repeat((4 - (text.length % 4)) % 4);
  const binary = atob(padded);
  const out = new Uint8Array(new ArrayBuffer(binary.length));
  for (let i = 0; i < binary.length; i++) out[i] = binary.charCodeAt(i);
  return out;
}

function toData(sub: PushSubscription): PushSubscriptionData {
  return { endpoint: sub.endpoint, p256dh: b64url(sub.getKey('p256dh')), auth: b64url(sub.getKey('auth')) };
}

/** The real browser. [win] is injectable for tests of this function itself. */
export function browserPushEnv(win: Window & typeof globalThis = window): PushEnv {
  const nav = win.navigator;
  const ua = nav.userAgent;
  // iPadOS 13+ says "Macintosh" with a touch screen.
  const isIos = /iPad|iPhone|iPod/.test(ua) || (/Macintosh/.test(ua) && nav.maxTouchPoints > 1);
  const standalone = win.matchMedia('(display-mode: standalone)').matches || (nav as Navigator & { standalone?: boolean }).standalone === true;
  const supported = 'serviceWorker' in nav && 'PushManager' in win && 'Notification' in win;
  const registration = async (): Promise<ServiceWorkerRegistration | undefined> => nav.serviceWorker.getRegistration('/');
  return {
    isIos,
    standalone,
    supported,
    permission: () => win.Notification.permission,
    requestPermission: () => win.Notification.requestPermission(),
    async registerWorker() {
      await nav.serviceWorker.register('/sw.js', { scope: '/' });
      await nav.serviceWorker.ready;
    },
    async currentSubscription() {
      const sub = await (await registration())?.pushManager.getSubscription();
      return sub ? toData(sub) : null;
    },
    async subscribe(key) {
      const reg = await nav.serviceWorker.ready;
      const subscribe = () => reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: key });
      try {
        return toData(await subscribe());
      } catch (error) {
        // A subscription made with another key: drop it and ask again once.
        if (error instanceof DOMException && error.name === 'InvalidStateError') {
          await (await reg.pushManager.getSubscription())?.unsubscribe();
          return toData(await subscribe());
        }
        throw error;
      }
    },
    async unsubscribe() {
      await (await (await registration())?.pushManager.getSubscription())?.unsubscribe();
    },
  };
}

/** Sign-out waits at most this long for the server before the session ends anyway. */
export const RELEASE_MS = 3000;

export class PushService {
  constructor(
    private readonly repo: PushRepo,
    private readonly env: PushEnv,
    /** The VAPID public key (base64url), or null: the panel is hidden. */
    private readonly publicKey: string | null,
  ) {}

  /** Where this browser stands. Never throws. */
  async status(): Promise<PushState> {
    if (this.publicKey === null) return 'hidden';
    const { env } = this;
    // Safari on iOS has no Push API outside a Home Screen web app.
    if (env.isIos && !env.standalone) return 'ios_install';
    if (!env.supported) return 'unsupported';
    try {
      const permission = env.permission();
      if (permission === 'denied') return 'denied';
      if (permission === 'granted' && (await env.currentSubscription()) !== null) return 'on';
    } catch {
      // A browser that throws here cannot show alerts reliably.
      return 'unsupported';
    }
    return 'off';
  }

  /**
   * Turn on: the permission is asked here and only here (a press of the button).
   * ok('on') on success; ok('denied') when the person said no; ok('off') when the
   * prompt was dismissed; a failure when the browser or the server said no.
   */
  async enable(gymId: string, lang: Lang): Promise<Result<PushState>> {
    const state = await this.status();
    if (state === 'hidden' || state === 'unsupported' || state === 'ios_install' || state === 'denied') return ok(state);
    if (this.publicKey === null) return ok('hidden');
    try {
      await this.env.registerWorker();
      const permission = await this.env.requestPermission();
      if (permission === 'denied') return ok('denied');
      if (permission !== 'granted') return ok('off');
      const sub = await this.env.subscribe(decodeKey(this.publicKey));
      const saved = await this.repo.pushSubscribe(gymId, sub, lang);
      if (!saved.ok) {
        await this.quietly(() => this.env.unsubscribe());
        return failed(saved.failure);
      }
      return ok('on');
    } catch {
      return failed({ kind: 'server' });
    }
  }

  /** Turn off here: the server first (so a failure can be retried), then the browser. */
  async disable(): Promise<Result<PushState>> {
    try {
      const sub = await this.env.currentSubscription();
      if (sub) {
        const removed = await this.repo.pushUnsubscribe(sub.endpoint);
        if (!removed.ok) return failed(removed.failure);
        await this.env.unsubscribe();
      }
      return ok('off');
    } catch {
      return failed({ kind: 'server' });
    }
  }

  /** The weekly-summary switch of this browser: ok(null) when it has no subscription. Never throws. */
  async weekly(): Promise<Result<boolean | null>> {
    try {
      const sub = await this.env.currentSubscription();
      return sub ? await this.repo.pushWeekly(sub.endpoint) : ok(null);
    } catch {
      return failed({ kind: 'server' });
    }
  }

  /** Turns the weekly summary on or off for this browser. Never throws. */
  async setWeekly(on: boolean): Promise<Result<void>> {
    try {
      const sub = await this.env.currentSubscription();
      return sub ? await this.repo.pushSetWeekly(sub.endpoint, on) : failed({ kind: 'not_found' });
    } catch {
      return failed({ kind: 'server' });
    }
  }

  /**
   * Before the session ends (sign-out): best effort, never throws, never waits
   * longer than RELEASE_MS. A row left behind goes with the push service's 404/410.
   */
  async release(): Promise<void> {
    if (this.publicKey === null || !this.env.supported) return;
    const work = (async () => {
      const sub = await this.env.currentSubscription();
      if (!sub) return;
      await this.repo.pushUnsubscribe(sub.endpoint);
      await this.env.unsubscribe();
    })().catch(() => undefined);
    let timer: ReturnType<typeof setTimeout> | undefined;
    const cap = new Promise<void>((resolve) => {
      timer = setTimeout(resolve, RELEASE_MS);
    });
    await Promise.race([work, cap]);
    clearTimeout(timer);
  }

  private async quietly(run: () => Promise<void>): Promise<void> {
    try {
      await run();
    } catch {
      // Nothing more to do.
    }
  }
}
