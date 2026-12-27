import type { ComponentChildren } from 'preact';
import type { Theme } from '../core/prefs.ts';
import { useI18n } from '../i18n/index.ts';
import { Icon } from './icons.tsx';

export interface Toggles {
  readonly theme: Theme;
  readonly onLang: () => void;
  readonly onTheme: () => void;
}

export function ToggleButtons({ theme, onLang, onTheme }: Toggles) {
  const { t, lang } = useI18n();
  return (
    <>
      <button type="button" class="round" onClick={onLang} aria-label={t.toArabic} data-testid="lang">
        <span lang={lang === 'ar' ? 'en' : 'ar'}>{t.toOtherShort}</span>
      </button>
      <button type="button" class="round" onClick={onTheme} aria-label={theme === 'dark' ? t.lightMode : t.darkMode} data-testid="theme">
        <Icon name={theme === 'dark' ? 'sun' : 'moon'} />
      </button>
    </>
  );
}

/** A screen with one card in the middle. */
export function Center({ toggles, banner, wide, children }: { toggles: Toggles; banner: ComponentChildren; wide?: boolean; children: ComponentChildren }) {
  return (
    <div class="screen">
      <div class="toolbar">
        <ToggleButtons {...toggles} />
      </div>
      {banner}
      <main class="center">
        <section class={`panel${wide ? ' panel-wide' : ''}`}>{children}</section>
      </main>
    </div>
  );
}

export function Brand({ big }: { big?: boolean }) {
  const { t } = useI18n();
  return (
    <div class={`brand${big ? ' brand-big' : ''}`}>
      <img src="/logo-96.png" alt="" width="48" height="48" />
      <div>
        <p class="brand-name">{t.appName}</p>
        <p class="cap">{t.console}</p>
      </div>
    </div>
  );
}
