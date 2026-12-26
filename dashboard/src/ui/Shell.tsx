import type { ComponentChildren } from 'preact';
import { useLayoutEffect, useRef, useState } from 'preact/hooks';
import { linkHandler, pathOf, type Route } from '../app/router';
import type { Prefs } from '../core/prefs';
import { initials, maskEmail } from '../core/text';
import type { ManagedGym } from '../gyms/gyms';
import { can, canReports, canSeeTemplates } from '../gyms/permissions';
import { useI18n } from '../i18n';
import { WebHelp } from '../guide/WebHelp';
import { isTypingTarget } from '../guide/keys';
import { Icon } from './icons';
import { CONTACT_EMAIL } from './rich';

const FOCUSABLE = 'button:not([disabled]), [href], input:not([disabled]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"])';

export interface ShellProps {
  readonly prefs: Prefs;
  readonly onPrefs: (prefs: Prefs) => void;
  readonly online: boolean;
  readonly email: string | null;
  readonly onSignOut: (() => void) | null;
  readonly gym?: ManagedGym;
  readonly gyms?: readonly ManagedGym[];
  /** The page that is open; 'none' shows the menu with nothing marked (a page the person may not open). */
  readonly nav?: 'members' | 'coach_week' | 'exercises' | 'templates' | 'meal_templates' | 'settings' | 'activity' | 'desk' | 'today' | 'followup' | 'money' | 'alerts' | 'announcements' | 'requests' | 'none';
  /** Requests waiting for the owner (the number on the Requests link); null or 0 shows nothing. */
  readonly requestsOpen?: number | null;
  /** The build has nutrition on: a coaching space's owner gets "Meal templates". */
  readonly mealTemplates?: boolean;
  readonly children: ComponentChildren;
}

export function Footer() {
  const { t } = useI18n();
  return (
    <footer class="ftr">
      <span dir="ltr">{t('footer.copyright')}</span>
      <a href={`mailto:${CONTACT_EMAIL}`}>{CONTACT_EMAIL}</a>
      <a href="https://azmm.pages.dev/privacy">{t('footer.privacy')}</a>
      <a href="https://azmm.pages.dev/terms">{t('footer.terms')}</a>
    </footer>
  );
}

