// The only browser storage of the console: language and theme. Neither is
// personal. Storage may be blocked (private mode): every access is guarded.

export type Lang = 'ar' | 'en';
export type Theme = 'light' | 'dark';

export interface Prefs {
  readonly lang: Lang;
  /** Null follows the system. */
  readonly theme: Theme | null;
}

const KEY = 'azm.console.prefs.v1';

export function loadPrefs(): Prefs {
  try {
    const parsed: unknown = JSON.parse(window.localStorage.getItem(KEY) ?? 'null');
    const { lang, theme } = (parsed ?? {}) as Record<string, unknown>;
    return { lang: lang === 'en' ? 'en' : 'ar', theme: theme === 'light' || theme === 'dark' ? theme : null };
  } catch {
    return { lang: 'ar', theme: null };
  }
}

export function savePrefs({ lang, theme }: Prefs): void {
  try {
    window.localStorage.setItem(KEY, JSON.stringify({ lang, theme }));
  } catch {
    // Storage blocked: the choice lasts for this tab only.
  }
}
