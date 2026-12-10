import type { ComponentChildren } from 'preact';
import { Icon, type IconName } from '../ui/icons';
import { useI18n, type MessageKey } from '../i18n';
import type { Banner, Chip } from '../desksync/deskState';
import type { StaffRow } from '../desksync/staff';
import { bannerText, chipText, clockParts } from './format';

export type DeskPage = 'today' | 'backup' | 'settings';

const NAV: { page: DeskPage; icon: IconName; label: MessageKey }[] = [
  { page: 'today', icon: 'home', label: 'dk.nav.today' },
  { page: 'backup', icon: 'backup', label: 'dk.nav.backup' },
];

export interface ShellViewProps {
  gymName: string;
  now: number;
  staff: StaffRow;
  chip: Chip;
  lastSyncAt: number | null;
  banners: Banner[];
  page: DeskPage;
  /** A banner action is running. */
  busy: boolean;
  onNavigate: (page: DeskPage) => void;
  onSwitch: () => void;
  onBannerAction: (kind: Banner['kind']) => void;
  children: ComponentChildren;
}

const initial = (name: string): string => Array.from(name.trim())[0] ?? '?';

/** The window: the dark rail, the top bar (gym, clock, sync chip, staff), the banners and the page. */
export function ShellView({ gymName, now, staff, chip, lastSyncAt, banners, page, busy, onNavigate, onSwitch, onBannerAction, children }: ShellViewProps) {
  const i18n = useI18n();
  const { t, lang } = i18n;
  const clock = clockParts(lang, now);
  const navButton = (item: { page: DeskPage; icon: IconName; label: MessageKey }) => (
    <button key={item.page} type="button" class={`dk-nav-btn${page === item.page ? ' on' : ''}`} aria-label={t(item.label)} title={t(item.label)} aria-current={page === item.page ? 'page' : undefined} onClick={() => { onNavigate(item.page); }}>
      <Icon name={item.icon} />
    </button>
  );
  return (
    <div class="dk-app">
      <nav class="dk-rail ink" aria-label={t('dk.nav.label')}>
        <div class="dk-logo sm" aria-hidden="true">
          ع
        </div>
        {NAV.map(navButton)}
        <div class="dk-grow" />
        {navButton({ page: 'settings', icon: 'settings', label: 'dk.nav.settings' })}
        <button type="button" class="dk-avatar-btn" aria-label={t('dk.nav.switch', { name: staff.name })} title="F12" onClick={onSwitch}>
          <span aria-hidden="true">{initial(staff.name)}</span>
        </button>
      </nav>
      <div class="dk-main">
        <header class="dk-top">
          <div class="dk-pill">
            <span class="dk-gym plain">{gymName}</span>
            <span class="dk-muted">
              {clock.date} · {clock.time}
            </span>
          </div>
          <div class="dk-grow" />
          <div role="status" class="dk-chip-wrap">
            <button type="button" class={`dk-chip ${chip.kind}`} title={t('dk.chip.open')} onClick={() => { onNavigate('backup'); }}>
              <span class="dot" aria-hidden="true" />
              {chipText(chip, lastSyncAt, now, i18n)}
            </button>
          </div>
          <div class="dk-pill dk-who">
            <span class="dk-av" aria-hidden="true">
              {initial(staff.name)}
            </span>
            <span class="dk-staff-text">
              <b class="plain">{staff.name}</b>
              <span>{t(staff.role === 'owner' ? 'dk.sw.role.owner' : 'dk.sw.role.staff')}</span>
            </span>
          </div>
        </header>
        {banners.length === 0 ? null : (
          <section class="dk-banners" aria-label={t('dk.banner.list')}>
            {banners.map((banner) => {
              const text = bannerText(banner, i18n);
              return (
                <div key={banner.kind} class={`dk-banner ${text.tone}`} role={text.tone === 'err' ? 'alert' : 'status'}>
                  <span class="dk-banner-ic" aria-hidden="true">
                    !
                  </span>
                  <div class="dk-grow">
                    <div class="dk-banner-t">{text.title}</div>
                    <div class="dk-banner-b">{text.body}</div>
                  </div>
                  {text.action === null ? null : (
                    <button type="button" class="btn sm" disabled={busy} onClick={() => { onBannerAction(banner.kind); }}>
                      {text.action}
                    </button>
                  )}
                </div>
              );
            })}
          </section>
        )}
        <main class="dk-page" id="dk-content">{children}</main>
      </div>
    </div>
  );
}
