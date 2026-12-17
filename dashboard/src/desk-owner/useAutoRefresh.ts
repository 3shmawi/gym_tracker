import { useEffect, useRef } from 'preact/hooks';

/** How often an owner page reloads itself while it is on screen. */
export const AUTO_REFRESH_MS = 30_000;

/**
 * Calls [reload] every [everyMs] while the tab is visible and online, so the owner sees the
 * desk's changes without pressing Refresh. Paused when the tab is hidden or the browser is
 * offline; when it comes back (visible, or `online`) it reloads at once if the last call was
 * [everyMs] or more ago. A tick is skipped while the previous reload (a returned promise) is
 * still running. [reload] must be a "silent" reload: it keeps what is on screen, shows no
 * spinner and ignores a failure.
 */
export function useAutoRefresh(reload: () => void | Promise<void>, everyMs: number = AUTO_REFRESH_MS): void {
  const reloadRef = useRef(reload);
  reloadRef.current = reload;

  useEffect(() => {
    let last = Date.now();
    let running = false;
    let timer: ReturnType<typeof setInterval> | undefined;

    const active = (): boolean => document.visibilityState === 'visible' && navigator.onLine;

    const fire = (): void => {
      if (running) return;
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
        });
    };

    const stop = (): void => {
      clearInterval(timer);
      timer = undefined;
    };
    const start = (): void => {
      if (timer !== undefined || !active()) return;
      timer = setInterval(() => {
        if (active()) fire();
      }, everyMs);
    };
    const resume = (): void => {
      if (!active()) {
        stop();
        return;
      }
      if (Date.now() - last >= everyMs) fire();
      stop();
      start();
    };

    document.addEventListener('visibilitychange', resume);
    globalThis.addEventListener('online', resume);
    globalThis.addEventListener('offline', stop);
    start();
    return () => {
      stop();
      document.removeEventListener('visibilitychange', resume);
      globalThis.removeEventListener('online', resume);
      globalThis.removeEventListener('offline', stop);
    };
  }, [everyMs]);
}
