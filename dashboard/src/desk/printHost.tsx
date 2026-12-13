import { render, type ComponentChildren } from 'preact';
import { useCallback, useEffect, useRef } from 'preact/hooks';
import { I18nContext, useI18n } from '../i18n';

const nextFrame = (): Promise<void> =>
  new Promise<void>((resolve) => {
    // A hidden window may never get a frame: the timer is the way out.
    const timer = setTimeout(resolve, 60);
    if (typeof requestAnimationFrame === 'function') {
      requestAnimationFrame(() => {
        clearTimeout(timer);
        resolve();
      });
    }
  });

/**
 * Prints a page of our own: `printNode(<Sheet />)` renders it into a host
 * outside the app tree (only shown in print media), waits one frame and calls
 * the injected `print`. The host is cleared on `afterprint`, the next print
 * or unmount. The language of the page is the caller's.
 */
export function usePrintHost(print: () => void): (content: ComponentChildren) => Promise<void> {
  const i18n = useI18n();
  const i18nRef = useRef(i18n);
  i18nRef.current = i18n;
  const printRef = useRef(print);
  printRef.current = print;
  const host = useRef<HTMLDivElement | null>(null);

  const clear = useCallback((): void => {
    if (host.current === null) return;
    render(null, host.current);
    host.current.remove();
    host.current = null;
  }, []);

  useEffect(() => {
    window.addEventListener('afterprint', clear);
    return () => {
      window.removeEventListener('afterprint', clear);
      clear();
    };
  }, [clear]);

  return useCallback(
    async (content) => {
      clear();
      const el = document.createElement('div');
      el.className = 'dk-print-host';
      document.body.appendChild(el);
      host.current = el;
      render(<I18nContext.Provider value={i18nRef.current}>{content}</I18nContext.Provider>, el);
      await nextFrame();
      // Not cleared here: a WebView's print() may return before the page is printed.
      // The page is hidden on screen; `afterprint`, the next print or leaving the page clears it.
      printRef.current();
    },
    [clear],
  );
}
