import type { ComponentChildren, Ref } from 'preact';
import { Icon, type IconName } from '../ui/icons';
import { useI18n, type MessageKey } from '../i18n';
import type { Banner, Chip } from '../desksync/deskState';
import type { StaffRow } from '../desksync/staff';
import { bannerText, chipText, clockParts } from './format';
import { UpdateChip, type UpdateUi } from './updateUi';

/** `sell` is reached from a member and `import` from the Backup page, not from the rail (the rail keeps Members / Backup lit). */
export type DeskPage = 'today' | 'checkin' | 'sales' | 'members' | 'followup' | 'requests' | 'reports' | 'sell' | 'cash' | 'expenses' | 'backup' | 'import' | 'settings';

const NAV: { page: DeskPage; icon: IconName; label: MessageKey }[] = [
  { page: 'today', icon: 'home', label: 'dk.nav.today' },
  { page: 'checkin', icon: 'scan', label: 'dk.nav.checkin' },
  { page: 'sales', icon: 'cart', label: 'dk.nav.sales' },
  { page: 'members', icon: 'members', label: 'dk.nav.members' },
  { page: 'followup', icon: 'bell', label: 'dk.nav.followup' },
  { page: 'requests', icon: 'swap', label: 'dk.nav.requests' },
  { page: 'cash', icon: 'cash', label: 'dk.nav.cash' },
  { page: 'expenses', icon: 'receipt', label: 'dk.nav.expenses' },
  { page: 'reports', icon: 'chart', label: 'dk.nav.reports' },
  { page: 'backup', icon: 'backup', label: 'dk.nav.backup' },
];

/** The member search of the top bar (Ctrl K). */
export interface TopSearch {
  value: string;
  inputRef: Ref<HTMLInputElement>;
  onChange: (value: string) => void;
  onSubmit: () => void;
  onClear: () => void;
}

/** A short message under the top bar (a member was added, an action failed). */
export interface Notice {
  id: number;
  text: string;
  error: boolean;
  undo?: { label: string; run: () => void } | undefined;
}

export interface ShellViewProps {
  gymName: string;
  now: number;
  staff: StaffRow;
  chip: Chip;
  lastSyncAt: number | null;
  banners: Banner[];
  /** No cash shift is open: a slim info banner offers to open one (the shell shows it on a few pages only). */
  noShift?: boolean | undefined;
  page: DeskPage;
  /** The Follow-up item is shown: the person has `remind`, or the owner PIN opened it for them. */
  showFollowup?: boolean | undefined;
  /** The Requests item is shown: the person has `requests`, or the owner PIN opened it for them. */
  showRequests?: boolean | undefined;
  /** A banner action is running. */
  busy: boolean;
  onNavigate: (page: DeskPage) => void;
  onSwitch: () => void;
  /** The Help item at the bottom of the rail (F1). */
  onHelp?: (() => void) | undefined;
  onBannerAction: (kind: Banner['kind']) => void;
  onOpenShift?: (() => void) | undefined;
  search?: TopSearch | undefined;
  notices?: readonly Notice[] | undefined;
  /** An import was done and Go live is not: the old program runs next to the desk. */
  parallelRun?: boolean | undefined;
  /** An update is downloaded and checked: the chip in the top bar (disabled, with the reason, while it must wait). */
  update?: UpdateUi | null | undefined;
  /** "Reduce effects" is on (Settings, Appearance). */
  reduceEffects?: boolean | undefined;
  onDismissNotice?: ((id: number) => void) | undefined;
  children: ComponentChildren;
}

const initial = (name: string): string => Array.from(name.trim())[0] ?? '?';

