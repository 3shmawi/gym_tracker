import { useContext, useEffect, useRef } from 'preact/hooks';
import { SignalsContext } from '../core/signals';

/** How often an owner page reloads itself while it is on screen. */
export const AUTO_REFRESH_MS = 30_000;

/** How long several signals in a row are folded into one reload. */
export const SIGNAL_DEBOUNCE_MS = 1_000;

/** The same for `messages`, which should show at once: short, but it still folds a burst. */
export const MESSAGE_SIGNAL_DEBOUNCE_MS = 100;

export interface AutoRefreshOptions {
  /** The timer period; default [AUTO_REFRESH_MS]. */
  readonly everyMs?: number;
  /** With [kinds]: also reload when the server signals one of these kinds for this gym. */
  readonly gymId?: string;
  readonly kinds?: readonly string[];
  /** How long signals in a row are folded; default [SIGNAL_DEBOUNCE_MS]. */
  readonly signalDebounceMs?: number;
}

/**
 * Calls [reload] every [everyMs] while the tab is visible and online, so the owner sees the
 * desk's changes without pressing Refresh. Paused when the tab is hidden or the browser is
 * offline; when it comes back (visible, or `online`) it reloads at once if the last call was
 * [everyMs] or more ago. A tick is skipped while the previous reload (a returned promise) is
 * still running. [reload] must be a "silent" reload: it keeps what is on screen, shows no
 * spinner and ignores a failure.
 *
 * With [AutoRefreshOptions.gymId] and `kinds`, a real-time signal of one of those kinds also
 * reloads, after a debounce ([AutoRefreshOptions.signalDebounceMs], 1 s) and under the same
 * guards; while the tab is hidden or offline it only marks the page stale and the reload happens
 * when it comes back. A signal that lands while a reload is running is not lost: one more reload
 * follows it, however many signals landed. Without a signals provider (or when Realtime is refused) only the timer runs.
 */
export function useAutoRefresh(reload: () => void | Promise<void>, options: number | AutoRefreshOptions = {}): void {
  const opts: AutoRefreshOptions = typeof options === 'number' ? { everyMs: options } : options;
  const everyMs = opts.everyMs ?? AUTO_REFRESH_MS;
  const gymId = opts.gymId;
  const signalDebounceMs = opts.signalDebounceMs ?? SIGNAL_DEBOUNCE_MS;
  const kindsKey = (opts.kinds ?? []).join(',');
  const subscribe = useContext(SignalsContext);
  const reloadRef = useRef(reload);
  reloadRef.current = reload;

  useEffect(() => {
    let last = Date.now();
    let running = false;
    let pending = false;
    let disposed = false;
    let timer: ReturnType<typeof setInterval> | undefined;
    let stale = false;
    let debounce: ReturnType<typeof setTimeout> | undefined;

    const active = (): boolean => document.visibilityState === 'visible' && navigator.onLine;

    const fire = (): void => {
      if (running) {
        pending = true;
        return;
      }
      last = Date.now();
      let result: void | Promise<void>;
      try {
        result = reloadRef.current();
      } catch {
        return;
      }
      if (result === undefined) return;
      running = true;
      void Promise.resolve(result)
        .catch(() => undefined)
        .finally(() => {
          running = false;
          if (!pending || disposed) return;
          pending = false;
          if (active()) fire();
          else stale = true;
        });
    };

    const stop = (): void => {
      clearInterval(timer);
      timer = undefined;
    };
    const start = (): void => {
      if (timer !== undefined || !active()) return;
      timer = setInterval(() => {
        if (active() && !running) fire();
      }, everyMs);
    };
    const resume = (): void => {
      if (!active()) {
        stop();
        return;
      }
      if (stale) {
        stale = false;
        fire();
      } else if (Date.now() - last >= everyMs) fire();
      stop();
      start();
    };

    document.addEventListener('visibilitychange', resume);
    globalThis.addEventListener('online', resume);
    globalThis.addEventListener('offline', stop);
    start();

    const kinds = kindsKey === '' ? [] : kindsKey.split(',');
    const unsubscribe =
      subscribe && gymId !== undefined && kinds.length > 0
        ? subscribe(gymId, (kind) => {
            if (!kinds.includes(kind)) return;
            if (!active()) {
              stale = true;
              return;
            }
            clearTimeout(debounce);
            debounce = setTimeout(() => {
              debounce = undefined;
              if (active()) fire();
              else stale = true;
            }, signalDebounceMs);
          })
        : undefined;
    return () => {
      disposed = true;
      unsubscribe?.();
      clearTimeout(debounce);
      stop();
      document.removeEventListener('visibilitychange', resume);
      globalThis.removeEventListener('online', resume);
      globalThis.removeEventListener('offline', stop);
    };
  }, [everyMs, gymId, kindsKey, signalDebounceMs, subscribe]);
}
