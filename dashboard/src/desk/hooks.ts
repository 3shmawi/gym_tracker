import { useEffect, useLayoutEffect, useRef, useState } from 'preact/hooks';

/** The clock, re-read every [everyMs] (null: not ticking). */
export function useNow(everyMs: number | null): number {
  const [now, setNow] = useState(() => Date.now());
  useEffect(() => {
    if (everyMs === null) return undefined;
    setNow(Date.now());
    const id = setInterval(() => {
      setNow(Date.now());
    }, everyMs);
    return () => {
      clearInterval(id);
    };
  }, [everyMs]);
  return now;
}

export interface KeyHandlers {
  onDigit: (digit: string) => void;
  onBackspace: () => void;
  onEnter: () => void;
  /** Return true when Esc was used (the key is then kept from closing the dialog). */
  onEscape: () => boolean;
}

/**
 * The keyboard of a PIN pad: digits (also Arabic-Indic ٠-٩, mapped by the
 * caller's `normalizePin`), Backspace, Enter, Esc. Listens on the document in
 * the capture phase so it runs before a dialog's own Esc handling. Keys typed
 * into a text field or pressed on a button are left alone.
 */
export function usePinKeys(enabled: boolean, handlers: KeyHandlers, normalize: (key: string) => string): void {
  // Always the handlers of the latest render, and a layout effect (not after paint): a fast typist
  // or a barcode-style burst of keys must not fall between a screen appearing and its keys listening.
  const latest = useRef(handlers);
  latest.current = handlers;
  const on = useRef(enabled);
  on.current = enabled;
  useLayoutEffect(() => {
    const onKey = (event: KeyboardEvent) => {
      if (!on.current) return;
      if (event.ctrlKey || event.metaKey || event.altKey) return;
      const target = event.target instanceof HTMLElement ? event.target : null;
      const inField = target?.tagName === 'INPUT' && (target as HTMLInputElement).type !== 'radio';
      if (inField) return;
      if (event.key === 'Escape') {
        if (latest.current.onEscape()) {
          event.preventDefault();
          event.stopPropagation();
        }
        return;
      }
      if (event.key === 'Backspace') {
        event.preventDefault();
        latest.current.onBackspace();
        return;
      }
      if (event.key === 'Enter') {
        if (target?.tagName === 'BUTTON') return;
        event.preventDefault();
        latest.current.onEnter();
        return;
      }
      const digit = normalize(event.key);
      if (/^[0-9]$/.test(digit)) {
        event.preventDefault();
        latest.current.onDigit(digit);
      }
    };
    document.addEventListener('keydown', onKey, true);
    return () => {
      document.removeEventListener('keydown', onKey, true);
    };
  }, [normalize]);
}

/** `navigator.onLine`, kept current. */
export function useOnlineNow(): boolean {
  const [online, setOnline] = useState(() => navigator.onLine);
  useEffect(() => {
    const up = () => {
      setOnline(true);
    };
    const down = () => {
      setOnline(false);
    };
    window.addEventListener('online', up);
    window.addEventListener('offline', down);
    // The network may have changed between the first render and now: read it again.
    setOnline(navigator.onLine);
    return () => {
      window.removeEventListener('online', up);
      window.removeEventListener('offline', down);
    };
  }, []);
  return online;
}

export type Load<T> = { kind: 'loading' } | { kind: 'error' } | { kind: 'ready'; data: T };

/**
 * Runs [load] now and whenever [deps] change. The first read shows `loading`;
 * a later read keeps the old data on screen until the new one arrives. A
 * failed read is `error` (the page offers `retry`). Answers of a read that was
 * overtaken by a newer one are dropped.
 */
export function useLoad<T>(load: () => Promise<T>, deps: readonly unknown[]): { state: Load<T>; retry: () => void } {
  const [state, setState] = useState<Load<T>>({ kind: 'loading' });
  const [attempt, setAttempt] = useState(0);
  const latest = useRef(load);
  latest.current = load;
  const turn = useRef(0);
  useEffect(() => {
    turn.current += 1;
    const mine = turn.current;
    latest
      .current()
      .then((data) => {
        if (turn.current === mine) setState({ kind: 'ready', data });
      })
      .catch(() => {
        if (turn.current === mine) setState({ kind: 'error' });
      });
    return () => {
      turn.current += 1;
    };
  }, [...deps, attempt]);
  return {
    state,
    retry: () => {
      setState({ kind: 'loading' });
      setAttempt((n) => n + 1);
    },
  };
}
