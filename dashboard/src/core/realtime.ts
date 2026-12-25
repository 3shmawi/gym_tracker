import type { SupabaseClient } from '@supabase/supabase-js';

// Real-time signals (docs/designs/realtime.md): the database tells an owner's browser
// "something changed" over a private Supabase Realtime Broadcast channel `gym:<gym id>`,
// event `changed`, payload `{ kind }` and nothing else. The page then reloads through the
// same RPC it already uses, so nothing new is read from the signal. Realtime docs checked
// 2026-12-18 (Broadcast, Authorization). A failed or refused join only means no signals:
// the 30 s timer still refreshes the page.

/** The kinds the server sends. Anything else is ignored. */
export const SIGNAL_KINDS = ['desk', 'alerts', 'requests', 'members', 'plan', 'news', 'workouts', 'card', 'body', 'nutrition'] as const;
export type SignalKind = (typeof SIGNAL_KINDS)[number];

/** Listens to a gym's signals; returns the function that stops listening. */
export type SignalSubscriber = (gymId: string, onKind: (kind: string) => void) => () => void;

const KNOWN: ReadonlySet<string> = new Set(SIGNAL_KINDS);

/** The kind of a broadcast message, or null when it is not exactly a known `{ kind }`. */
export function signalKind(message: unknown): SignalKind | null {
  if (typeof message !== 'object' || message === null) return null;
  const payload = (message as { payload?: unknown }).payload;
  if (typeof payload !== 'object' || payload === null) return null;
  const kind = (payload as { kind?: unknown }).kind;
  if (typeof kind !== 'string' || kind.length > 16 || !KNOWN.has(kind)) return null;
  return kind as SignalKind;
}

interface Hub {
  readonly listeners: Set<(kind: string) => void>;
  readonly close: () => void;
}

const hubs = new WeakMap<object, Map<string, Hub>>();

function open(client: SupabaseClient, gymId: string, listeners: Set<(kind: string) => void>): () => void {
  let closed = false;
  let channel: ReturnType<SupabaseClient['channel']> | null = null;
  let authWatch: { unsubscribe: () => void } | null = null;

  const refreshAuth = (): void => {
    try {
      void Promise.resolve(client.realtime.setAuth()).catch(() => undefined);
    } catch {
      // No token to send: the join is refused and there are no signals.
    }
  };

  const start = async (): Promise<void> => {
    try {
      await Promise.resolve(client.realtime.setAuth());
    } catch {
      // Carry on: the join may still work, or be refused harmlessly.
    }
    if (closed) return;
    try {
      channel = client
        .channel(`gym:${gymId}`, { config: { private: true } })
        .on('broadcast', { event: 'changed' }, (message: unknown) => {
          const kind = signalKind(message);
          if (kind === null) return;
          for (const listener of [...listeners]) {
            try {
              listener(kind);
            } catch {
              // One bad listener must not stop the others.
            }
          }
        })
        .subscribe(() => undefined);
    } catch {
      channel = null;
    }
  };

  try {
    const { data } = client.auth.onAuthStateChange((event) => {
      if (event === 'TOKEN_REFRESHED' || event === 'SIGNED_IN') refreshAuth();
    });
    authWatch = data.subscription;
  } catch {
    authWatch = null;
  }
  void start();

  return () => {
    closed = true;
    try {
      authWatch?.unsubscribe();
    } catch {
      // ignore
    }
    if (channel) {
      try {
        void Promise.resolve(client.removeChannel(channel)).catch(() => undefined);
      } catch {
        // ignore
      }
    }
  };
}

/**
 * Calls [onKind] for each known signal of a gym. One channel per gym is shared by all
 * subscribers of a client; the last one to leave removes it. Never throws.
 */
export function subscribeGymSignals(client: SupabaseClient, gymId: string, onKind: (kind: string) => void): () => void {
  let byGym = hubs.get(client);
  if (!byGym) {
    byGym = new Map();
    hubs.set(client, byGym);
  }
  const map = byGym;
  let hub = map.get(gymId);
  if (!hub) {
    const listeners = new Set<(kind: string) => void>();
    hub = { listeners, close: open(client, gymId, listeners) };
    map.set(gymId, hub);
  }
  const mine = hub;
  mine.listeners.add(onKind);
  let done = false;
  return () => {
    if (done) return;
    done = true;
    mine.listeners.delete(onKind);
    if (mine.listeners.size === 0 && map.get(gymId) === mine) {
      map.delete(gymId);
      mine.close();
    }
  };
}