export function Shell({ prefs, onPrefs, online, email, onSignOut, gym, gyms, nav, requestsOpen, mealTemplates, children }: ShellProps) {
  const { t, lang } = useI18n();
  const [open, setOpen] = useState(false);
  const [helpOpen, setHelpOpen] = useState(false);
  const menuButton = useRef<HTMLButtonElement>(null);
  const panel = useRef<HTMLElement>(null);

  // The drawer: focus moves in, Tab stays inside, Escape closes and gives the focus back to the menu
  // button, the page behind does not scroll, and a wider window (no drawer there) closes it.
  // A layout effect: the keys work from the first frame the drawer is on screen.
  useLayoutEffect(() => {
    if (!open) return;
    const items = () => [...(panel.current?.querySelectorAll<HTMLElement>(FOCUSABLE) ?? [])];
    items()[0]?.focus();
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') {
        setOpen(false);
        menuButton.current?.focus();
        return;
      }
      if (event.key !== 'Tab') return;
      const all = items();
      const first = all[0];
      const last = all[all.length - 1];
      if (!first || !last) return;
      const active = document.activeElement;
      if (!panel.current?.contains(active)) {
        event.preventDefault();
        first.focus();
      } else if (event.shiftKey && active === first) {
        event.preventDefault();
        last.focus();
      } else if (!event.shiftKey && active === last) {
        event.preventDefault();
        first.focus();
      }
    };
    document.addEventListener('keydown', onKey);
    // Not in every browser engine (or test DOM): without it the drawer just stays open.
    const wide = typeof window.matchMedia === 'function' ? window.matchMedia('(min-width:721px)') : null;
    const onWide = () => {
      if (wide?.matches) setOpen(false);
    };
    wide?.addEventListener('change', onWide);
    const before = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    return () => {
      document.removeEventListener('keydown', onKey);
      wide?.removeEventListener('change', onWide);
      document.body.style.overflow = before;
    };
  }, [open]);

  // `?` opens the help (only in a gym, and not while typing or behind another dialog).
  useLayoutEffect(() => {
    if (gym === undefined) return undefined;
    const onKey = (event: KeyboardEvent) => {
      if (event.key !== '?' || event.ctrlKey || event.metaKey || event.altKey || isTypingTarget(event.target)) return;
      if (document.querySelector('[role="dialog"]') !== null) return;
      event.preventDefault();
      setHelpOpen(true);
    };
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('keydown', onKey);
    };
  }, [gym]);

  const otherLang = lang === 'ar' ? 'en' : 'ar';
  const toggleLang = () => {
    onPrefs({ ...prefs, lang: otherLang });
  };
  const toggleTheme = () => {
    onPrefs({ ...prefs, theme: prefs.theme === 'dark' ? 'light' : 'dark' });
  };
  const themeLabel = prefs.theme === 'dark' ? t('app.themeLight') : t('app.themeDark');
  const themeIcon = prefs.theme === 'dark' ? 'sun' : 'moon';
  const canSwitchGym = gym !== undefined && gyms !== undefined && gyms.length > 1;
  const masked = email ? maskEmail(email) : null;
  const closeMenu = () => {
    setOpen(false);
  };

  const gymSwitch = (inPanel: boolean) =>
    gym && canSwitchGym ? (
      <a
        class={`btn sm gym-switch${inPanel ? ' in-panel' : ''}`}
        href={pathOf({ name: 'gyms' })}
        aria-label={t('gyms.change', { gym: gym.name })}
        onClick={(event) => {
          closeMenu();
          linkHandler({ name: 'gyms' })(event);
        }}
      >
        <span class={`lg ini ${inPanel ? '' : 'small'}`} data-initials={initials(gym.name)} aria-hidden="true" />
        {inPanel ? (
          <span class="meta">
            <b class="gym-name">{gym.name}</b>
            <span class="cap">{gym.role === 'owner' ? t('gyms.roleOwner') : t('gyms.roleCaptain')}</span>
          </span>
        ) : (
          <span class="gym-name">{gym.name}</span>
        )}
        <Icon name="chevronDown" />
      </a>
    ) : null;

  const helpButton = gym ? (
    <button type="button" class="ib" data-testid="help-button" aria-label={t('guide.web.button')} title={t('guide.web.buttonKey')} aria-haspopup="dialog" onClick={() => { setHelpOpen(true); }}>
      <Icon name="help" />
    </button>
  ) : null;

  const navLink = (key: 'members' | 'coach_week' | 'exercises' | 'templates' | 'meal_templates' | 'settings' | 'activity' | 'desk' | 'today' | 'followup' | 'money' | 'alerts' | 'announcements' | 'requests') => {
    const route: Route = gym ? { name: key, gymId: gym.id } : { name: 'home' };
    const on = nav === key;
    return (
      <a
        class={on ? 'on' : undefined}
        href={pathOf(route)}
        aria-current={on ? 'page' : undefined}
        onClick={(event) => {
          closeMenu();
          if (gym) linkHandler(route)(event);
        }}
      >
        <Icon name={key === 'today' || key === 'money' || key === 'coach_week' ? 'today' : key === 'followup' ? 'members' : key === 'alerts' ? 'bell' : key === 'announcements' ? 'megaphone' : key === 'requests' ? 'swap' : key === 'members' ? 'members' : key === 'exercises' ? 'dumbbell' : key === 'templates' || key === 'meal_templates' ? 'copy' : key === 'activity' ? 'clock' : key === 'desk' ? 'monitor' : 'gear'} />
        {key === 'coach_week' ? t('nav.week') : key === 'members' && gym?.kind === 'coach' ? t('nav.clients') : key === 'today' ? t('nav.today') : key === 'followup' ? t('nav.followup') : key === 'money' ? t('nav.money') : key === 'alerts' ? t('nav.alerts') : key === 'announcements' ? t('nav.announcements') : key === 'requests' ? t('nav.requests') : key === 'members' ? t('nav.members') : key === 'exercises' ? t('nav.exercises') : key === 'templates' ? t('nav.templates') : key === 'meal_templates' ? t('nav.mealTemplates') : key === 'activity' ? t('nav.activity') : key === 'desk' ? t('nav.desk') : t('nav.settings')}
        {key === 'requests' && requestsOpen ? (
          <span class="badge warn nav-count" data-testid="nav-requests-count">
            {requestsOpen}
          </span>
        ) : null}
      </a>
    );
  };
  // A coaching space (migration 0054): clients, the week, templates, exercises, activity, settings. No desk, no money.
  const navLinks = gym?.kind === 'coach' ? (
    <>
      {navLink('members')}
      {gym.role === 'owner' ? navLink('coach_week') : null}
      {canSeeTemplates(gym) ? navLink('templates') : null}
      {mealTemplates && gym.role === 'owner' ? navLink('meal_templates') : null}
      {can(gym, 'templates_exercises') ? navLink('exercises') : null}
      {gym.role === 'owner' ? navLink('activity') : null}
      {navLink('settings')}
    </>
  ) : (
    <>
      {gym && canReports(gym) ? navLink('today') : null}
      {gym && canReports(gym) ? navLink('followup') : null}
      {gym && canReports(gym) ? navLink('money') : null}
      {gym && canReports(gym) ? navLink('alerts') : null}
      {gym?.role === 'owner' ? navLink('requests') : null}
      {gym?.role === 'owner' ? navLink('announcements') : null}
      {!gym || can(gym, 'members_view') ? navLink('members') : null}
      {!gym || can(gym, 'templates_exercises') ? navLink('exercises') : null}
      {!gym || canSeeTemplates(gym) ? navLink('templates') : null}
      {gym?.role === 'owner' ? navLink('desk') : null}
      {navLink('settings')}
      {gym?.role === 'owner' ? navLink('activity') : null}
    </>
  );

  return (
    <div class={`app${open ? ' menu-open' : ''}`}>
      <a class="skip" href="#main">{t('app.skipToContent')}</a>
      <header class="hdr">
        <button
          ref={menuButton}
          type="button"
          class="ib menu-btn"
          aria-label={open ? t('app.closeMenu') : t('app.openMenu')}
          aria-expanded={open}
          aria-controls="menu-panel"
          onClick={() => {
            setOpen(!open);
          }}
        >
          <Icon name={open ? 'close' : 'menu'} />
        </button>
        <span class="hdr-ctx">{gym ? <bdi>{gym.name}</bdi> : null}</span>
        <a class="brand" href={pathOf({ name: 'home' })} onClick={linkHandler({ name: 'home' })}>
          <img src="/logo-96.png" alt="" width="36" height="36" />
          <span class="brand-name">{t('app.name')}</span>
        </a>
        <div class="hdr-tools">
          {gymSwitch(false)}
          {helpButton}
          <div class="sp" />
          <button type="button" class="btn ghost sm" lang={otherLang} aria-label={t('app.switchLanguageLabel')} onClick={toggleLang}>
            {t('app.switchLanguage')}
          </button>
          <button type="button" class="ib" aria-label={themeLabel} onClick={toggleTheme}>
            <Icon name={themeIcon} />
          </button>
          {masked ? <span class="cap num email">{masked}</span> : null}
          {onSignOut ? (
            <button type="button" class="btn sm" onClick={onSignOut}>{t('app.signOut')}</button>
          ) : null}
        </div>
      </header>

      {open ? <div class="drawer-scrim" data-testid="menu-scrim" onClick={closeMenu} /> : null}
      {open ? (
        <nav ref={panel} id="menu-panel" class="nav menu-panel" aria-label={t('app.mainNav')}>
          {gymSwitch(true)}
          {nav ? navLinks : null}
          <div class="rule" />
          {gym ? (
            <button type="button" class="navitem" onClick={() => { closeMenu(); setHelpOpen(true); }}>
              <Icon name="help" />
              {t('guide.web.button')}
            </button>
          ) : null}
          <button type="button" class="navitem" onClick={toggleLang} aria-label={t('app.switchLanguageLabel')}>
            <Icon name="language" />
            <span lang={otherLang}>{t('app.switchLanguage')}</span>
          </button>
          <button type="button" class="navitem" onClick={toggleTheme}>
            <Icon name={themeIcon} />
            {themeLabel}
          </button>
          {masked ? <div class="cap">{t('app.signedInAs', { email: masked })}</div> : null}
          {onSignOut ? (
            <button
              type="button"
              class="btn block"
              onClick={() => {
                closeMenu();
                onSignOut();
              }}
            >
              {t('app.signOut')}
            </button>
          ) : null}
        </nav>
      ) : null}

      <div class="offline-bar" role="status">
        {online ? null : (
          <div class="banner off">
            <Icon name="offline" />
            {t('state.offline')}
          </div>
        )}
      </div>

      <div class="body">
        {nav ? (
          <nav class="nav nav-side" aria-label={t('app.mainNav')}>
            {navLinks}
          </nav>
        ) : null}
        <main id="main" class="main" tabIndex={-1}>
          {children}
        </main>
      </div>
      <Footer />
      {helpOpen && gym ? <WebHelp gym={gym} nutrition={mealTemplates === true} onClose={() => { setHelpOpen(false); }} /> : null}
    </div>
  );
}
