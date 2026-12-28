// The signed-in frame: header, offline banner, navigation, the session warning
// and the page's title. Every screen behind the passkey is built in it.
import type { ComponentChildren } from 'preact';
import { atTotalLimit, minutesSeconds, WARN_MS } from '../core/clock.ts';
import { sessionTimes } from '../core/session.ts';
import { useI18n } from '../i18n/index.ts';
import { Brand, ToggleButtons, type Toggles } from './frame.tsx';
import { Icon } from './icons.tsx';
import { Banner, Button, Title } from './parts.tsx';

export type Tab = 'security' | 'audit';

/** What the app hands to every signed-in screen. */
export interface ShellProps {
  readonly toggles: Toggles;
  readonly banner: ComponentChildren;
  /** Milliseconds until the session ends. */
  readonly left: number;
  readonly onTab: (tab: Tab) => void;
  readonly onSignOut: () => void;
}

export function Shell({ tab, onTab, toggles, banner, left, busy, onStay, onSignOut, title, sub, children }: ShellProps & {
  tab: Tab;
  busy: boolean;
  /** Asks the server again, which keeps the session alive. */
  onStay: () => void;
  title: string;
  sub: string;
  children: ComponentChildren;
}) {
  const { t } = useI18n();
  const items = [
    { name: 'audit', icon: 'log', text: t.auditTitle },
    { name: 'security', icon: 'shield', text: t.securityTitle },
  ] as const;
  return (
    <div class="screen">
      <header class="header">
        <Brand />
        <div class="header-tools">
          <span class="ends">
            <Icon name="lock" />
            <span>{t.endsIn}</span>
            <bdi dir="ltr" class="num" data-testid="ends-in">
              {minutesSeconds(left)}
            </bdi>
          </span>
          <ToggleButtons {...toggles} />
          <button type="button" class="btn sign-out" onClick={onSignOut} aria-label={t.signOut} data-testid="sign-out">
            <Icon name="out" />
            <span class="btn-text">{t.signOut}</span>
          </button>
        </div>
      </header>
      {banner}
      <div class="shell">
        <nav class="nav" aria-label={t.navLabel}>
          {items.map((item) => (
            <button
              key={item.name}
              type="button"
              class="nav-item"
              aria-current={item.name === tab ? 'page' : undefined}
              data-testid={`nav-${item.name}`}
              onClick={() => {
                if (item.name !== tab) onTab(item.name);
              }}
            >
              <Icon name={item.icon} />
              <span>{item.text}</span>
            </button>
          ))}
        </nav>
        <main class="page" aria-busy={busy}>
          <div>
            <Title>{title}</Title>
            <p class="sub">{sub}</p>
          </div>
          {left <= WARN_MS && (
            <Banner
              tone="warn"
              icon="clock"
              title={t.warnTitle}
              testid="session-warning"
              action={
                atTotalLimit(sessionTimes()) ? undefined : (
                  <Button onClick={onStay} busy={busy} testid="stay">
                    {t.stay}
                  </Button>
                )
              }
            >
              {atTotalLimit(sessionTimes()) ? t.warnTotalBody : t.warnBody}
            </Banner>
          )}
          {children}
        </main>
      </div>
    </div>
  );
}