/** The window: the dark rail, the top bar (gym, clock, sync chip, staff), the banners and the page. */
export function ShellView({ gymName, now, staff, chip, lastSyncAt, banners, noShift, page, showFollowup, showRequests, busy, onNavigate, onSwitch, onHelp, onBannerAction, onOpenShift, search, notices, parallelRun, update, reduceEffects, onDismissNotice, children }: ShellViewProps) {
  const i18n = useI18n();
  const { t, lang } = i18n;
  const clock = clockParts(lang, now);
  const lit: DeskPage = page === 'sell' ? 'members' : page === 'import' ? 'backup' : page;
  const navButton = (item: { page: DeskPage; icon: IconName; label: MessageKey }) => (
    <button key={item.page} type="button" class={`dk-nav-btn${lit === item.page ? ' on' : ''}`} aria-label={t(item.label)} title={t(item.label)} aria-current={lit === item.page ? 'page' : undefined} onClick={() => { onNavigate(item.page); }}>
      <Icon name={item.icon} />
    </button>
  );
  return (
    <div class={`dk-app${reduceEffects === true ? ' dk-reduce' : ''}`}>
      <nav class="dk-rail ink" aria-label={t('dk.nav.label')}>
        <div class="dk-logo sm" aria-hidden="true">
          ع
        </div>
        <div class="dk-rail-nav">
          {NAV.filter((item) => (item.page !== 'followup' || showFollowup === true) && (item.page !== 'requests' || showRequests === true)).map(navButton)}
        </div>
        {navButton({ page: 'settings', icon: 'settings', label: 'dk.nav.settings' })}
        {onHelp === undefined ? null : (
          <button type="button" class="dk-nav-btn" data-testid="dk-help" aria-label={t('guide.title')} title={t('guide.desk.nav')} aria-haspopup="dialog" onClick={onHelp}>
            <Icon name="help" />
          </button>
        )}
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
          {search === undefined ? (
            <div class="dk-grow" />
          ) : (
            <div class="dk-search">
              <Icon name="search" />
              <input
                ref={search.inputRef}
                type="search"
                dir="auto"
                autoComplete="off"
                aria-label={t('dk.search.label')}
                placeholder={t('dk.search.placeholder')}
                value={search.value}
                onInput={(event) => { search.onChange(event.currentTarget.value); }}
                onKeyDown={(event) => {
                  if (event.key === 'Enter') {
                    event.preventDefault();
                    search.onSubmit();
                  } else if (event.key === 'Escape') {
                    event.preventDefault();
                    search.onClear();
                  }
                }}
              />
              <kbd>Ctrl K</kbd>
            </div>
          )}
          {parallelRun === true ? (
            <span class="dk-parallel" title={t('dk.chip.parallelTitle')} data-testid="dk-parallel">
              {t('dk.chip.parallel')}
            </span>
          ) : null}
          {update === null || update === undefined ? null : <UpdateChip update={update} />}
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
        <div class={`dk-banners-wrap${banners.length === 0 && noShift !== true ? '' : ' open'}`}>
          <section class="dk-banners" aria-label={t('dk.banner.list')}>
            {banners.map((banner) => {
              const text = bannerText(banner, i18n);
              return (
                <div key={banner.kind} class={`dk-banner ${text.tone}`} role={text.tone === 'err' ? 'alert' : 'status'}>
                  <span class="dk-banner-ic" aria-hidden="true">
                    !
                  </span>
                  <div class="dk-banner-text">
                    <span class="dk-banner-t">{text.title}</span>
                    <span class="dk-banner-b">{text.body}</span>
                  </div>
                  {text.action === null ? null : (
                    <button type="button" class="btn sm" disabled={busy} onClick={() => { onBannerAction(banner.kind); }}>
                      {text.action}
                    </button>
                  )}
                </div>
              );
            })}
            {noShift === true ? (
              <div class="dk-banner info" role="status" data-banner="no_shift">
                <span class="dk-banner-ic" aria-hidden="true">
                  !
                </span>
                <div class="dk-banner-text">
                  <span class="dk-banner-t">{t('dk.banner.noShift.title')}</span>
                  <span class="dk-banner-b">{t('dk.banner.noShift.body')}</span>
                </div>
                <button type="button" class="btn sm" onClick={onOpenShift}>
                  {t('dk.banner.noShift.action')}
                </button>
              </div>
            ) : null}
          </section>
        </div>
        <div class="dk-toasts" aria-live="polite" aria-relevant="additions text">
          {(notices ?? []).map((notice) => (
            <div key={notice.id} class={`dk-notice${notice.error ? ' err' : ''}`} role={notice.error ? 'alert' : 'status'}>
              <span class="dk-grow">{notice.text}</span>
              {notice.undo === undefined ? null : (
                <button type="button" class="btn sm" onClick={notice.undo.run}>
                  {notice.undo.label}
                </button>
              )}
              <button type="button" class="ib" aria-label={t('dk.close')} onClick={() => { onDismissNotice?.(notice.id); }}>
                <Icon name="close" />
              </button>
            </div>
          ))}
        </div>
        <main class="dk-page" id="dk-content">{children}</main>
      </div>
    </div>
  );
}
