// The only browser storage the dashboard writes itself: language and theme, and
// the desk's "reduce effects" choice. None is personal data. The session is stored by supabase-js only.
// Storage may be blocked (private mode): every access is guarded.

export type Lang = 'en' | 'ar';
export type Theme = 'light' | 'dark';

export interface Prefs {
  readonly lang: Lang;
  readonly theme: Theme;
}

const KEY = 'azm.dashboard.prefs.v1';

function systemTheme(): Theme {
  try {
    return window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light';
  } catch {
    return 'light';
  }
}

function systemLang(): Lang {
  try {
    return navigator.language.toLowerCase().startsWith('ar') ? 'ar' : 'en';
  } catch {
    return 'en';
  }
}

/** [defaultLang] replaces the browser's language when nothing is saved (the desk starts in Arabic). */
export function loadPrefs(defaultLang?: Lang): Prefs {
  const fallback: Prefs = { lang: defaultLang ?? systemLang(), theme: systemTheme() };
  try {
    const raw = window.localStorage.getItem(KEY);
    if (!raw) return fallback;
    const parsed: unknown = JSON.parse(raw);
    if (typeof parsed !== 'object' || parsed === null) return fallback;
    const { lang, theme } = parsed as Record<string, unknown>;
    return {
      lang: lang === 'ar' || lang === 'en' ? lang : fallback.lang,
      theme: theme === 'dark' || theme === 'light' ? theme : fallback.theme,
    };
  } catch {
    return fallback;
  }
}

export function savePrefs(prefs: Prefs): void {
  try {
    window.localStorage.setItem(KEY, JSON.stringify({ lang: prefs.lang, theme: prefs.theme }));
  } catch {
    // Storage blocked: the choice lasts for this tab only.
  }
}

/** The desk's "reduce effects" choice (slow computers): this computer only, never synced. */
export const REDUCE_KEY = 'azm.desk.reduceEffects';

export function loadReduceEffects(): boolean {
  try {
    return window.localStorage.getItem(REDUCE_KEY) === '1';
  } catch {
    return false;
  }
}

export function saveReduceEffects(on: boolean): void {
  try {
    window.localStorage.setItem(REDUCE_KEY, on ? '1' : '0');
  } catch {
    // Storage blocked: the choice lasts until the window closes.
  }
}
